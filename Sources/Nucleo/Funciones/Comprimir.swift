import CryptoKit
import Foundation
import PDFKit

enum Comprimir {
    /// Busca qué tan grande se dibuja cada imagen, para saber cuántos puntos le sobran.
    private final class Medidor: Recorrido {
        /// El tamaño más grande con el que se dibuja cada imagen, en puntos.
        var tamanos: [Int: CGSize] = [:]
        override func imagen(_ op: Op, _ nombre: String, _ num: Int?, _ f: Flujo) -> [Op] {
            if let num {
                let m = estado.ctm, t = CGSize(width: hypot(m.a, m.b), height: hypot(m.c, m.d)), a = tamanos[num] ?? .zero
                tamanos[num] = CGSize(width: max(a.width, t.width), height: max(a.height, t.height))
            }
            return [op]
        }
    }

    static func comprimir(_ url: URL, _ o: Opciones, en carpeta: URL?, _ progreso: Progreso) throws -> Resultado {
        let original = try Archivos.leer(url), doc = try Archivos.abrirEstructura(url), paginas = doc.paginas()
        let (ppp, calidad) = switch o.compresion {
        case .baja: (220.0, 0.8)
        case .media: (150.0, 0.6)
        case .alta: (96.0, 0.45)
        }
        let medidor = Medidor(doc)
        for p in paginas { _ = medidor.recorrerPagina(p) }
        let imagenes = medidor.tamanos.sorted { $0.key < $1.key }
        for (i, (n, t)) in imagenes.enumerated() {
            try progreso.paso(i, de: imagenes.count)
            autoreleasepool { reducir(doc, n, t, ppp, calidad) }
        }
        for n in doc.numeros {
            guard case .flujo(let f) = doc.obtener(n) else {
                if let d = doc.obtener(n).diccionario, d["Thumb"] != nil || d["PieceInfo"] != nil {
                    doc.editarDic(n) { for k in ["Thumb", "PieceInfo"] { $0[k] = nil } }
                }
                continue
            }
            // Los flujos sin comprimir, o comprimidos con un método viejo, se comprimen de nuevo.
            guard medidor.tamanos[n] == nil, f.dic["Type"]?.comoNombre != "Metadata", f.dic["DecodeParms"] == nil else { continue }
            let (datos, filtro) = doc.descomprimir(f)
            guard filtro == nil, !datos.isEmpty else { continue }
            if case .flujo(let nuevo) = DocPDF.flujoComprimido(f.dic, datos), nuevo.datos.count < f.datos.count { doc.cambiar(n, .flujo(nuevo)) }
        }
        unirRepetidos(doc)
        let nuevo = doc.escribir()
        guard PDFDocument(data: nuevo)?.pageCount == paginas.count else { throw ErrorPDF("El PDF comprimido no quedó bien, así que no se guardó.") }
        let salida = Archivos.salida(para: url, sufijo: Funcion.comprimir.sufijo, en: carpeta)
        guard nuevo.count < original.count else {
            try Archivos.guardar(original, en: salida)
            return Resultado(archivos: [salida], avisos: [tr("\(url.lastPathComponent) ya estaba comprimido. El archivo de salida es una copia igual.")])
        }
        try Archivos.guardar(nuevo, en: salida)
        let menos = Int((100 * (1 - Double(nuevo.count) / Double(original.count))).rounded())
        return Resultado(archivos: [salida], avisos: [tr("\(url.lastPathComponent) pasó de \(peso(original.count)) a \(peso(nuevo.count)), \(menos) % menos.")])
    }

    static func peso(_ n: Int) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: Int64(n))
    }

    private static func reducir(_ doc: DocPDF, _ n: Int, _ t: CGSize, _ ppp: Double, _ calidad: Double) {
        guard case .flujo(let f) = doc.obtener(n), let w = doc.resolver(f.dic["Width"]).comoEntero, let h = doc.resolver(f.dic["Height"]).comoEntero,
              w * h > 4096, doc.resolver(f.dic["ImageMask"]) != .booleano(true), doc.resolver(f.dic["BitsPerComponent"]).comoEntero != 1,
              doc.resolver(f.dic["Mask"]).lista == nil else { return }
        let alfa = doc.resolver(f.dic["SMask"]).comoFlujo
        // Si la transparencia viene premultiplicada, cambiar la imagen cambia los colores.
        guard alfa?.dic["Matte"] == nil else { return }
        let sobra = min(Double(w) / max(1, t.width) * 72, Double(h) / max(1, t.height) * 72) / ppp
        let escala = sobra > 1.15 ? 1 / sobra : 1, nw = max(1, Int(Double(w) * escala)), nh = max(1, Int(Double(h) * escala))
        let espacio = doc.resolver(f.dic["ColorSpace"]), partes = espacio.lista ?? []
        let gris = ["DeviceGray", "CalGray"].contains(espacio.comoNombre ?? partes.first.map { doc.resolver($0).comoNombre ?? "" } ?? "")
            || partes.count > 1 && doc.resolver(partes[1]).diccionario.map { doc.resolver($0["N"]).comoEntero == 1 } ?? false
        guard let img = doc.imagen(f, ancho: nw, alto: nh, gris: gris) else { return }
        var dic = f.dic
        for k in ["DecodeParms", "Decode", "Filter", "Length", "SMask", "Intent", "Metadata"] { dic[k] = nil }
        dic["SMask"] = f.dic["SMask"]
        dic["Width"] = .entero(nw)
        dic["Height"] = .entero(nh)
        dic["ColorSpace"] = .nombre(gris ? "DeviceGray" : "DeviceRGB")
        dic["BitsPerComponent"] = .entero(8)
        var nuevo: Flujo?
        if doc.descomprimir(f).filtro == nil, let p = DocPDF.pixeles(img, gris: gris), pocosColores(p, gris ? 1 : 3) {
            // Una captura o un logo de pocos colores se daña con JPEG, así que se guarda sin pérdida.
            nuevo = DocPDF.flujoComprimido(dic, p).comoFlujo
        } else if let jpg = Imagenes.codificar(img, .jpeg, calidad: calidad) {
            dic["Filter"] = .nombre("DCTDecode")
            nuevo = Flujo(dic: dic, datos: jpg)
        }
        guard var nuevo, Double(nuevo.datos.count) < 0.9 * Double(f.datos.count) else { return }
        if let alfa, escala < 1, let img = doc.imagen(alfa, ancho: nw, alto: nh, gris: true), let p = DocPDF.pixeles(img, gris: true) {
            nuevo.dic["SMask"] = .ref(doc.agregar(DocPDF.flujoComprimido([
                "Type": .nombre("XObject"), "Subtype": .nombre("Image"), "ColorSpace": .nombre("DeviceGray"), "BitsPerComponent": .entero(8),
                "Width": .entero(nw), "Height": .entero(nh),
            ], p)))
        }
        doc.cambiar(n, .flujo(nuevo))
    }

    private static func pocosColores(_ p: Data, _ canales: Int) -> Bool {
        var vistos: Set<Int> = []
        let b = [UInt8](p), paso = max(1, b.count / canales / 20000) * canales
        for i in stride(from: 0, to: b.count - canales + 1, by: paso) {
            vistos.insert((0..<canales).reduce(0) { $0 << 8 | Int(b[i + $1]) })
            if vistos.count > 256 { return false }
        }
        return true
    }

    /// Al unir archivos quedan copias iguales de la misma letra o del mismo logo. Se deja una sola.
    private static func unirRepetidos(_ doc: DocPDF) {
        var primero: [String: Int] = [:], cambio: [Int: Int] = [:]
        for n in doc.numeros {
            guard case .flujo(let f) = doc.obtener(n), f.datos.count > 256, f.dic["Type"]?.comoNombre != "ObjStm" else { continue }
            var clave = Data(SHA256.hash(data: f.datos))
            Obj.dic(f.dic.filter { $0.key != "Length" }).escribir(en: &clave) { ($0, 0) }
            let huella = SHA256.hash(data: clave).description
            if let p = primero[huella] { cambio[n] = p } else { primero[huella] = n }
        }
        guard !cambio.isEmpty else { return }
        func traducir(_ o: Obj) -> Obj {
            switch o {
            case .ref(let n): return .ref(cambio[n] ?? n)
            case .arreglo(let a): return .arreglo(a.map(traducir))
            case .dic(let d): return .dic(d.mapValues(traducir))
            case .flujo(let f): return .flujo(Flujo(dic: f.dic.mapValues(traducir), datos: f.datos))
            default: return o
            }
        }
        for n in doc.numeros where cambio[n] == nil { doc.cambiar(n, traducir(doc.obtener(n))) }
    }
}

enum Reparar {
    static func reparar(_ url: URL, en carpeta: URL?) throws -> Resultado {
        let datos = try Archivos.leer(url), antes = PDFDocument(data: datos).map { $0.isLocked ? 0 : $0.pageCount } ?? 0
        let doc = try Archivos.abrirEstructura(url), paginas = doc.paginas()
        let vacias = paginas.enumerated().filter { _, p in
            let c = doc.obtener(p).diccionario?["Contents"]
            return c != nil && doc.contenido(p).isEmpty
        }.map { $0.offset + 1 }
        let nuevo = doc.escribir()
        guard let prueba = PDFDocument(data: nuevo), prueba.pageCount == paginas.count, prueba.pageCount > 0 else {
            throw ErrorPDF("\(url.lastPathComponent) está muy dañado y no se pudo recuperar.")
        }
        let salida = Archivos.salida(para: url, sufijo: Funcion.reparar.sufijo, en: carpeta)
        try Archivos.guardar(nuevo, en: salida)
        var avisos: [String] = []
        if doc.reconstruido || antes != paginas.count {
            avisos.append(antes < paginas.count ? tr("La estructura estaba dañada y se armó de nuevo. Páginas recuperadas: \(paginas.count). Antes se podían abrir: \(antes).") : tr("La estructura estaba dañada y se armó de nuevo. Páginas recuperadas: \(paginas.count)."))
        } else {
            avisos.append(tr("No se encontraron daños en la estructura. Se guardó una copia limpia."))
        }
        if !vacias.isEmpty { avisos.append(tr("No se pudo leer el contenido de estas páginas: \(vacias.map(String.init).joined(separator: ", ")).")) }
        return Resultado(archivos: [salida], avisos: avisos)
    }
}
