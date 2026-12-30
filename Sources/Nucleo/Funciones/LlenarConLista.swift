import Foundation
import PDFKit

/// Llena un formulario una vez por cada renglón de un Excel o CSV.
public enum LlenarConLista {
    /// Un campo del formulario. Las casillas o cajas que comparten nombre son un solo campo.
    public struct Campo: Identifiable, Sendable, Equatable {
        public let nombre: String
        /// Lo que se le muestra a la persona, que en muchos formularios es más claro que el nombre.
        public let rotulo: String
        public let pagina: Int
        public var id: String { nombre }
    }

    public static func campos(_ doc: PDFDocument) -> [Campo] {
        var vistos: Set<String> = []
        return Formularios.campos(doc).compactMap { a in
            guard let n = a.fieldName, !n.isEmpty, a.widgetFieldType != .signature, a.widgetControlType != .pushButtonControl, vistos.insert(n).inserted else { return nil }
            let ayuda = (a.value(forAnnotationKey: PDFAnnotationKey(rawValue: "/TU")) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Campo(nombre: n, rotulo: ayuda.isEmpty ? n : ayuda, pagina: a.page.map { doc.index(for: $0) } ?? 0)
        }
    }

    /// Qué columna le toca a cada campo, por su nombre. Las que no se parecen quedan por escoger.
    public static func emparejar(_ campos: [Campo], _ columnas: [String]) -> [String: Int] {
        func llano(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber } }
        let c = columnas.map(llano)
        return campos.reduce(into: [:]) { r, x in
            for n in [llano(x.nombre), llano(x.rotulo)] where !n.isEmpty && r[x.nombre] == nil { r[x.nombre] = c.firstIndex(of: n) }
        }
    }

    /// Crea un PDF por renglón en una carpeta nueva. El primer renglón de la tabla trae los nombres de las columnas.
    /// Una celda vacía deja el campo como está en el formulario.
    public static func crear(_ plantilla: Data, _ tabla: [[String]], _ mapa: [String: Int], nombre: Int?, aplanar: Bool, origen: URL, en carpeta: URL?, _ progreso: Progreso = Progreso()) throws -> Resultado {
        let filas = Array(tabla.dropFirst())
        guard !filas.isEmpty else { throw ErrorPDF("La lista solo tiene un renglón. El primero lleva los nombres de las columnas y los demás, los datos.") }
        guard !mapa.isEmpty else { throw ErrorPDF("Escoge qué columna va en cada campo.") }
        let base = origen.deletingPathExtension().lastPathComponent
        let dentro = Archivos.libre(carpeta ?? origen.deletingLastPathComponent(), tr("\(base) (llenos)"), "")
        try FileManager.default.createDirectory(at: dentro, withIntermediateDirectories: true)
        var r = Resultado(archivos: []), noCaben: [String] = []
        do {
            for (i, fila) in filas.enumerated() {
                try progreso.paso(i, de: filas.count)
                try autoreleasepool {
                    guard let doc = PDFDocument(data: plantilla) else { throw ErrorPDF("No se pudo armar el PDF de salida.") }
                    // De un campo con varias cajas, como un grupo de opciones, basta con que una acepte el dato.
                    var acepta: [String: Bool] = [:]
                    for a in Formularios.campos(doc) {
                        guard let n = a.fieldName, let c = mapa[n], fila.indices.contains(c), !fila[c].isEmpty else { continue }
                        let bien = poner(fila[c], en: a)
                        acepta[n] = acepta[n] == true || bien
                    }
                    if acepta.values.contains(false) { noCaben.append("\(i + 2)") }
                    let propio = nombre.flatMap { fila.indices.contains($0) ? PorContenido.paraArchivo(fila[$0]) : nil } ?? ""
                    let salida = Archivos.libre(dentro, propio.isEmpty ? tr("\(base) \(i + 1)") : "\(base) \(propio)", "pdf")
                    try Archivos.guardar(try Formularios.armar(doc, aplanar: aplanar), en: salida)
                    r.archivos.append(salida)
                }
            }
        } catch {
            // Sin ningún resultado, la carpeta nueva sobra.
            if r.archivos.isEmpty { try? FileManager.default.removeItem(at: dentro) }
            throw error
        }
        if !noCaben.isEmpty {
            r.avisos.append(tr("Hay datos que el formulario no acepta tal como están, porque no caben o no son una de sus opciones. Revisa los renglones \(noCaben.joined(separator: ", ")) de la lista."))
        }
        return r
    }

    /// Escribe un dato en un campo y dice si el campo lo acepta como está.
    private static func poner(_ dato: String, en a: PDFAnnotation) -> Bool {
        switch a.widgetFieldType {
        case .button:
            let d = dato.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil), estado = a.buttonWidgetStateString.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            if a.widgetControlType == .radioButtonControl {
                // De un grupo de opciones se marca la que se llama como el dato.
                a.buttonWidgetState = d == estado ? .onState : .offState
                return d == estado
            }
            let si = ["si", "x", "1", "yes", "true", "verdadero", estado].contains(d)
            a.buttonWidgetState = si ? .onState : .offState
            return si || ["no", "0", "false", "falso"].contains(d)
        case .choice:
            a.widgetStringValue = dato
            return a.choices.map { $0.isEmpty || $0.contains(dato) } ?? true
        default:
            a.widgetStringValue = dato
            return a.maximumLength <= 0 || dato.count <= a.maximumLength
        }
    }
}
