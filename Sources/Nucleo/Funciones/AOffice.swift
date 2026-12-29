import Foundation

/// PDF a Word, Excel y PowerPoint con el conversor de GenOffice.
enum AOffice {
    static func convertir(_ url: URL, _ f: Funcion, en carpeta: URL?, _ progreso: Progreso) async throws -> Resultado {
        guard Motor.incluido else { throw ErrorPDF("La app no trae el conversor. Se empaca con motor/empacar.mjs.") }
        let formato: Motor.Formato = f == .pdfAWord ? .docx : f == .pdfAExcel ? .xlsx : .pptx
        _ = try Archivos.abrir(url)
        // Los PDF hechos en macOS no siempre dicen qué letra es cada tilde.
        let doc = try Archivos.abrirEstructura(url)
        doc.completarToUnicode()
        let r = try await Motor.compartido.convertir(doc.escribir(), a: formato, progreso)
        let salida = Archivos.salida(para: url, sufijo: "", extension: formato.rawValue, en: carpeta)
        try Archivos.guardar(r.archivo, en: salida)
        return Resultado(archivos: [salida], avisos: avisos(r.paginas, formato))
    }

    /// Dice qué páginas no quedaron como texto normal, porque hay que revisarlas.
    static func avisos(_ paginas: [Motor.Pagina], _ formato: Motor.Formato) -> [String] {
        let imagen = formato == .xlsx ? "no se pudieron pasar a celdas" : "quedaron como imagen"
        return [
            ("ocr", "Páginas escaneadas con texto que hay que revisar contra el original"),
            ("scanned", "Páginas que \(imagen) porque no se reconoció su texto"),
            ("degraded", "Páginas que \(imagen) porque su diseño no se podía reconstruir bien"),
        ].compactMap { estado, texto in
            let n = paginas.filter { $0.status == estado }.map { String($0.page) }
            return n.isEmpty ? nil : "\(texto): \(n.joined(separator: ", "))."
        }
    }
}
