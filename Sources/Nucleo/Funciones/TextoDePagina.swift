import Foundation
import PDFKit

/// El texto de una página con los espacios que PDFKit deja por fuera.
///
/// Muchos PDF no escriben los espacios, solo dejan el hueco entre las palabras. Si el hueco es angosto, PDFKit entrega "AnaPrueba",
/// y buscar "Ana Prueba" no encuentra nada. Aquí cada hueco se mide con las letras que lee la app y el espacio se pone donde falta.
struct TextoDePagina {
    let s: String
    /// Sin tildes ni mayúsculas, y además sin espacios ni guiones.
    let llano: String, junto: String
    /// El lugar que tiene en el texto de PDFKit cada unidad UTF-16 de `s`. Un espacio agregado lleva el de la letra que sigue.
    private let sitios: [Int]
    private let sitiosLlanos: [ClosedRange<Int>]
    /// Si se le puso algún espacio.
    let corregido: Bool

    /// El lugar en el texto de PDFKit de un tramo de `llano`.
    func deLlano(_ r: NSRange) -> NSRange {
        guard r.length > 0, NSMaxRange(r) <= sitiosLlanos.count else { return NSRange(location: 0, length: 0) }
        let ini = sitiosLlanos[r.location].lowerBound
        return NSRange(location: ini, length: sitiosLlanos[NSMaxRange(r) - 1].upperBound + 1 - ini)
    }

    /// Lo que dice un tramo del texto de PDFKit, con sus espacios.
    func desde(_ r: NSRange) -> String {
        func primero(_ x: Int) -> Int {
            var (a, b) = (0, sitios.count)
            while a < b { let m = (a + b) / 2; if sitios[m] < x { a = m + 1 } else { b = m } }
            return a
        }
        let ini = primero(r.location)
        return (s as NSString).substring(with: NSRange(location: ini, length: primero(NSMaxRange(r)) - ini)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// El mismo tramo en el texto de PDFKit, que es el que sirve para seleccionarlo en la página.
    func enPDFKit(_ r: NSRange) -> NSRange {
        guard r.length > 0, NSMaxRange(r) <= sitios.count else { return NSRange(location: 0, length: 0) }
        let ini = sitios[r.location]
        return NSRange(location: ini, length: sitios[NSMaxRange(r) - 1] + 1 - ini)
    }

    /// Un texto sin tildes ni mayúsculas, y con las letras unidas, como "ﬁ", por separado.
    static func llano(_ s: String) -> String {
        s.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Lo mismo, sin espacios ni guiones.
    static func junto(_ s: String) -> String { llano(s).filter { !$0.isWhitespace && !"-\u{AD}\u{2010}".contains($0) } }

    fileprivate init(_ original: String, espacios: Set<Int>) {
        corregido = !espacios.isEmpty
        if corregido {
            var u: [UInt16] = [], sitios: [Int] = []
            for (k, x) in original.utf16.enumerated() {
                if espacios.contains(k) {
                    u.append(32)
                    sitios.append(k)
                }
                u.append(x)
                sitios.append(k)
            }
            (s, self.sitios) = (String(decoding: u, as: UTF16.self), sitios)
        } else {
            (s, sitios) = (original, Array(0..<original.utf16.count))
        }
        var u: [UInt16] = [], deDonde: [ClosedRange<Int>] = [], k = 0
        for c in s {
            let n = c.utf16.count, sitio = sitios[k]...sitios[k + n - 1]
            if let a = c.asciiValue, n == 1 {
                u.append(UInt16(a >= 65 && a <= 90 ? a + 32 : a))
                deDonde.append(sitio)
            } else {
                for x in Self.llano(String(c)).utf16 {
                    u.append(x)
                    deDonde.append(sitio)
                }
            }
            k += n
        }
        (llano, sitiosLlanos) = (String(decoding: u, as: UTF16.self), deDonde)
        junto = Self.junto(llano)
    }
}

/// Lee el texto de las páginas de un documento.
final class LectorDeTexto {
    private struct Suelta {
        /// Dónde empieza y dónde termina la letra a lo largo de su renglón, y la altura de su base.
        var inicio: Double, fin: Double, base: Double
        var tamano: Double
        /// Hacia dónde se lee: 0 a la derecha, 1 hacia arriba, 2 a la izquierda y 3 hacia abajo.
        var lado: Int
    }

    private final class Lector: Recorrido {
        var letras: [Suelta] = []
        override func texto(_ op: Op, _ piezas: [PiezaTexto], _ tm: CGAffineTransform) -> [Op] {
            guard estado.texto.fuente?.confiable == true else { return [op] }
            for case .letra(let l) in piezas where l.ancho > 0 {
                let m = l.matriz, t = estado.texto, largo = hypot(m.a, m.b)
                guard largo > 0 else { continue }
                let (dx, dy) = (m.a / largo, m.b / largo)
                let lado = dx > 0.99 ? 0 : dy > 0.99 ? 1 : dx < -0.99 ? 2 : dy < -0.99 ? 3 : -1
                guard lado >= 0 else { continue }
                let inicio = LectorDeTexto.alo(CGPoint(x: m.tx, y: m.ty), lado)
                letras.append(Suelta(inicio: inicio.x, fin: inicio.x + l.ancho * t.tamano * t.horizontal * largo, base: inicio.y, tamano: abs(t.tamano) * hypot(m.c, m.d), lado: lado))
            }
            return [op]
        }
    }

    /// Un punto medido a lo largo del renglón y a través de él.
    fileprivate static func alo(_ p: CGPoint, _ lado: Int) -> CGPoint {
        switch lado {
        case 0: p
        case 1: CGPoint(x: p.y, y: -p.x)
        case 2: CGPoint(x: -p.x, y: -p.y)
        default: CGPoint(x: -p.y, y: p.x)
        }
    }

    private let doc: DocPDF?
    private let paginas: [Int]

    /// Si el archivo no se puede leer por dentro, queda el texto de PDFKit.
    init(_ doc: DocPDF?) {
        self.doc = doc
        paginas = doc?.paginas() ?? []
    }

    convenience init(_ url: URL) { self.init(try? Archivos.abrirEstructura(url)) }

    /// El texto de todas las páginas.
    func leer(_ vista: PDFDocument) throws -> [TextoDePagina] {
        try (0..<vista.pageCount).map { i in
            try Task.checkCancellation()
            return autoreleasepool { vista.page(at: i).map { leer($0, i) } ?? TextoDePagina("", espacios: []) }
        }
    }

    func leer(_ p: PDFPage, _ i: Int) -> TextoDePagina {
        let s = p.string ?? ""
        guard let doc, i < paginas.count, !s.isEmpty else { return TextoDePagina(s, espacios: []) }
        let l = Lector(doc)
        _ = l.recorrerPagina(paginas[i])
        return TextoDePagina(s, espacios: Self.faltan(Array(s.utf16), l.letras) { p.selection(for: NSRange(location: $0, length: 1))?.bounds(for: p) ?? .zero })
    }

    /// Cuánto más ancho que los demás de su renglón tiene que ser un hueco para ser un espacio, en proporción al tamaño de la letra.
    /// Se probó con 189 PDF reales desde 0,08 hasta 0,2. Con menos empiezan a sobrar espacios.
    private static let minimo = 0.14

    /// El hueco que hay antes de una letra en su renglón, y las letras que tiene a los lados.
    private struct Hueco {
        var desde: Double, hasta: Double
        /// Dónde puede empezar la letra de antes y dónde puede terminar la de después, porque PDFKit reparte los huecos entre las letras.
        var antes: ClosedRange<Double>, despues: ClosedRange<Double>
        var tamano: Double
    }

    /// Los huecos más anchos que lo normal, por renglones de arriba abajo.
    private static func huecos(_ letras: [Suelta]) -> [(lado: Int, base: Double, tamano: Double, huecos: [Hueco])] {
        var r: [(lado: Int, base: Double, tamano: Double, huecos: [Hueco])] = [], fila: [Suelta] = []
        func cerrar() {
            defer { fila = [] }
            guard fila.count > 1 else { return }
            fila.sort { $0.inicio < $1.inicio }
            // Algunos programas hacen la negrita escribiendo la letra dos veces.
            let f = fila.enumerated().filter { k, l in k == 0 || l.inicio - fila[k - 1].inicio > 0.05 * l.tamano || l.fin - fila[k - 1].fin > 0.05 * l.tamano }.map(\.element)
            var tramos: [[Hueco]] = [[]]
            for k in f.indices.dropFirst() {
                let a = f[k - 1], b = f[k], d = 0.08 * b.tamano
                let h = Hueco(desde: a.fin, hasta: b.inicio, antes: min(k > 1 ? f[k - 2].fin : a.inicio, a.inicio) - d...a.inicio + d,
                              despues: b.fin - d...max(k + 1 < f.count ? f[k + 1].inicio : b.fin, b.fin) + d, tamano: max(a.tamano, b.tamano))
                if h.hasta - h.desde > 1.5 * h.tamano { tramos.append([]) }
                tramos[tramos.count - 1].append(h)
            }
            var salen: [Hueco] = []
            for t in tramos where !t.isEmpty {
                func ancho(_ h: Hueco) -> Double { (h.hasta - h.desde) / h.tamano }
                let comun = max(0, t.map(ancho).sorted()[(t.count - 1) / 2])
                salen += t.filter { ancho($0) > 1.5 || ancho($0) - comun > minimo }
            }
            if !salen.isEmpty { r.append((fila[0].lado, fila[0].base, fila.map(\.tamano).max()!, salen)) }
        }
        for l in letras.sorted(by: { ($0.lado, -$0.base) < ($1.lado, -$1.base) }) {
            if let f = fila.first, f.lado != l.lado || abs(f.base - l.base) > 0.15 * l.tamano { cerrar() }
            fila.append(l)
        }
        cerrar()
        return r
    }

    /// Los lugares del texto donde va un espacio antes de la letra.
    private static func faltan(_ s: [UInt16], _ letras: [Suelta], _ caja: (Int) -> CGRect) -> Set<Int> {
        let filas = huecos(letras)
        guard !filas.isEmpty else { return [] }
        func blanco(_ c: UInt16) -> Bool { c == 32 || c == 10 || c == 13 || c == 9 || c == 0xA0 }
        var r: Set<Int> = []
        let cajas = s.indices.map { blanco(s[$0]) ? CGRect.null : caja($0) }
        // Los renglones por su altura, para no mirarlos todos con cada letra.
        let alto = filas.map(\.tamano).max()!
        struct Franja: Hashable { var lado: Int, y: Int }
        func franja(_ y: Double) -> Int { Int((y / alto).rounded(.down)) }
        let porAltura = Dictionary(grouping: filas.indices) { Franja(lado: filas[$0].lado, y: franja(filas[$0].base)) }
        let lados = Set(filas.map(\.lado))
        for k in s.indices.dropFirst() where !cajas[k].isNull && !cajas[k - 1].isNull {
            let cerca = lados.flatMap { lado -> [Int] in
                let y = franja(alo(CGPoint(x: cajas[k].midX, y: cajas[k].midY), lado).y)
                return (y - 1...y + 1).flatMap { porAltura[Franja(lado: lado, y: $0)] ?? [] }
            }
            for f in cerca.map({ filas[$0] }) {
                func tramo(_ c: CGRect) -> (ini: Double, fin: Double, y: Double) {
                    let a = alo(c.origin, f.lado), b = alo(CGPoint(x: c.maxX, y: c.maxY), f.lado)
                    return (min(a.x, b.x), max(a.x, b.x), (a.y + b.y) / 2)
                }
                let c = tramo(cajas[k]), t = f.tamano, d = 0.08 * t
                let a = tramo(cajas[k - 1])
                // Si en el hueco hay algo, como el número de una nota, las letras seguidas del texto no son las de los lados.
                guard abs(a.y - c.y) < 0.5 * t, abs(a.fin - c.ini) < d,
                      let h = f.huecos.first(where: { c.ini > $0.desde - d && c.ini < $0.hasta + d && a.ini < $0.desde - 0.02 * t && c.fin > $0.hasta + 0.02 * t }),
                      // La mitad de la caja queda un poco arriba de la base. El renglón vecino puede estar muy cerca.
                      abs(c.y - f.base - 0.25 * h.tamano) < 0.4 * h.tamano else { continue }
                // Las letras de los lados tienen que caer donde las leyó la app. Una sola letra, como "ffi", puede ser hasta tres del texto.
                // Donde PDFKit junta dos renglones, los sitios que da no son exactos y no se toca nada.
                let empieza = (max(0, k - 3)..<k).contains { h.antes.contains(tramo(cajas[$0]).ini) }
                let termina = (k..<min(s.count, k + 3)).contains { h.despues.contains(tramo(cajas[$0]).fin) }
                if empieza, termina { r.insert(k) }
            }
        }
        return r
    }
}
