import Foundation
import PDFKit

/// Dónde y con qué nombre se guarda cada resultado. Nunca se escribe sobre un archivo que ya exista.
public enum Archivos {
    public static func salida(para origen: URL, sufijo: String, extension ext: String = "pdf", en carpeta: URL?) -> URL {
        let base = origen.deletingPathExtension().lastPathComponent
        let carpeta = carpeta ?? origen.deletingLastPathComponent()
        return libre(carpeta, sufijo.isEmpty ? base : "\(base) (\(sufijo))", ext)
    }

    static func libre(_ carpeta: URL, _ nombre: String, _ ext: String) -> URL {
        func ruta(_ n: String) -> URL { ext.isEmpty ? carpeta.appendingPathComponent(n) : carpeta.appendingPathComponent(n).appendingPathExtension(ext) }
        var url = ruta(nombre), i = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = ruta("\(nombre) \(i)")
            i += 1
        }
        return url
    }

    /// Los archivos con esas extensiones que hay en una carpeta y en sus subcarpetas, sin los ocultos. Van en el orden del
    /// Finder: primero los de la carpeta y después los de cada subcarpeta.
    public static func dentro(de carpeta: URL, _ extensiones: [String]) -> [URL] {
        guard let todos = FileManager.default.enumerator(at: carpeta, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let sirven = todos.compactMap { $0 as? URL }.filter {
            extensiones.contains($0.pathExtension.lowercased()) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        }
        let conCarpeta = sirven.map { (url: $0, carpeta: $0.deletingLastPathComponent().path) }
        return conCarpeta.sorted { a, b in
            let (x, y) = a.carpeta == b.carpeta ? (a.url.lastPathComponent, b.url.lastPathComponent) : (a.carpeta, b.carpeta)
            return x.localizedStandardCompare(y) == .orderedAscending
        }.map(\.url)
    }

    static func guardar(_ datos: Data, en url: URL) throws {
        do {
            // Falla si el archivo ya existe, así que un original no se puede pisar ni por error.
            try datos.write(to: url, options: [.withoutOverwriting])
        } catch {
            throw ErrorPDF("No se pudo guardar \(url.lastPathComponent) en \(url.deletingLastPathComponent().lastPathComponent). \(error.localizedDescription)")
        }
    }

    static func guardar(_ doc: PDFDocument, en url: URL, opciones: [PDFDocumentWriteOption: Any] = [:]) throws {
        guard let datos = doc.dataRepresentation(options: opciones) else { throw ErrorPDF("No se pudo armar el PDF de salida.") }
        try guardar(datos, en: url)
    }

    public static func leer(_ url: URL) throws -> Data {
        #if DEBUG
        // Para probar un archivo que se demora, como uno de iCloud que todavía no está en el equipo.
        if let s = ProcessInfo.processInfo.environment["DEMORA"].flatMap(Double.init) { Thread.sleep(forTimeInterval: s) }
        #endif
        do {
            return try Data(contentsOf: url)
        } catch {
            throw ErrorPDF("No se pudo leer \(url.lastPathComponent). \(error.localizedDescription)")
        }
    }

    /// Abre el PDF para trabajar con sus páginas.
    public static func abrir(_ url: URL) throws -> PDFDocument { try documento(leer(url), de: url) }

    /// Lo mismo, con el archivo ya leído.
    public static func documento(_ datos: Data, de url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(data: datos) else {
            throw ErrorPDF("\(url.lastPathComponent) no se puede abrir. Puede estar dañado: prueba primero con Reparar.")
        }
        guard !doc.isLocked else { throw ErrorPDF("\(url.lastPathComponent) tiene contraseña. Usa primero Quitar contraseña.") }
        return doc
    }

    /// Abre el PDF para trabajar con su estructura interna.
    static func abrirEstructura(_ url: URL) throws -> DocPDF {
        do {
            return try DocPDF(try leer(url))
        } catch let e as ErrorPDF {
            throw ErrorPDF("\(url.lastPathComponent): \(e.mensaje)")
        }
    }

    /// Lee rangos como "1-3, 5, 8-" y devuelve las páginas de cada uno, desde 0.
    public static func rangos(_ texto: String, total: Int) throws -> [[Int]] {
        try texto.split(whereSeparator: { ",; ".contains($0) }).map { parte in
            let lados = parte.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            let ini = lados[0].isEmpty ? 1 : Int(lados[0])
            let fin = lados.count == 1 ? ini : lados[1].isEmpty ? total : Int(lados[1])
            guard lados.count <= 2, let ini, let fin, ini >= 1, fin <= total, ini <= fin else {
                throw ErrorPDF("El rango \"\(parte)\" no existe en un PDF de \(total) páginas. Escríbelo como 1-3, 5, 8-10.")
            }
            return Array(ini - 1...fin - 1)
        }
    }
}
