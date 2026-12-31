import Foundation
import PDFKit

/// Un texto que se busca en las páginas como se ve en ellas, sin importar las tildes, las mayúsculas ni cómo está escrito por dentro.
struct Frase {
    private struct Patron {
        /// Sin espacios ni guiones, para descartar rápido las páginas donde no puede estar.
        var junto: String
        var seguida: NSRegularExpression, separada: NSRegularExpression
        var letras: Int

        init(_ palabras: ArraySlice<Substring>, _ completa: Bool) {
            func patron(_ entreLetras: String) -> NSRegularExpression {
                let p = palabras.map { $0.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: entreLetras) }.joined(separator: #"\s+"#)
                return try! NSRegularExpression(pattern: completa ? #"(?<![\p{L}\d])"# + p + #"(?![\p{L}\d])"# : p, options: .caseInsensitive)
            }
            junto = TextoDePagina.junto(palabras.joined())
            letras = palabras.reduce(0) { $0 + $1.utf16.count }
            // Una palabra puede estar partida con un guion al final del renglón.
            seguida = patron(#"(?:[-\u00AD\u2010]\s*\n\s*)?"#)
            separada = patron(#"\s*"#)
        }

        func tramos(_ t: TextoDePagina) -> [NSRange] {
            guard t.junto.contains(junto) else { return [] }
            let todo = NSRange(location: 0, length: t.llano.utf16.count), seguidas = seguida.matches(in: t.llano, range: todo).map(\.range)
            // En un título las letras pueden ir separadas. Solo cuenta si casi todas lo están, para no confundir "pana" con "pan a".
            let sueltas = separada.matches(in: t.llano, range: todo).map(\.range).filter { r in
                (r.length - letras) * 2 >= letras && !seguidas.contains { NSIntersectionRange($0, r).length > 0 }
            }
            return seguidas + sueltas
        }
    }

    private let entera: Patron
    /// Las dos partes en que puede quedar si PDFKit la entrega en desorden.
    private let partes: [(Patron, Patron)]

    /// Con `completa`, no cuenta si hace parte de una palabra más larga.
    init?(_ texto: String, completa: Bool = false) {
        let palabras = TextoDePagina.llano(texto).split(whereSeparator: \.isWhitespace)
        guard !palabras.isEmpty else { return nil }
        entera = Patron(palabras[...], completa)
        partes = palabras.indices.dropFirst().map { (Patron(palabras[..<$0], completa), Patron(palabras[$0...], completa)) }
    }

    /// Los lugares donde está, en el texto de PDFKit.
    func tramos(_ t: TextoDePagina, _ p: PDFPage) -> [NSRange] {
        var r = entera.tramos(t).map(t.deLlano)
        func puesto(_ x: NSRange) -> Bool { r.contains { NSIntersectionRange($0, x).length > 0 } }
        // PDFKit a veces entrega las partes de un título en otro orden. Ahí se busca cada parte y se mira si en la página van seguidas.
        for (a, b) in partes where t.junto.contains(a.junto) && t.junto.contains(b.junto) {
            let finales = a.tramos(t).map(t.deLlano).filter { !puesto($0) }
            guard !finales.isEmpty else { continue }
            let inicios = b.tramos(t).map(t.deLlano).filter { !puesto($0) }
            for x in finales {
                if let y = inicios.first(where: { Self.sigue(x, $0, p) }) { r += [x, y] }
            }
        }
        return r
    }

    /// Si un tramo viene justo después del otro, o uno termina su renglón y el otro empieza el de abajo.
    private static func sigue(_ a: NSRange, _ b: NSRange, _ p: PDFPage) -> Bool {
        guard let x = p.selection(for: a)?.selectionsByLine().last?.bounds(for: p), let y = p.selection(for: b)?.selectionsByLine().first?.bounds(for: p) else { return false }
        let alto = y.height
        guard alto > 0 else { return false }
        // También puede seguir en el mismo renglón, si PDFKit entrega antes otra cosa.
        if abs(x.midY - y.midY) < 0.3 * alto { return (-0.2 * alto...1.2 * alto).contains(y.minX - x.maxX) }
        guard (0.5 * alto...2.6 * alto).contains(x.midY - y.midY), y.minX < x.maxX else { return false }
        func vacio(_ desde: Double, _ c: CGRect) -> Bool {
            (p.selection(for: CGRect(x: desde, y: c.midY - 0.15 * alto, width: 0.85 * alto, height: 0.3 * alto))?.string ?? "").allSatisfy(\.isWhitespace)
        }
        return vacio(x.maxX + 0.15 * alto, x) && vacio(y.minX - alto, y)
    }
}
