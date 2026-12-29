import Foundation
import PDFKit

/// Busca dónde empieza cada archivo según lo que hay en las páginas: un texto, los capítulos del índice o las páginas en blanco.
enum PorContenido {
    struct Parte: Equatable {
        var paginas: [Int]
        /// Lo que distingue a esta parte, como el número de la factura. Va en el nombre del archivo.
        var nombre: String?
    }

    // MARK: Por un texto

    /// Empieza una parte en cada página donde aparece el texto.
    ///
    /// Si después del texto viene un dato, como en "Factura No. 0042", las páginas seguidas con el mismo dato quedan juntas,
    /// porque una factura de dos páginas repite su número en las dos.
    static func porTexto(_ buscado: String, _ paginas: [String]) -> [Parte] {
        let buscado = buscado.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !buscado.isEmpty else { return [] }
        let apariciones = paginas.map { pagina in
            pagina.components(separatedBy: .newlines).compactMap { renglon -> (alInicio: Bool, resto: String)? in
                guard let r = renglon.range(of: buscado, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
                return (renglon[..<r.lowerBound].allSatisfy(\.isWhitespace), String(renglon[r.upperBound...]))
            }
        }
        // Un título empieza su renglón. Si alguna página lo tiene así, no se cuentan las menciones dentro de un párrafo.
        let soloInicios = apariciones.contains { $0.contains(where: \.alInicio) }
        var partes: [Parte] = [], actual: String?
        for (i, a) in apariciones.enumerated() {
            guard let x = a.first(where: { $0.alInicio || !soloInicios }) else {
                if partes.isEmpty { partes.append(Parte(paginas: [])) }
                partes[partes.count - 1].paginas.append(i)
                continue
            }
            let d = dato(x.resto, conDosPuntos: buscado.hasSuffix(":"))
            if let d, d == actual, !partes.isEmpty {
                partes[partes.count - 1].paginas.append(i)
            } else {
                partes.append(Parte(paginas: [i], nombre: d.map { "\(buscado.trimmingCharacters(in: CharacterSet(charactersIn: ": "))) \($0)" }))
            }
            actual = d
        }
        return partes
    }

    /// Lo que identifica a una aparición: lo que sigue a los dos puntos, o la primera palabra con un número.
    private static func dato(_ resto: String, conDosPuntos: Bool) -> String? {
        let sinPagina = resto.replacingOccurrences(of: #"(?i)\b(p[áa]g(ina|\.)?|page|hoja)\s*\d+(\s*(de|of|/)\s*\d+)?"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if conDosPuntos || sinPagina.hasPrefix(":") {
            let s = sinPagina.trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            return s.isEmpty ? nil : s
        }
        return sinPagina.split(separator: " ").prefix(4).first { $0.contains(where: \.isNumber) }
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
    }

    // MARK: Por los capítulos

    /// Una parte por cada capítulo del índice que trae el PDF, el que se ve al lado de las páginas.
    static func porIndice(_ doc: PDFDocument) -> [Parte] {
        func hijos(_ o: PDFOutline) -> [PDFOutline] { (0..<o.numberOfChildren).compactMap { o.child(at: $0) } }
        var nivel = doc.outlineRoot.map(hijos) ?? []
        // Algunos índices tienen el título del documento arriba y los capítulos adentro.
        while nivel.count == 1, nivel[0].numberOfChildren > 0 { nivel = hijos(nivel[0]) }
        var inicios: [(pagina: Int, titulo: String)] = []
        for o in nivel {
            guard let p = (o.destination ?? (o.action as? PDFActionGoTo)?.destination)?.page else { continue }
            let i = doc.index(for: p)
            if i < doc.pageCount, !inicios.contains(where: { $0.pagina == i }) { inicios.append((i, o.label ?? "")) }
        }
        inicios.sort { $0.pagina < $1.pagina }
        guard let primero = inicios.first else { return [] }
        let cifras = String(inicios.count).count
        var partes = primero.pagina > 0 ? [Parte(paginas: Array(0..<primero.pagina))] : []
        for (k, x) in inicios.enumerated() {
            let fin = k + 1 < inicios.count ? inicios[k + 1].pagina : doc.pageCount
            partes.append(Parte(paginas: Array(x.pagina..<fin), nombre: "\(String(format: "%0\(cifras)d", k + 1)) \(x.titulo)"))
        }
        return partes
    }

    // MARK: Por las páginas en blanco

    /// Una parte entre cada página en blanco y la siguiente. Las páginas en blanco no quedan en ningún archivo.
    static func porBlancas(_ total: Int, _ blancas: Set<Int>) -> [Parte] {
        (0..<total).split(whereSeparator: blancas.contains).map { Parte(paginas: Array($0)) }
    }

    /// Una página es blanca si casi no tiene puntos más oscuros que su fondo. Así sirve también con un escaneado, donde el papel
    /// no es blanco del todo y el vidrio deja manchas pequeñas. El borde no se mira, porque ahí queda la sombra de la hoja.
    static func esBlanca(_ p: PDFPage) -> Bool {
        guard let img = Imagenes.pagina(p, ppp: 36), let puntos = DocPDF.pixeles(img, gris: true) else { return false }
        let w = img.width, h = img.height, bx = w / 20, by = h / 20
        var cuenta = [Int](repeating: 0, count: 256), total = 0
        for y in by..<max(by, h - by) {
            for x in bx..<max(bx, w - bx) {
                cuenta[Int(puntos[y * w + x])] += 1
                total += 1
            }
        }
        var suma = 0, papel = 255
        for v in 0..<256 {
            suma += cuenta[v]
            if suma * 2 >= total {
                papel = v
                break
            }
        }
        return cuenta[..<max(0, papel - 40)].reduce(0, +) * 5000 < total
    }

    /// Un nombre que sirve para un archivo.
    static func paraArchivo(_ s: String) -> String {
        let limpio = s.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines).union(.controlCharacters)).joined(separator: "-")
        return String(limpio.prefix(80)).trimmingCharacters(in: .whitespaces)
    }
}
