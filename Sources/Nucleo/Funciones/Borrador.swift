import CoreGraphics
import Foundation

/// El área de un polígono que cae dentro de un rectángulo, comparada con su área total.
func parteDentro(_ poligono: [CGPoint], _ r: CGRect) -> Double {
    func area(_ p: [CGPoint]) -> Double {
        guard p.count > 2 else { return 0 }
        return abs(p.indices.reduce(0.0) { $0 + p[$1].x * p[($1 + 1) % p.count].y - p[($1 + 1) % p.count].x * p[$1].y }) / 2
    }
    let total = area(poligono)
    guard total > 1e-6 else {
        let c = poligono[0]
        return r.contains(c) ? 1 : 0
    }
    var p = poligono
    // Corta el polígono por cada lado del rectángulo.
    let lados: [(CGPoint) -> Double] = [{ $0.x - r.minX }, { r.maxX - $0.x }, { $0.y - r.minY }, { r.maxY - $0.y }]
    for lado in lados {
        var nuevo: [CGPoint] = []
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count], da = lado(a), db = lado(b)
            if da >= 0 { nuevo.append(a) }
            if da * db < 0 {
                let t = da / (da - db)
                nuevo.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        p = nuevo
        if p.isEmpty { return 0 }
    }
    return area(p) / total
}

/// Quita del contenido de una página lo que cae en unas zonas.
///
/// Al censurar quita letras, trazos y los puntos de las imágenes. Al reemplazar texto solo quita letras.
final class Borrador: Recorrido {
    struct Quitada {
        var letra: Letra
        var texto: EstadoTexto
        var color: [Double]
        var zona: Int
    }

    let zonas: [CGRect]
    let soloTexto: Bool
    private(set) var quitadas: [Quitada] = []
    private(set) var cambios = 0
    /// Hay texto cuya posición no se puede calcular, así que no se puede asegurar que se borró.
    private(set) var dudoso = false

    init(_ doc: DocPDF, zonas: [CGRect], soloTexto: Bool) {
        self.zonas = zonas
        self.soloTexto = soloTexto
        super.init(doc)
    }

    /// Recorre la página y deja en ella el contenido ya limpio.
    func limpiar(_ pagina: Int) {
        let ops = recorrerPagina(pagina)
        guard cambios > 0 else { return }
        let r = sinReemplazados(ops)
        doc.editarDic(pagina) { $0["Resources"] = .dic(r) }
        doc.reemplazarContenido(pagina, Contenido.escribir(ops))
    }

    /// Los recursos sin las imágenes y formas reemplazadas. Si se dejan, el original sigue dentro del archivo.
    private func sinReemplazados(_ ops: [Op], _ dic: [String: Obj]? = nil) -> [String: Obj] {
        var r = dic ?? recursos
        guard var grupo = doc.resolver(r["XObject"]).diccionario else { return r }
        let usados = Set(ops.filter { $0.nombre == "Do" }.compactMap { $0.args.first?.comoNombre })
        for n in reemplazados where !usados.contains(n) { grupo[n] = nil }
        r["XObject"] = .dic(grupo)
        return r
    }
    private var reemplazados: Set<String> = []

    override func texto(_ op: Op, _ piezas: [PiezaTexto], _ tm: CGAffineTransform) -> [Op] {
        if let f = estado.texto.fuente, !f.confiable { dudoso = true }
        var partes: [Obj] = [], corrida = Data(), quito = false
        func cerrar() {
            if !corrida.isEmpty { partes.append(.cadena(corrida)) }
            corrida = Data()
        }
        for pieza in piezas {
            switch pieza {
            case .ajuste(let n):
                cerrar()
                partes.append(.real(n))
            case .letra(let l):
                let minimo = soloTexto ? 0.5 : 0.05
                if let z = zonas.firstIndex(where: { parteDentro(l.esquinas, $0) > minimo }) {
                    cerrar()
                    partes.append(.real(l.hueco))
                    quito = true
                    quitadas.append(Quitada(letra: l, texto: estado.texto, color: estado.relleno, zona: z))
                } else {
                    corrida.append(l.bytes)
                }
            }
        }
        guard quito else { return [op] }
        cerrar()
        cambios += 1
        return [Op("TJ", [.arreglo(partes)])]
    }

    private func cuadro(_ r: CGRect, _ m: CGAffineTransform) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)].map { $0.applying(m) }
    }

    private func toca(_ p: [CGPoint]) -> Bool { zonas.contains { parteDentro(p, $0) > 0 } }

    override func forma(_ op: Op, _ nombre: String, _ num: Int?, _ f: Flujo) -> [Op] {
        if let bbox = doc.rect(f.dic["BBox"]), !toca(cuadro(bbox, doc.matriz(f.dic["Matrix"]).concatenating(estado.ctm))) { return [op] }
        let antes = cambios, ops = recorrerForma(f)
        guard cambios > antes else { return [op] }
        // La forma puede usarse en otras páginas: la original se deja y aquí se pone una copia limpia.
        reemplazados.insert(nombre)
        var dic = f.dic
        dic["Resources"] = .dic(sinReemplazados(ops, recursosDeForma))
        for k in ["Filter", "DecodeParms", "Length", "StructParents", "PieceInfo", "Metadata"] { dic[k] = nil }
        return [Op("Do", [.nombre(poner(DocPDF.flujoComprimido(dic, Contenido.escribir(ops))))])]
    }

    /// Agrega un objeto a los recursos que se están recorriendo.
    private func poner(_ o: Obj) -> String {
        var grupo = doc.resolver(recursos["XObject"]).diccionario ?? [:], i = 1
        while grupo["Limpio\(i)"] != nil { i += 1 }
        grupo["Limpio\(i)"] = .ref(doc.agregar(o))
        recursos["XObject"] = .dic(grupo)
        return "Limpio\(i)"
    }

    override func imagen(_ op: Op, _ nombre: String, _ num: Int?, _ f: Flujo) -> [Op] {
        guard !soloTexto, toca(cuadro(CGRect(x: 0, y: 0, width: 1, height: 1), estado.ctm)) else { return [op] }
        cambios += 1
        reemplazados.insert(nombre)
        guard let nueva = tapar(f) else { return [] }
        return [Op("Do", [.nombre(poner(nueva))])]
    }

    override func imagenSuelta(_ op: Op) -> [Op] {
        guard !soloTexto, toca(cuadro(CGRect(x: 0, y: 0, width: 1, height: 1), estado.ctm)), var d = op.args.first?.diccionario else { return [op] }
        cambios += 1
        let nombres = ["G": "DeviceGray", "RGB": "DeviceRGB", "CMYK": "DeviceCMYK", "I": "Indexed", "Fl": "FlateDecode", "LZW": "LZWDecode",
                       "DCT": "DCTDecode", "CCF": "CCITTFaxDecode", "RL": "RunLengthDecode", "A85": "ASCII85Decode", "AHx": "ASCIIHexDecode"]
        func completo(_ o: Obj) -> Obj {
            if let n = o.comoNombre { return nombres[n].map { .nombre($0) } ?? recurso("ColorSpace", n) ?? o }
            return o.lista.map { .arreglo($0.map(completo)) } ?? o
        }
        for k in ["ColorSpace", "Filter"] { d[k] = d[k].map(completo) }
        d["Subtype"] = .nombre("Image")
        guard let nueva = tapar(Flujo(dic: d, datos: op.datos ?? Data())) else { return [] }
        return [Op("Do", [.nombre(poner(nueva))])]
    }

    /// Los trazos pequeños que tocan la zona se quitan: pueden ser letras dibujadas o una firma.
    /// Una línea o un fondo que solo la atraviesa se queda y lo tapa el rectángulo.
    override func trazo(_ camino: [Op], _ pintar: Op) -> [Op] {
        guard !soloTexto, pintar.nombre != "n" else { return camino + [pintar] }
        var quedan: [Op] = [], tramo: [Op] = [], puntos: [CGPoint] = [], curvas = 0, quito = false
        func cerrar() {
            defer {
                tramo = []
                puntos = []
                curvas = 0
            }
            if let primero = puntos.first {
                let caja = puntos.dropFirst().reduce(CGRect(origin: primero, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
                for z in zonas {
                    let dentro = z.insetBy(dx: -1, dy: -1).contains(caja)
                    let dibujo = curvas > 0 || puntos.count > 6
                    if dentro || (dibujo && z.intersects(caja.insetBy(dx: -0.01, dy: -0.01)) && caja.height < 3 * z.height) {
                        quito = true
                        return
                    }
                }
            }
            quedan += tramo
        }
        for op in camino {
            if op.nombre == "m" || op.nombre == "re" { cerrar() }
            tramo.append(op)
            if op.nombre == "re" {
                puntos += cuadro(CGRect(x: op.num(0), y: op.num(1), width: op.num(2), height: op.num(3)), estado.ctm)
            } else {
                for i in stride(from: 0, to: op.args.count - 1, by: 2) { puntos.append(CGPoint(x: op.num(i), y: op.num(i + 1)).applying(estado.ctm)) }
                if "cvy".contains(op.nombre) { curvas += 1 }
            }
        }
        cerrar()
        guard quito else { return camino + [pintar] }
        cambios += 1
        return quedan.isEmpty ? [] : quedan + [pintar]
    }

    // MARK: Imágenes

    /// Una copia de la imagen con la zona en negro. Los puntos originales no quedan en el archivo.
    private func tapar(_ f: Flujo) -> Obj? {
        guard let w = doc.resolver(f.dic["Width"]).comoEntero, let h = doc.resolver(f.dic["Height"]).comoEntero,
              abs(estado.ctm.a * estado.ctm.d - estado.ctm.b * estado.ctm.c) > 1e-9 else { return nil }
        let aImagen = estado.ctm.inverted()
        func pintar(_ img: CGImage, gris: Bool, _ color: CGColor) -> CGImage? {
            guard let ctx = Imagenes.lienzo(img.width, img.height, gris: gris) else { return nil }
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            ctx.setFillColor(color)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(3)
            ctx.setShouldAntialias(false)
            for z in zonas {
                ctx.addLines(between: cuadro(z, aImagen.concatenating(CGAffineTransform(scaleX: Double(img.width), y: Double(img.height)))))
                ctx.closePath()
                ctx.drawPath(using: .fillStroke)
            }
            return ctx.makeImage()
        }
        func bits(_ img: CGImage) -> Data? {
            guard let g = DocPDF.pixeles(img, gris: true) else { return nil }
            let fila = (img.width + 7) / 8
            var r = [UInt8](repeating: 0, count: fila * img.height)
            g.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
                for y in 0..<img.height {
                    for x in 0..<img.width where p[y * img.width + x] > 127 { r[y * fila + x / 8] |= 0x80 >> UInt8(x % 8) }
                }
            }
            return Data(r)
        }
        let negro = CGColor(gray: 0, alpha: 1), blanco = CGColor(gray: 1, alpha: 1)
        var dic: [String: Obj] = ["Type": .nombre("XObject"), "Subtype": .nombre("Image"), "Width": .entero(w), "Height": .entero(h)]
        func mascara(_ f: Flujo) -> Obj? {
            guard let img = doc.imagen(f, gris: true), let limpia = pintar(img, gris: true, blanco), let b = bits(limpia) else { return nil }
            return DocPDF.flujoComprimido([
                "Type": .nombre("XObject"), "Subtype": .nombre("Image"), "ImageMask": .booleano(true), "BitsPerComponent": .entero(1),
                "Width": .entero(img.width), "Height": .entero(img.height),
            ], b)
        }
        if doc.resolver(f.dic["ImageMask"]) == .booleano(true) { return mascara(f) }

        let espacio = doc.resolver(f.dic["ColorSpace"]), partes = espacio.lista ?? []
        let esGris = ["DeviceGray", "CalGray"].contains(espacio.comoNombre ?? partes.first.map { doc.resolver($0).comoNombre ?? "" } ?? "")
            || partes.count > 1 && doc.resolver(partes[1]).diccionario.map { doc.resolver($0["N"]).comoEntero == 1 } ?? false
        guard let img = doc.imagen(f, gris: esGris), let limpia = pintar(img, gris: esGris, negro) else { return nil }
        dic["ColorSpace"] = .nombre(esGris ? "DeviceGray" : "DeviceRGB")
        dic["BitsPerComponent"] = .entero(8)
        if case .flujo(let m) = doc.resolver(f.dic["SMask"]), let alfa = doc.imagen(m, gris: true),
           let opaca = pintar(alfa, gris: true, blanco), let g = DocPDF.pixeles(opaca, gris: true) {
            dic["SMask"] = .ref(doc.agregar(DocPDF.flujoComprimido([
                "Type": .nombre("XObject"), "Subtype": .nombre("Image"), "ColorSpace": .nombre("DeviceGray"), "BitsPerComponent": .entero(8),
                "Width": .entero(opaca.width), "Height": .entero(opaca.height),
            ], g)))
        } else if case .flujo(let m) = doc.resolver(f.dic["Mask"]) {
            // En una máscara lo negro es lo que se pinta: la zona se deja pintada para que se vea el negro.
            if let img = doc.imagen(m, gris: true), let abierta = pintar(img, gris: true, negro), let b = bits(abierta) {
                dic["Mask"] = .ref(doc.agregar(DocPDF.flujoComprimido([
                    "Type": .nombre("XObject"), "Subtype": .nombre("Image"), "ImageMask": .booleano(true), "BitsPerComponent": .entero(1),
                    "Width": .entero(img.width), "Height": .entero(img.height),
                ], b)))
            }
        }
        if esGris, doc.resolver(f.dic["BitsPerComponent"]).comoEntero == 1, let b = bits(limpia) {
            dic["BitsPerComponent"] = .entero(1)
            return DocPDF.flujoComprimido(dic, b)
        }
        if doc.descomprimir(f).filtro == "DCTDecode", let jpg = Imagenes.codificar(limpia, .jpeg, calidad: 0.92) {
            dic["Filter"] = .nombre("DCTDecode")
            return .flujo(Flujo(dic: dic, datos: jpg))
        }
        return DocPDF.pixeles(limpia, gris: esGris).map { DocPDF.flujoComprimido(dic, $0) }
    }
}
