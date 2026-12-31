import AppKit
import Foundation
import PDFKit

public enum Comparar {
    public struct Diferencia: Sendable, Identifiable {
        public let id = UUID()
        public var antes: String
        public var despues: String
        public var paginaAntes: Int?
        public var paginaDespues: Int?
    }

    public struct Comparacion: Sendable {
        /// Las zonas que cambiaron en cada documento, por página.
        public var quitado: [Int: [CGRect]] = [:]
        public var agregado: [Int: [CGRect]] = [:]
        public var diferencias: [Diferencia] = []
        /// Páginas con el mismo texto que se ven distintas, por ejemplo por una imagen.
        public var visuales: [Int] = []
    }

    private struct Palabra {
        var s: String
        var pagina: Int
        /// En el texto de PDFKit.
        var rango: NSRange
    }

    private static func palabras(_ url: URL, _ doc: PDFDocument) throws -> [Palabra] {
        try LectorDeTexto(url).leer(doc).enumerated().flatMap { i, t -> [Palabra] in
            var r: [Palabra] = [], ini = 0
            let s = t.s as NSString, blancos = CharacterSet.whitespacesAndNewlines
            for k in 0...s.length {
                let corta = k == s.length || (UnicodeScalar(s.character(at: k)).map(blancos.contains) ?? false)
                if corta {
                    let rango = NSRange(location: ini, length: k - ini)
                    if k > ini { r.append(Palabra(s: s.substring(with: rango), pagina: i, rango: t.enPDFKit(rango))) }
                    ini = k + 1
                }
            }
            return r
        }
    }

    public static func comparar(_ a: URL, _ b: URL) throws -> Comparacion {
        let da = try Archivos.abrir(a), db = try Archivos.abrir(b), pa = try palabras(a, da), pb = try palabras(b, db)
        var c = Comparacion()
        for (ra, rb) in try cambios(pa.map(\.s), pb.map(\.s)) {
            func marcar(_ doc: PDFDocument, _ ps: ArraySlice<Palabra>, _ en: inout [Int: [CGRect]]) {
                for (i, grupo) in Dictionary(grouping: ps, by: \.pagina) {
                    guard let p = doc.page(at: i), let f = grupo.first, let u = grupo.last,
                          let s = p.selection(for: NSRange(location: f.rango.location, length: NSMaxRange(u.rango) - f.rango.location)) else { continue }
                    en[i, default: []] += s.selectionsByLine().map { $0.bounds(for: p) }.filter { $0.width > 0 }
                }
            }
            marcar(da, pa[ra], &c.quitado)
            marcar(db, pb[rb], &c.agregado)
            c.diferencias.append(Diferencia(antes: pa[ra].map(\.s).joined(separator: " "), despues: pb[rb].map(\.s).joined(separator: " "),
                                            paginaAntes: pa[ra].first?.pagina, paginaDespues: pb[rb].first?.pagina))
        }
        for i in 0..<min(da.pageCount, db.pageCount) where c.quitado[i] == nil && c.agregado[i] == nil {
            guard let x = Imagenes.pagina(da.page(at: i)!, ppp: 40), let y = Imagenes.pagina(db.page(at: i)!, ppp: 40) else { continue }
            guard let m = DocPDF.pixeles(x, gris: true), let n = DocPDF.pixeles(y, gris: true) else { continue }
            if m.count != n.count || zip(m, n).filter({ abs(Int($0) - Int($1)) > 40 }).count > m.count / 2000 { c.visuales.append(i) }
        }
        return c
    }

    /// Los tramos que cambian entre dos listas de palabras.
    static func cambios(_ a: [String], _ b: [String]) throws -> [(Range<Int>, Range<Int>)] {
        var r: [(Range<Int>, Range<Int>)] = []
        func entre(_ ra: Range<Int>, _ rb: Range<Int>) throws {
            try Task.checkCancellation()
            var ra = ra, rb = rb
            while let x = ra.first, let y = rb.first, a[x] == b[y] { (ra, rb) = (x + 1..<ra.upperBound, y + 1..<rb.upperBound) }
            while let x = ra.last, let y = rb.last, a[x] == b[y] { (ra, rb) = (ra.lowerBound..<x, rb.lowerBound..<y) }
            guard !ra.isEmpty || !rb.isEmpty else { return }
            guard !ra.isEmpty, !rb.isEmpty else { return r.append((ra, rb)) }
            if ra.count + rb.count > 400 {
                // En tramos largos se usan de guía las palabras que salen una sola vez en cada lado y en el mismo orden.
                let guias = guiasComunes(ra, rb)
                if !guias.isEmpty {
                    var (i, j) = (ra.lowerBound, rb.lowerBound)
                    for (x, y) in guias {
                        try entre(i..<x, j..<y)
                        (i, j) = (x + 1, y + 1)
                    }
                    return try entre(i..<ra.upperBound, j..<rb.upperBound)
                }
                if ra.count + rb.count > 6000 { return try saltando(ra, rb) }
            }
            let d = Array(b[rb]).difference(from: Array(a[ra]))
            var quita: Set<Int> = [], pone: Set<Int> = []
            for x in d {
                switch x {
                case .remove(let o, _, _): quita.insert(ra.lowerBound + o)
                case .insert(let o, _, _): pone.insert(rb.lowerBound + o)
                }
            }
            var (i, j) = (ra.lowerBound, rb.lowerBound)
            while i < ra.upperBound || j < rb.upperBound {
                let (i0, j0) = (i, j)
                while i < ra.upperBound, quita.contains(i) { i += 1 }
                while j < rb.upperBound, pone.contains(j) { j += 1 }
                if i > i0 || j > j0 { r.append((i0..<i, j0..<j)) } else { (i, j) = (i + 1, j + 1) }
            }
        }
        /// Sin palabras guía, avanza hasta la primera diferencia y busca cerca dónde vuelven a coincidir cuatro palabras.
        func saltando(_ ra: Range<Int>, _ rb: Range<Int>) throws {
            var (i, j) = (ra.lowerBound, rb.lowerBound)
            func coincide(_ x: Int, _ y: Int) -> Bool {
                (0..<4).allSatisfy { x + $0 >= ra.upperBound || y + $0 >= rb.upperBound ? x + $0 >= ra.upperBound && y + $0 >= rb.upperBound : a[x + $0] == b[y + $0] }
            }
            while i < ra.upperBound, j < rb.upperBound {
                if a[i] == b[j] {
                    (i, j) = (i + 1, j + 1)
                    continue
                }
                try Task.checkCancellation()
                var salto: (Int, Int)?
                buscar: for d in 1...1500 {
                    for x in 0...d where i + x <= ra.upperBound && j + d - x <= rb.upperBound && coincide(i + x, j + d - x) {
                        salto = (i + x, j + d - x)
                        break buscar
                    }
                }
                guard let s = salto else { return r.append((i..<ra.upperBound, j..<rb.upperBound)) }
                r.append((i..<s.0, j..<s.1))
                (i, j) = s
            }
            if i < ra.upperBound || j < rb.upperBound { r.append((i..<ra.upperBound, j..<rb.upperBound)) }
        }
        func guiasComunes(_ ra: Range<Int>, _ rb: Range<Int>) -> [(Int, Int)] {
            func unicas(_ v: [String], _ r: Range<Int>) -> [String: Int] {
                Dictionary(r.map { (v[$0], $0) }) { _, _ in -1 }.filter { $0.value >= 0 }
            }
            let ub = unicas(b, rb), pares = unicas(a, ra).compactMap { k, x in ub[k].map { (x, $0) } }.sorted { $0.0 < $1.0 }
            // La subsecuencia creciente más larga: guías que no se cruzan.
            var colas: [Int] = [], previo = [Int](repeating: -1, count: pares.count)
            for (i, p) in pares.enumerated() {
                var (lo, hi) = (0, colas.count)
                while lo < hi {
                    let m = (lo + hi) / 2
                    if pares[colas[m]].1 < p.1 { lo = m + 1 } else { hi = m }
                }
                if lo > 0 { previo[i] = colas[lo - 1] }
                if lo == colas.count { colas.append(i) } else { colas[lo] = i }
            }
            var s: [(Int, Int)] = [], k = colas.last ?? -1
            while k >= 0 {
                s.append(pares[k])
                k = previo[k]
            }
            return s.reversed()
        }
        try entre(0..<a.count, 0..<b.count)
        // Tramos separados por una sola palabra igual se leen mejor como un solo cambio.
        return r.reduce(into: []) { s, x in
            if let u = s.last, x.0.lowerBound - u.0.upperBound <= 1, x.1.lowerBound - u.1.upperBound <= 1 {
                s[s.count - 1] = (u.0.lowerBound..<x.0.upperBound, u.1.lowerBound..<x.1.upperBound)
            } else {
                s.append(x)
            }
        }
    }

    /// Un PDF con los dos documentos lado a lado y los cambios marcados.
    public static func informe(_ a: URL, _ b: URL, _ c: Comparacion, en carpeta: URL?) throws -> Resultado {
        let da = try Archivos.abrir(a), db = try Archivos.abrir(b), datos = NSMutableData()
        guard let ctx = CGContext(consumer: CGDataConsumer(data: datos)!, mediaBox: nil, nil) else { throw ErrorPDF("No se pudo armar el informe.") }
        let f = CTFontCreateWithName("Helvetica" as CFString, 9, nil)
        for i in 0..<max(da.pageCount, db.pageCount) {
            var caja = CGRect(x: 0, y: 0, width: 1000, height: 660)
            ctx.beginPage(mediaBox: &caja)
            for (k, doc) in [da, db].enumerated() {
                let x0 = 20 + 490 * Double(k)
                ctx.textPosition = CGPoint(x: x0, y: 642)
                CTLineDraw(Marcas.linea(tr("\([a, b][k].lastPathComponent), página \(i + 1)"), f, CGColor(gray: 0, alpha: 1)), ctx)
                guard let p = doc.page(at: i) else { continue }
                let r = p.bounds(for: .cropBox), t = p.rotation % 180 == 0 ? r.size : CGSize(width: r.height, height: r.width)
                let e = min(470 / t.width, 615 / t.height)
                ctx.saveGState()
                ctx.translateBy(x: x0, y: 635 - t.height * e)
                ctx.scaleBy(x: e, y: e)
                ctx.setStrokeColor(CGColor(gray: 0.7, alpha: 1))
                ctx.stroke(CGRect(origin: .zero, size: t))
                ctx.saveGState()
                p.draw(with: .cropBox, to: ctx)
                ctx.restoreGState()
                p.transform(ctx, for: .cropBox)
                ctx.setBlendMode(.multiply)
                ctx.setFillColor(k == 0 ? CGColor(srgbRed: 0.98, green: 0.75, blue: 0.72, alpha: 1) : CGColor(srgbRed: 0.72, green: 0.9, blue: 0.78, alpha: 1))
                ctx.fill((k == 0 ? c.quitado : c.agregado)[i] ?? [])
                ctx.restoreGState()
            }
            ctx.endPage()
        }
        ctx.closePDF()
        let salida = Archivos.salida(para: b, sufijo: Funcion.comparar.sufijo, en: carpeta)
        try Archivos.guardar(datos as Data, en: salida)
        return Resultado(archivos: [salida])
    }
}
