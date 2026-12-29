import Foundation

/// PDF a Word, Excel y PowerPoint con el conversor de GenOffice.
enum AOffice {
    static func convertir(_ url: URL, _ f: Funcion, _ idioma: Idioma, en carpeta: URL?, _ progreso: Progreso) async throws -> Resultado {
        guard Motor.incluido else { throw ErrorPDF("La app no trae el conversor. Se empaca con motor/empacar.mjs.") }
        let formato: Motor.Formato = f == .pdfAWord ? .docx : f == .pdfAExcel ? .xlsx : .pptx
        _ = try Archivos.abrir(url)
        // Los PDF hechos en macOS no siempre dicen qué letra es cada tilde.
        let doc = try Archivos.abrirEstructura(url)
        doc.completarToUnicode()
        let r = try await Motor.compartido.convertir(doc.escribir(), a: formato, idioma, progreso)
        let salida = Archivos.salida(para: url, sufijo: "", extension: formato.rawValue, en: carpeta)
        try Archivos.guardar(r.archivo, en: salida)
        return Resultado(archivos: [salida], avisos: avisos(r.paginas, formato))
    }

    /// Dice qué páginas no quedaron como texto normal, porque hay que revisarlas.
    static func avisos(_ paginas: [Motor.Pagina], _ formato: Motor.Formato) -> [String] {
        func cuales(_ estado: String) -> String? {
            let n = paginas.filter { $0.status == estado }.map { String($0.page) }
            return n.isEmpty ? nil : n.joined(separator: ", ")
        }
        return [
            cuales("ocr").map { tr("Páginas escaneadas con texto que hay que revisar contra el original: \($0).") },
            cuales("scanned").map { formato == .xlsx ? tr("Páginas que no se pudieron pasar a celdas porque no se reconoció su texto: \($0).") : tr("Páginas que quedaron como imagen porque no se reconoció su texto: \($0).") },
            cuales("degraded").map { formato == .xlsx ? tr("Páginas que no se pudieron pasar a celdas porque su diseño no se podía reconstruir bien: \($0).") : tr("Páginas que quedaron como imagen porque su diseño no se podía reconstruir bien: \($0).") },
        ].compactMap { $0 }
    }
}
