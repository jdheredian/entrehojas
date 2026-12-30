import Foundation

/// Lee los renglones de un CSV o de la primera hoja de un Excel, con cada celda como se ve en la hoja.
/// Lo usan las contraseñas por archivo y los formularios que se llenan con una lista.
public enum Tabla {
    public static let entradas = ["xlsx", "csv", "tsv", "txt"]

    /// Los renglones con algo escrito, todos con las mismas columnas.
    public static func leer(_ url: URL) async throws -> [[String]] {
        let filas = url.pathExtension.lowercased() == "xlsx" ? try await excel(url) : csv(try Archivos.leer(url))
        let llenas = filas.map { f in f.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }.filter { f in f.contains { !$0.isEmpty } }
        guard let ancho = llenas.map(\.count).max() else { throw ErrorPDF("\(url.lastPathComponent) está vacío.") }
        return llenas.map { $0 + Array(repeating: "", count: ancho - $0.count) }
    }

    // MARK: CSV

    /// Con qué signo separa las columnas, cuántas tiene y en qué codificación está.
    static func formaCsv(_ datos: Data) -> (signo: UInt8, columnas: Int, codificacion: String.Encoding) {
        let signos = Array("\t;|,".utf8)
        var filas: [[Int]] = [], fila = [0, 0, 0, 0], comillas = false, vacia = true
        for b in datos {
            if b == 0x22 { comillas.toggle() }
            if b == 0x0A, !comillas {
                if !vacia { filas.append(fila) }
                (fila, vacia) = ([0, 0, 0, 0], true)
            } else if b > 0x20 || b == 0x09 {
                vacia = false
                if !comillas, let i = signos.firstIndex(of: b) { fila[i] += 1 }
            }
        }
        if !vacia { filas.append(fila) }
        // El separador sale en todos los renglones. Si ninguno cumple, por ejemplo por una nota al final, es el más usado.
        let primeras = filas.prefix(50)
        func veces(_ i: Int) -> Int { primeras.reduce(0) { $0 + $1[i] } }
        let signo = signos.indices.first { i in !primeras.isEmpty && primeras.allSatisfy { $0[i] > 0 } } ?? signos.indices.max { veces($0) < veces($1) }!
        let utf16 = datos.starts(with: [0xFF, 0xFE]) || datos.starts(with: [0xFE, 0xFF])
        return (signos[signo], (filas.map { $0[signo] }.max() ?? 0) + 1, utf16 ? .utf16 : String(data: datos, encoding: .utf8) != nil ? .utf8 : .windowsCP1252)
    }

    static func csv(_ datos: Data) -> [[String]] {
        let forma = formaCsv(datos), signo = Character(UnicodeScalar(forma.signo))
        let texto = (String(data: datos, encoding: forma.codificacion) ?? String(decoding: datos, as: UTF8.self)).replacingOccurrences(of: "\u{FEFF}", with: "")
        var filas: [[String]] = [], fila: [String] = [], celda = "", comillas = false
        let letras = Array(texto)
        var i = 0
        while i < letras.count {
            let c = letras[i]
            if comillas {
                if c != "\"" { celda.append(c) } else if i + 1 < letras.count, letras[i + 1] == "\"" { celda.append(c); i += 1 } else { comillas = false }
            } else if c == "\"", celda.isEmpty {
                comillas = true
            } else if c == signo {
                fila.append(celda)
                celda = ""
            } else if c.isNewline {
                filas.append(fila + [celda])
                (fila, celda) = ([], "")
            } else {
                celda.append(c)
            }
            i += 1
        }
        return filas + [fila + [celda]]
    }

    // MARK: Excel

    private static func excel(_ url: URL) async throws -> [[String]] {
        let nombre = url.lastPathComponent, datos = try Archivos.leer(url)
        return try await Externo.conCarpeta { c in
            // Un .xlsx es un zip con las hojas en XML. Se copia con otro nombre porque unzip toma los corchetes como comodines.
            let copia = c.appendingPathComponent("libro.xlsx"), dentro = c.appendingPathComponent("libro")
            try datos.write(to: copia)
            _ = try? await Externo.correr(URL(fileURLWithPath: "/usr/bin/unzip"), ["-q", "-o", copia.path, "xl/*", "-d", dentro.path])
            func xml(_ ruta: String) -> XMLElement? {
                (try? Data(contentsOf: dentro.appendingPathComponent("xl/\(ruta)"))).flatMap { try? XMLDocument(data: $0, options: .nodeLoadExternalEntitiesNever) }?.rootElement()
            }
            guard let libro = xml("workbook.xml"), let primera = libro.hijo("sheets")?.hijos("sheet").first,
                  let id = primera.attributes?.first(where: { $0.localName == "id" })?.stringValue,
                  let meta = xml("_rels/workbook.xml.rels")?.hijos("Relationship").first(where: { $0.valor("Id") == id })?.valor("Target"),
                  let hoja = xml(meta.replacingOccurrences(of: #"^/?(xl/)?"#, with: "", options: .regularExpression))?.hijo("sheetData") else {
                throw ErrorPDF("No se pudo leer \(nombre). Si tiene contraseña, quítasela o guárdalo como CSV.")
            }
            let textos = xml("sharedStrings.xml")?.hijos("si").map(\.textoDeCelda) ?? []
            let formas = formatos(xml("styles.xml")), desde1904 = ["1", "true"].contains(libro.hijo("workbookPr")?.valor("date1904") ?? "")
            return hoja.hijos("row").map { r in
                var fila: [String] = []
                for (k, celda) in r.hijos("c").enumerated() {
                    // Las celdas vacías no se escriben, así que la columna sale de su nombre, como B3.
                    let letras = (celda.valor("r") ?? "").prefix { $0.isLetter }.unicodeScalars
                    let col = letras.isEmpty ? k : letras.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1, v = celda.hijo("v")?.stringValue ?? ""
                    guard (0..<16384).contains(col) else { continue }
                    while fila.count <= col { fila.append("") }
                    fila[col] = switch celda.valor("t") {
                    case "s": Int(v).flatMap { textos.indices.contains($0) ? textos[$0] : nil } ?? ""
                    case "inlineStr": celda.hijo("is")?.textoDeCelda ?? ""
                    case "str": v
                    case "b": v == "1" ? tr("Sí") : tr("No")
                    case "e": ""
                    default: Double(v).map { numero($0, celda.valor("s").flatMap(Int.init).flatMap { formas.indices.contains($0) ? formas[$0] : nil } ?? "", desde1904) } ?? v
                    }
                }
                return fila
            }
        }
    }

    /// El formato de número de cada estilo de celda.
    private static func formatos(_ estilos: XMLElement?) -> [String] {
        // Los que Excel no escribe en el archivo, porque siempre son los mismos.
        var codigos = [1: "0", 2: "0.00", 3: "#,##0", 4: "#,##0.00", 9: "0%", 10: "0.00%", 18: "h:mm", 19: "h:mm", 20: "h:mm", 21: "h:mm", 22: "d/m/yy h:mm", 45: "h:mm", 46: "h:mm", 47: "h:mm"]
        for i in 14...17 { codigos[i] = "d/m/yy" }
        for i in [5, 6, 41, 42, 37, 38] { codigos[i] = [5, 6, 42].contains(i) ? "$#,##0" : "#,##0" }
        for i in [7, 8, 39, 40, 43, 44] { codigos[i] = [7, 8, 44].contains(i) ? "$#,##0.00" : "#,##0.00" }
        for f in estilos?.hijo("numFmts")?.hijos("numFmt") ?? [] { if let i = f.valor("numFmtId").flatMap(Int.init) { codigos[i] = f.valor("formatCode") } }
        return estilos?.hijo("cellXfs")?.hijos("xf").map { codigos[$0.valor("numFmtId").flatMap(Int.init) ?? 0] ?? "" } ?? []
    }

    /// Una cifra o una fecha como se ve en la hoja.
    static func numero(_ x: Double, _ formato: String, _ desde1904: Bool = false) -> String {
        // Solo cuenta la parte de los positivos, sin los colores ni los textos fijos.
        let f = formato.split(separator: ";").first.map(String.init) ?? ""
        let signos = f.replacingOccurrences(of: #""[^"]*"|\[[^\]]*\]|\\."#, with: "", options: .regularExpression).lowercased(), esp = Idioma.deLaApp == .es
        if signos != "general", signos.contains(where: { "dmyhs".contains($0) }) {
            let d = DateFormatter()
            d.locale = Locale(identifier: "en_US_POSIX")
            d.timeZone = TimeZone(identifier: "UTC")
            let hora = signos.contains("h"), fecha = signos.contains("d") || signos.contains("y")
            d.dateFormat = [fecha || !hora ? (esp ? "dd/MM/yyyy" : "MM/dd/yyyy") : nil, hora ? "HH:mm" : nil].compactMap { $0 }.joined(separator: " ")
            return d.string(from: Date(timeIntervalSince1970: ((x + (desde1904 ? 1462 : 0) - 25569) * 86400).rounded()))
        }
        // Un código como 00123 se guarda como 123 con un formato de solo ceros.
        if f.count > 1, f.allSatisfy({ $0 == "0" }), x >= 0, x == x.rounded(), x < 1e15 {
            let s = String(Int64(x))
            return String(repeating: "0", count: max(0, f.count - s.count)) + s
        }
        let n = NumberFormatter(), porciento = signos.contains("%")
        n.numberStyle = .decimal
        n.locale = Locale(identifier: esp ? "es_CO" : "en_US")
        n.usesGroupingSeparator = signos.contains("#,#") || signos.contains("0,0")
        if signos.isEmpty || signos == "general" {
            (n.minimumFractionDigits, n.maximumFractionDigits) = (0, 10)
        } else {
            let decimales = signos.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.prefix { "0#?".contains($0) }.count ?? 0
            (n.minimumFractionDigits, n.maximumFractionDigits) = (decimales, decimales)
        }
        return (f.contains("$") ? "$" : "") + (n.string(from: NSNumber(value: porciento ? x * 100 : x)) ?? String(x)) + (porciento ? "%" : "")
    }
}

private extension XMLElement {
    /// Los elementos se buscan sin su prefijo, porque algunos programas escriben x:row en vez de row.
    func hijos(_ n: String) -> [XMLElement] { (children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == n } }
    func hijo(_ n: String) -> XMLElement? { hijos(n).first }
    func valor(_ n: String) -> String? { attribute(forName: n)?.stringValue }
    /// El texto de una celda puede venir en varios pedazos, uno por cada cambio de letra.
    var textoDeCelda: String { (hijos("t") + hijos("r").flatMap { $0.hijos("t") }).map { $0.stringValue ?? "" }.joined() }
}
