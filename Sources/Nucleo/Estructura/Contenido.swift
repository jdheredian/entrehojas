import CoreGraphics
import CoreText
import Foundation

/// Una instrucción del contenido de una página, con sus argumentos.
struct Op {
    var nombre: String
    var args: [Obj] = []
    /// Los bytes de una imagen escrita dentro del contenido (BI ... EI).
    var datos: Data?

    init(_ nombre: String, _ args: [Obj] = [], datos: Data? = nil) {
        self.nombre = nombre
        self.args = args
        self.datos = datos
    }

    func num(_ i: Int) -> Double { i < args.count ? args[i].numero ?? 0 : 0 }
}

enum Contenido {
    static func leer(_ datos: Data) -> [Op] {
        var lex = Lexico([UInt8](datos), conReferencias: false), ops: [Op] = [], args: [Obj] = []
        while true {
            switch lex.siguiente() {
            case .fin: return ops
            case .objeto(let o): args.append(o)
            case .cierreArreglo, .cierreDic: break
            case .palabra("BI"):
                var d: [String: Obj] = [:]
                leerDic: while true {
                    switch lex.siguiente() {
                    case .objeto(.nombre(let k)): d[largo[k] ?? k] = lex.objeto()
                    case .palabra("ID"), .fin: break leerDic
                    default: continue
                    }
                }
                lex.p += 1
                let ini = min(lex.p, lex.b.count), fin = finImagen(lex.b, desde: ini, d)
                ops.append(Op("BI", [.dic(d)], datos: Data(lex.b[ini..<fin])))
                lex.p = fin
                while lex.p < lex.b.count, !lex.empieza(con: "EI") { lex.p += 1 }
                lex.p += 2
                args = []
            case .palabra(let s):
                ops.append(Op(s, args))
                args = []
            }
        }
    }

    /// Los nombres cortos que se permiten en una imagen dentro del contenido.
    private static let largo = ["BPC": "BitsPerComponent", "CS": "ColorSpace", "D": "Decode", "DP": "DecodeParms", "F": "Filter",
                                "H": "Height", "IM": "ImageMask", "I": "Interpolate", "W": "Width"]

    private static func finImagen(_ b: [UInt8], desde ini: Int, _ d: [String: Obj]) -> Int {
        if d["Filter"] == nil, let w = d["Width"]?.comoEntero, let h = d["Height"]?.comoEntero {
            let bits = d["ImageMask"] == .booleano(true) ? 1 : d["BitsPerComponent"]?.comoEntero ?? 8
            let canales = ["RGB": 3, "DeviceRGB": 3, "CMYK": 4, "DeviceCMYK": 4][d["ColorSpace"]?.comoNombre ?? ""] ?? 1
            let n = (w * bits * canales + 7) / 8 * h
            if ini + n <= b.count { return ini + n }
        }
        var q = ini
        while q + 2 < b.count {
            if b[q] == 69, b[q + 1] == 73, q > ini, Lexico.esBlanco(b[q - 1]), Lexico.esBlanco(b[q + 2]) {
                // "EI" también puede salir por azar dentro de la imagen: lo que sigue tiene que ser texto.
                let sigue = b[(q + 2)..<min(q + 14, b.count)]
                if sigue.allSatisfy({ Lexico.esBlanco($0) || ($0 >= 32 && $0 < 127) }) { return q - 1 }
            }
            q += 1
        }
        return b.count
    }

    static func escribir(_ ops: [Op]) -> Data {
        var r = Data()
        for op in ops {
            if op.nombre == "BI", let datos = op.datos {
                r.append(contentsOf: "BI ".utf8)
                for (k, v) in op.args.first?.diccionario ?? [:] {
                    Obj.nombre(k).escribir(en: &r) { ($0, 0) }
                    r.append(32)
                    v.escribir(en: &r) { ($0, 0) }
                    r.append(32)
                }
                r.append(contentsOf: "ID ".utf8)
                r.append(datos)
                r.append(contentsOf: "\nEI\n".utf8)
                continue
            }
            for a in op.args {
                a.escribir(en: &r) { ($0, 0) }
                r.append(32)
            }
            r.append(contentsOf: op.nombre.utf8)
            r.append(10)
        }
        return r
    }
}

/// Lo que hace falta de una letra tipográfica para saber dónde cae cada letra del texto.
final class FuentePDF {
    let nombre: String
    let compuesta: Bool
    /// Es falso cuando no se puede saber cuánto mide cada letra.
    private(set) var confiable = true
    private(set) var negrita = false
    private(set) var cursiva = false
    private(set) var conSerifa = false
    private(set) var monoespaciada = false
    private var anchos: [Int: Double] = [:]
    private var anchoFaltante = 0.0
    private(set) var escala = 0.001
    /// Alto de la letra en unidades del texto, de la base hacia abajo y hacia arriba.
    private(set) var abajo = 0.0
    private(set) var arriba = 0.5
    private var largos: [(Int, Int, Int)] = []
    private var cid: [(Int, Int, Int)]?
    /// Qué letra es cada código, si la fuente lo dice.
    private(set) lazy var letras = leerLetras()
    private let leerLetras: () -> [Int: String]

    init(_ doc: DocPDF, _ o: Obj) {
        let d = doc.resolver(o).diccionario ?? [:]
        leerLetras = { doc.letras(de: d) }
        nombre = doc.resolver(d["BaseFont"]).comoNombre ?? ""
        let tipo = doc.resolver(d["Subtype"]).comoNombre
        compuesta = tipo == "Type0"
        var descriptor = doc.resolver(d["FontDescriptor"]).diccionario
        if compuesta {
            let hija = doc.resolver(doc.resolver(d["DescendantFonts"]).lista?.first).diccionario ?? [:]
            descriptor = doc.resolver(hija["FontDescriptor"]).diccionario
            anchoFaltante = doc.resolver(hija["DW"]).numero ?? 1000
            leerAnchos(doc, doc.resolver(hija["W"]).lista ?? [])
            switch doc.resolver(d["Encoding"]) {
            case .nombre(let n):
                confiable = n == "Identity-H"
            case .flujo(let f):
                leerCMap(doc.descomprimir(f).datos)
                confiable = f.dic["UseCMap"] == nil && doc.resolver(f.dic["WMode"]).comoEntero ?? 0 == 0
            default: confiable = false
            }
        } else {
            let primero = doc.resolver(d["FirstChar"]).comoEntero ?? 0
            anchoFaltante = doc.resolver(descriptor?["MissingWidth"]).numero ?? 0
            if let w = doc.resolver(d["Widths"]).lista {
                for (i, x) in w.enumerated() { anchos[primero + i] = doc.resolver(x).numero ?? 0 }
            } else {
                anchosDelSistema()
            }
            if tipo == "Type3" {
                let m = doc.matriz(d["FontMatrix"])
                escala = m == .identity ? 0.001 : Double(m.a)
                if let c = doc.resolver(d["FontBBox"]).lista?.compactMap({ doc.resolver($0).numero }), c.count == 4, c[3] != c[1] {
                    abajo = min(c[1], c[3]) * Double(m.d)
                    arriba = max(c[1], c[3]) * Double(m.d)
                    if abajo > arriba { swap(&abajo, &arriba) }
                }
            }
        }
        let banderas = doc.resolver(descriptor?["Flags"]).comoEntero ?? 0, n = nombre.lowercased()
        monoespaciada = banderas & 1 != 0 || n.contains("courier") || n.contains("mono")
        conSerifa = banderas & 2 != 0 || n.contains("times") || n.contains("serif") && !n.contains("sans")
        cursiva = banderas & 64 != 0 || n.contains("italic") || n.contains("oblique")
        negrita = n.contains("bold") || n.contains("black") || (doc.resolver(descriptor?["FontWeight"]).numero ?? 400) >= 600
    }

    private func leerAnchos(_ doc: DocPDF, _ w: [Obj]) {
        var i = 0
        while i + 1 < w.count {
            guard let c = doc.resolver(w[i]).comoEntero else { break }
            if let lista = doc.resolver(w[i + 1]).lista {
                for (k, x) in lista.enumerated() { anchos[c + k] = doc.resolver(x).numero ?? 0 }
                i += 2
            } else if i + 2 < w.count, let hasta = doc.resolver(w[i + 1]).comoEntero, let x = doc.resolver(w[i + 2]).numero, hasta >= c, hasta - c < 70000 {
                for k in c...hasta { anchos[k] = x }
                i += 3
            } else {
                break
            }
        }
    }

    /// Las 14 fuentes básicas pueden venir sin medidas. Se toman de las del sistema, que miden lo mismo.
    private func anchosDelSistema() {
        let n = nombre.lowercased()
        var base = n.contains("courier") ? "Courier" : n.contains("times") ? "Times" : "Helvetica"
        let b = n.contains("bold"), i = n.contains("italic") || n.contains("oblique")
        if base == "Times" {
            base += b && i ? "-BoldItalic" : b ? "-Bold" : i ? "-Italic" : "-Roman"
        } else {
            base += b && i ? "-BoldOblique" : b ? "-Bold" : i ? "-Oblique" : ""
        }
        if n.contains("symbol") || n.contains("dingbats") { confiable = false }
        let f = CTFontCreateWithName(base as CFString, 1000, nil)
        for codigo in 32..<256 {
            guard let s = String(data: Data([UInt8(codigo)]), encoding: .windowsCP1252) else { continue }
            var letra = Array(s.utf16), g = [CGGlyph](repeating: 0, count: letra.count)
            guard CTFontGetGlyphsForCharacters(f, &letra, &g, letra.count) else { continue }
            anchos[codigo] = CTFontGetAdvancesForGlyphs(f, .horizontal, g, nil, 1)
        }
    }

    private func leerCMap(_ datos: Data) {
        var lex = Lexico([UInt8](datos), conReferencias: false), args: [Obj] = []
        var tabla: [(Int, Int, Int)] = []
        func n(_ o: Obj) -> Int {
            if case .cadena(let d) = o { return d.reduce(0) { $0 << 8 | Int($1) } }
            return o.comoEntero ?? 0
        }
        while true {
            switch lex.siguiente() {
            case .fin:
                cid = tabla
                return
            case .objeto(let o): args.append(o)
            case .palabra(let s):
                if s == "endcodespacerange" {
                    for i in stride(from: 0, to: args.count - 1, by: 2) {
                        if case .cadena(let d) = args[i] { largos.append((d.count, n(args[i]), n(args[i + 1]))) }
                    }
                } else if s == "endcidrange" {
                    for i in stride(from: 0, to: args.count - 2, by: 3) { tabla.append((n(args[i]), n(args[i + 1]), n(args[i + 2]))) }
                } else if s == "endcidchar" {
                    for i in stride(from: 0, to: args.count - 1, by: 2) { tabla.append((n(args[i]), n(args[i]), n(args[i + 1]))) }
                }
                args = []
            default: break
            }
        }
    }

    /// Parte una cadena en los códigos de sus letras.
    func codigos(_ d: Data) -> [(bytes: Data, codigo: Int)] {
        let b = [UInt8](d)
        guard compuesta else { return b.map { (Data([$0]), Int($0)) } }
        var r: [(Data, Int)] = [], i = 0
        while i < b.count {
            var n = 2
            if !largos.isEmpty {
                n = largos.map(\.0).min()!
                for k in 1...4 where i + k <= b.count {
                    let v = b[i..<i + k].reduce(0) { $0 << 8 | Int($1) }
                    if largos.contains(where: { $0.0 == k && $0.1 <= v && v <= $0.2 }) {
                        n = k
                        break
                    }
                }
            }
            let trozo = b[i..<min(i + n, b.count)]
            r.append((Data(trozo), trozo.reduce(0) { $0 << 8 | Int($1) }))
            i += n
        }
        return r
    }

    /// Cuánto avanza una letra, en unidades del texto.
    func ancho(_ codigo: Int) -> Double {
        var c = codigo
        if let cid { c = cid.first { $0.0 <= codigo && codigo <= $0.1 }.map { $0.2 + codigo - $0.0 } ?? 0 }
        return (anchos[c] ?? anchoFaltante) * escala
    }
}

struct EstadoTexto {
    var fuente: FuentePDF?
    var tamano = 0.0
    var entreLetras = 0.0
    var entrePalabras = 0.0
    var horizontal = 1.0
    var interlinea = 0.0
    var alza = 0.0
    var modo = 0
}

struct Estado {
    var ctm: CGAffineTransform
    var texto = EstadoTexto()
    var relleno: [Double] = [0, 0, 0]
}

/// Una letra del texto, con el sitio que ocupa en la página.
struct Letra {
    var bytes: Data
    var ancho: Double
    /// Las cuatro esquinas de la parte media de la letra, en coordenadas de la página.
    var esquinas: [CGPoint]
    /// Lo que hay que mover el texto para dejar el mismo hueco si se quita la letra.
    var hueco: Double
    /// Lleva el texto a la página: su origen es el punto donde se apoya la letra.
    var matriz: CGAffineTransform

    var caja: CGRect {
        let xs = esquinas.map(\.x), ys = esquinas.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
}

enum PiezaTexto {
    case letra(Letra)
    case ajuste(Double)
}

/// Recorre el contenido de una página y lleva la cuenta de dónde va cada cosa.
///
/// Las clases que la heredan deciden qué hacer con el texto, las imágenes y los trazos, y devuelven
/// las instrucciones que quedan en su lugar.
class Recorrido {
    let doc: DocPDF
    var estado: Estado
    private var pila: [Estado] = []
    private var tm = CGAffineTransform.identity
    private var tlm = CGAffineTransform.identity
    private var fuentes: [Int: FuentePDF] = [:]
    var recursos: [String: Obj] = [:]
    private(set) var nivel = 0
    /// Los recursos con los que terminó la última forma recorrida, por si el recorrido agregó alguno.
    private(set) var recursosDeForma: [String: Obj] = [:]

    init(_ doc: DocPDF) {
        self.doc = doc
        estado = Estado(ctm: .identity)
    }

    // Lo que cada recorrido cambia. Sin cambios, todo queda igual.
    func texto(_ op: Op, _ piezas: [PiezaTexto], _ tm: CGAffineTransform) -> [Op] { [op] }
    func imagen(_ op: Op, _ nombre: String, _ num: Int?, _ f: Flujo) -> [Op] { [op] }
    func imagenSuelta(_ op: Op) -> [Op] { [op] }
    func trazo(_ camino: [Op], _ pintar: Op) -> [Op] { camino + [pintar] }
    func forma(_ op: Op, _ nombre: String, _ num: Int?, _ f: Flujo) -> [Op] {
        _ = recorrerForma(f)
        return [op]
    }
    func otra(_ op: Op) -> [Op] { [op] }

    func recorrerPagina(_ pagina: Int) -> [Op] {
        recursos = doc.resolver(doc.obtener(pagina).diccionario?["Resources"]).diccionario ?? [:]
        estado = Estado(ctm: .identity)
        pila = []
        return recorrer(Contenido.leer(doc.contenido(pagina)))
    }

    /// Recorre un bloque de contenido reutilizable con su propia posición y sus propios recursos.
    func recorrerForma(_ f: Flujo) -> [Op] {
        guard nivel < 12 else { return [] }
        let (e, p, r, a, c) = (estado, pila, recursos, tm, tlm)
        nivel += 1
        defer {
            nivel -= 1
            (estado, pila, recursos, tm, tlm) = (e, p, r, a, c)
        }
        estado.ctm = doc.matriz(f.dic["Matrix"]).concatenating(estado.ctm)
        pila = []
        if let propios = doc.resolver(f.dic["Resources"]).diccionario { recursos = propios }
        let ops = recorrer(Contenido.leer(doc.descomprimir(f).datos))
        recursosDeForma = recursos
        return ops
    }

    func recurso(_ clase: String, _ nombre: String) -> Obj? { doc.resolver(recursos[clase]).diccionario?[nombre] }

    private func fuente(_ o: Obj?) -> FuentePDF? {
        guard let o else { return nil }
        if case .ref(let n) = o {
            if let f = fuentes[n] { return f }
            let f = FuentePDF(doc, o)
            fuentes[n] = f
            return f
        }
        return FuentePDF(doc, o)
    }

    func recorrer(_ ops: [Op]) -> [Op] {
        var r: [Op] = [], camino: [Op] = []
        r.reserveCapacity(ops.count)
        for op in ops {
            switch op.nombre {
            case "q":
                pila.append(estado)
                r.append(op)
            case "Q":
                if let e = pila.popLast() { estado = e }
                r.append(op)
            case "cm":
                if op.args.count == 6 {
                    estado.ctm = CGAffineTransform(a: op.num(0), b: op.num(1), c: op.num(2), d: op.num(3), tx: op.num(4), ty: op.num(5)).concatenating(estado.ctm)
                }
                r.append(op)
            case "BT":
                tm = .identity
                tlm = .identity
                r.append(op)
            case "Tf":
                estado.texto.fuente = fuente(recurso("Font", op.args.first?.comoNombre ?? ""))
                estado.texto.tamano = op.num(1)
                r.append(op)
            case "Tc": estado.texto.entreLetras = op.num(0); r.append(op)
            case "Tw": estado.texto.entrePalabras = op.num(0); r.append(op)
            case "Tz": estado.texto.horizontal = op.num(0) / 100; r.append(op)
            case "TL": estado.texto.interlinea = op.num(0); r.append(op)
            case "Ts": estado.texto.alza = op.num(0); r.append(op)
            case "Tr": estado.texto.modo = Int(op.num(0)); r.append(op)
            case "Td", "TD":
                if op.nombre == "TD" { estado.texto.interlinea = -op.num(1) }
                bajarLinea(op.num(0), op.num(1))
                r.append(op)
            case "Tm":
                tlm = CGAffineTransform(a: op.num(0), b: op.num(1), c: op.num(2), d: op.num(3), tx: op.num(4), ty: op.num(5))
                tm = tlm
                r.append(op)
            case "T*":
                bajarLinea(0, -estado.texto.interlinea)
                r.append(op)
            case "Tj", "TJ":
                r += mostrar(op, op.nombre == "TJ" ? op.args.first?.lista ?? [] : op.args)
            case "'":
                bajarLinea(0, -estado.texto.interlinea)
                r.append(Op("T*"))
                r += mostrar(Op("Tj", op.args), op.args)
            case "\"":
                estado.texto.entrePalabras = op.num(0)
                estado.texto.entreLetras = op.num(1)
                bajarLinea(0, -estado.texto.interlinea)
                r += [Op("Tw", [.real(op.num(0))]), Op("Tc", [.real(op.num(1))]), Op("T*")]
                r += mostrar(Op("Tj", Array(op.args.suffix(1))), Array(op.args.suffix(1)))
            case "gs":
                if let g = doc.resolver(recurso("ExtGState", op.args.first?.comoNombre ?? "")).diccionario,
                   let f = doc.resolver(g["Font"]).lista, f.count == 2 {
                    estado.texto.fuente = fuente(f[0])
                    estado.texto.tamano = f[1].numero ?? 0
                }
                r.append(op)
            case "g": estado.relleno = [op.num(0), op.num(0), op.num(0)]; r.append(op)
            case "rg": estado.relleno = [op.num(0), op.num(1), op.num(2)]; r.append(op)
            case "k":
                estado.relleno = (0..<3).map { (1 - op.num($0)) * (1 - op.num(3)) }
                r.append(op)
            case "sc", "scn":
                let n = op.args.compactMap(\.numero)
                if n.count == 1 { estado.relleno = [n[0], n[0], n[0]] }
                if n.count == 3 { estado.relleno = n }
                if n.count == 4 { estado.relleno = (0..<3).map { (1 - n[$0]) * (1 - n[3]) } }
                r.append(op)
            case "m", "l", "c", "v", "y", "h", "re", "W", "W*":
                camino.append(op)
            case "S", "s", "f", "F", "f*", "B", "B*", "b", "b*", "n":
                r += trazo(camino, op)
                camino = []
            case "Do":
                let nombre = op.args.first?.comoNombre ?? "", o = recurso("XObject", nombre)
                guard case .flujo(let f) = doc.resolver(o) else {
                    r.append(op)
                    continue
                }
                if doc.resolver(f.dic["Subtype"]).comoNombre == "Form" {
                    r += forma(op, nombre, o?.referencia, f)
                } else {
                    r += imagen(op, nombre, o?.referencia, f)
                }
            case "BI": r += imagenSuelta(op)
            default: r += otra(op)
            }
        }
        return r + camino
    }

    private func bajarLinea(_ x: Double, _ y: Double) {
        tlm = CGAffineTransform(translationX: x, y: y).concatenating(tlm)
        tm = tlm
    }

    private func mostrar(_ op: Op, _ partes: [Obj]) -> [Op] {
        let t = estado.texto, inicio = tm
        var piezas: [PiezaTexto] = []
        for parte in partes {
            if let n = parte.numero {
                tm = CGAffineTransform(translationX: -n / 1000 * t.tamano * t.horizontal, y: 0).concatenating(tm)
                piezas.append(.ajuste(n))
                continue
            }
            guard case .cadena(let d) = parte, let f = t.fuente else { continue }
            for (bytes, codigo) in f.codigos(d) {
                let w = f.ancho(codigo)
                let avance = w * t.tamano + t.entreLetras + (bytes.count == 1 && codigo == 32 ? t.entrePalabras : 0)
                let m = tm.concatenating(estado.ctm)
                let x1 = w * t.tamano * t.horizontal, y0 = f.abajo * t.tamano + t.alza, y1 = f.arriba * t.tamano + t.alza
                let esquinas = [CGPoint(x: 0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1), CGPoint(x: 0, y: y1)].map { $0.applying(m) }
                piezas.append(.letra(Letra(bytes: bytes, ancho: w, esquinas: esquinas, hueco: t.tamano == 0 ? 0 : -avance / t.tamano * 1000, matriz: m)))
                tm = CGAffineTransform(translationX: avance * t.horizontal, y: 0).concatenating(tm)
            }
        }
        return texto(op, piezas, inicio)
    }
}
