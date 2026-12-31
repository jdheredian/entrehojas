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
/// Al censurar quita letras, trazos y los puntos de las imágenes, también lo que queda por fuera de la parte visible de la página.
/// Al reemplazar texto solo quita letras.
final class Borrador: Recorrido {
    struct Quitada {
        var letra: Letra
        var texto: EstadoTexto
        var color: [Double]
        var zona: Int
    }

    let zonas: [CGRect]
    let soloTexto: Bool
    /// La parte visible de la página, si también se borra lo que queda por fuera de ella.
    let visible: CGRect?
    /// Lo que rodea la parte visible, con un punto de holgura para no tocar lo que se ve en el borde.
    private let alrededor: [CGRect]
    private(set) var quitadas: [Quitada] = []
    private(set) var cambios = 0
    /// Había algo por fuera de la parte visible.
    private(set) var habiaFuera = false
    /// Una imagen que se sale de la página no se pudo leer, así que lo que tiene por fuera sigue ahí.
    private(set) var quedoFuera = false
    /// Hay texto cuya posición no se puede calcular, así que no se puede asegurar que se borró.
    private(set) var dudoso = false
    /// Lo mismo, en una parte de la página que las zonas no tocan.
    private(set) var dudosoLejos = false

    /// El trazo más grueso de la página, para no quitar una línea que se asoma por el borde.
    private var grosor = 1.0

    init(_ doc: DocPDF, zonas: [CGRect], soloTexto: Bool, visible: CGRect? = nil) {
        self.zonas = zonas
        self.soloTexto = soloTexto
        self.visible = visible
        alrededor = visible.map { Self.alrededor(de: $0.insetBy(dx: -1, dy: -1)) } ?? []
        super.init(doc)
    }

    /// Los cuatro rectángulos que rodean a otro.
    static func alrededor(de v: CGRect) -> [CGRect] {
        let l = 100_000.0
        return [CGRect(x: v.minX - l, y: v.minY - l, width: l, height: v.height + 2 * l), CGRect(x: v.maxX, y: v.minY - l, width: l, height: v.height + 2 * l),
                CGRect(x: v.minX, y: v.minY - l, width: v.width, height: l), CGRect(x: v.minX, y: v.maxY, width: v.width, height: l)]
    }

    /// Está completo por fuera de la parte visible.
    private func fuera(_ p: [CGPoint], holgura: Double = 1) -> Bool {
        visible.map { parteDentro(p, $0.insetBy(dx: -holgura, dy: -holgura)) == 0 } ?? false
    }

    /// Una parte queda por fuera de la parte visible.
    private func seSale(_ p: [CGPoint]) -> Bool { visible.map { v in !p.allSatisfy(v.insetBy(dx: -1, dy: -1).contains) } ?? false }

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
                } else if let visible, !l.esquinas.allSatisfy(visible.contains), parteDentro(l.esquinas, visible) < 0.5 {
                    // De una letra cortada por el borde se deja la que se ve en más de la mitad, que PDFKit sí encuentra.
                    cerrar()
                    partes.append(.real(l.hueco))
                    (quito, habiaFuera) = (true, true)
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
        let eraDudoso = dudoso
        var lejos = false
        if let bbox = doc.rect(f.dic["BBox"]) {
            let c = cuadro(bbox, doc.matriz(f.dic["Matrix"]).concatenating(estado.ctm))
            if fuera(c) { return sinElla(nombre) }
            // Al censurar se recorre siempre, porque el borde de la forma también puede esconder algo que está por fuera de la página.
            lejos = !toca(c)
            if visible == nil, lejos { return [op] }
        }
        let antes = cambios, ops = recorrerForma(f)
        if lejos, dudoso, !eraDudoso { (dudoso, dudosoLejos) = (false, true) }
        guard cambios > antes else { return [op] }
        // La forma puede usarse en otras páginas: la original se deja y aquí se pone una copia limpia.
        reemplazados.insert(nombre)
        var dic = f.dic
        dic["Resources"] = .dic(sinReemplazados(ops, recursosDeForma))
        for k in ["Filter", "DecodeParms", "Length", "StructParents", "PieceInfo", "Metadata"] { dic[k] = nil }
        return [Op("Do", [.nombre(poner(DocPDF.flujoComprimido(dic, Contenido.escribir(ops))))])]
    }

    /// Una imagen o una forma que está completa por fuera de la parte visible se quita.
    private func sinElla(_ nombre: String) -> [Op] {
        cambios += 1
        habiaFuera = true
        reemplazados.insert(nombre)
        return []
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
        let c = cuadro(CGRect(x: 0, y: 0, width: 1, height: 1), estado.ctm)
        if fuera(c) { return sinElla(nombre) }
        let tocada = !soloTexto && toca(c), salida = seSale(c)
        guard tocada || salida else { return [op] }
        let nueva = tapar(f)
        if nueva == nil, !tocada {
            quedoFuera = true
            return [op]
        }
        if salida { habiaFuera = true }
        cambios += 1
        reemplazados.insert(nombre)
        guard let nueva else { return [] }
        return [Op("Do", [.nombre(poner(nueva))])]
    }

    override func imagenSuelta(_ op: Op) -> [Op] {
        let c = cuadro(CGRect(x: 0, y: 0, width: 1, height: 1), estado.ctm)
        let tocada = !soloTexto && toca(c), salida = seSale(c)
        guard tocada || salida, var d = op.args.first?.diccionario else { return [op] }
        if fuera(c) {
            cambios += 1
            habiaFuera = true
            return []
        }
        let nombres = ["G": "DeviceGray", "RGB": "DeviceRGB", "CMYK": "DeviceCMYK", "I": "Indexed", "Fl": "FlateDecode", "LZW": "LZWDecode",
                       "DCT": "DCTDecode", "CCF": "CCITTFaxDecode", "RL": "RunLengthDecode", "A85": "ASCII85Decode", "AHx": "ASCIIHexDecode"]
        func completo(_ o: Obj) -> Obj {
            if let n = o.comoNombre { return nombres[n].map { .nombre($0) } ?? recurso("ColorSpace", n) ?? o }
            return o.lista.map { .arreglo($0.map(completo)) } ?? o
        }
        for k in ["ColorSpace", "Filter"] { d[k] = d[k].map(completo) }
        d["Subtype"] = .nombre("Image")
        let nueva = tapar(Flujo(dic: d, datos: op.datos ?? Data()))
        if nueva == nil, !tocada {
            quedoFuera = true
            return [op]
        }
        if salida { habiaFuera = true }
        cambios += 1
        guard let nueva else { return [] }
        return [Op("Do", [.nombre(poner(nueva))])]
    }

    /// Los trazos pequeños que tocan la zona se quitan: pueden ser letras dibujadas o una firma.
    /// Una línea o un fondo que solo la atraviesa se queda y lo tapa el rectángulo.
    override func trazo(_ camino: [Op], _ pintar: Op) -> [Op] {
        guard !soloTexto, pintar.nombre != "n" else { return camino + [pintar] }
        var quedan: [Op] = [], tramo: [Op] = [], puntos: [CGPoint] = [], curvas = 0, quito = false
        // Un trazo que además recorta lo que sigue se deja, porque sin él se vería lo que estaba tapado.
        let recorta = camino.contains { $0.nombre.hasPrefix("W") }, linea = "SsBb".contains(pintar.nombre.first!)
        let holgura = 1 + (linea ? grosor * max(hypot(estado.ctm.a, estado.ctm.b), hypot(estado.ctm.c, estado.ctm.d)) : 0)
        func cerrar() {
            defer {
                tramo = []
                puntos = []
                curvas = 0
            }
            if let primero = puntos.first {
                let caja = puntos.dropFirst().reduce(CGRect(origin: primero, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
                if let visible, !recorta, !visible.insetBy(dx: -holgura, dy: -holgura).intersects(caja.insetBy(dx: -0.01, dy: -0.01)) {
                    (quito, habiaFuera) = (true, true)
                    return
                }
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

    override func otra(_ op: Op) -> [Op] {
        if op.nombre == "w" { grosor = max(grosor, op.num(0)) }
        return [op]
    }

    // MARK: Imágenes

    /// Una copia de la imagen con la zona en negro y en blanco lo que queda por fuera de la parte visible. Los puntos originales no quedan en el archivo.
    private func tapar(_ f: Flujo) -> Obj? {
        guard let w = doc.resolver(f.dic["Width"]).comoEntero, let h = doc.resolver(f.dic["Height"]).comoEntero,
              abs(estado.ctm.a * estado.ctm.d - estado.ctm.b * estado.ctm.c) > 1e-9 else { return nil }
        let aImagen = estado.ctm.inverted()
        func pintar(_ img: CGImage, gris: Bool, _ color: CGColor, fuera: CGColor? = nil) -> CGImage? {
            guard let ctx = Imagenes.lienzo(img.width, img.height, gris: gris) else { return nil }
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            ctx.setStrokeColor(color)
            ctx.setLineWidth(3)
            ctx.setShouldAntialias(false)
            for (z, porFuera) in alrededor.map({ ($0, true) }) + zonas.map({ ($0, false) }) {
                ctx.setFillColor(porFuera ? fuera ?? color : color)
                ctx.addLines(between: cuadro(z, aImagen.concatenating(CGAffineTransform(scaleX: Double(img.width), y: Double(img.height)))))
                ctx.closePath()
                ctx.drawPath(using: porFuera ? .fill : .fillStroke)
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
        guard let img = doc.imagen(f, gris: esGris), let limpia = pintar(img, gris: esGris, negro, fuera: blanco) else { return nil }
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
