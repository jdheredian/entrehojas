import AppKit
import Foundation
import PDFKit

public enum Formularios {
    public enum Tipo: String, CaseIterable, Sendable { case texto, casilla }

    public static func campos(_ doc: PDFDocument) -> [PDFAnnotation] {
        (0..<doc.pageCount).flatMap { doc.page(at: $0)?.annotations.filter { $0.type == "Widget" } ?? [] }
    }

    @discardableResult
    public static func agregar(_ tipo: Tipo, a doc: PDFDocument, pagina: Int, zona: CGRect, nombre: String? = nil) -> PDFAnnotation? {
        guard let p = doc.page(at: pagina) else { return nil }
        let usados = Set(campos(doc).compactMap(\.fieldName))
        let base = nombre ?? "Campo"
        var i = nombre == nil ? 1 : 0
        // El primero con ese rótulo lo lleva tal cual, y los que se repiten llevan un número.
        func conNumero() -> String { i == 0 ? base : "\(base) \(i)" }
        while usados.contains(conNumero()) { i += i == 0 ? 2 : 1 }
        let a = PDFAnnotation(bounds: zona, forType: .widget, withProperties: nil)
        switch tipo {
        case .texto:
            a.widgetFieldType = .text
            a.font = NSFont(name: "Helvetica", size: min(12, max(6, zona.height * 0.65)))
            a.fontColor = .black
            a.isMultiline = zona.height > 40
        case .casilla:
            a.widgetFieldType = .button
            a.widgetControlType = .checkBoxControl
            a.buttonWidgetStateString = "Sí"
            a.buttonWidgetState = .offState
        }
        // El nombre va después del tipo, porque PDFKit lo cambia por "text0" al fijar el tipo.
        a.fieldName = conNumero()
        a.backgroundColor = NSColor(white: 0.95, alpha: 1)
        let borde = PDFBorder()
        borde.lineWidth = 0.5
        a.border = borde
        a.color = .gray
        p.addAnnotation(a)
        return a
    }

    /// Guarda lo escrito. Al aplanar, los campos pasan a ser parte de la página y ya no se pueden cambiar.
    public static func guardar(_ doc: PDFDocument, origen: URL, aplanar: Bool, en carpeta: URL?) throws -> Resultado {
        let salida = Archivos.salida(para: origen, sufijo: Funcion.formularios.sufijo, en: carpeta)
        try Archivos.guardar(try armar(doc, aplanar: aplanar), en: salida)
        return Resultado(archivos: [salida])
    }

    static func armar(_ doc: PDFDocument, aplanar: Bool) throws -> Data {
        guard let datos = doc.dataRepresentation(options: aplanar ? [PDFDocumentWriteOption.burnInAnnotationsOption: true] : [:]) else {
            throw ErrorPDF("No se pudo armar el PDF de salida.")
        }
        return aplanar ? datos : try registrar(datos)
    }

    /// PDFKit deja los campos nuevos por fuera de la lista del documento, o ni siquiera escribe la lista, y otros
    /// lectores no los reconocen. También escribe un valor inventado en los botones de opción sin marcar.
    private static func registrar(_ datos: Data) throws -> Data {
        let doc = try DocPDF(datos)
        let form = doc.obtener(doc.raiz).diccionario?["AcroForm"]
        var acro = doc.resolver(form).diccionario ?? ["NeedAppearances": .booleano(true)]
        var lista = doc.resolver(acro["Fields"]).lista ?? [], vistos = Set<Int>()
        func recorrer(_ n: Int) {
            guard vistos.insert(n).inserted, let d = doc.obtener(n).diccionario else { return }
            if let v = d["V"]?.comoNombre, v.contains("Fld@default") { doc.editarDic(n) { $0["V"] = nil } }
            doc.resolver(d["Kids"]).lista?.compactMap(\.referencia).forEach(recorrer)
        }
        lista.compactMap(\.referencia).forEach(recorrer)
        for pagina in doc.paginas() {
            for n in doc.resolver(doc.obtener(pagina).diccionario?["Annots"]).lista?.compactMap(\.referencia) ?? [] where !vistos.contains(n) {
                guard let d = doc.obtener(n).diccionario, d["Subtype"]?.comoNombre == "Widget", d["Parent"] == nil else { continue }
                lista.append(.ref(n))
                vistos.insert(n)
            }
        }
        guard !lista.isEmpty else { return datos }
        acro["Fields"] = .arreglo(lista)
        if let n = form?.referencia { doc.cambiar(n, .dic(acro)) } else { doc.editarDic(doc.raiz) { $0["AcroForm"] = .dic(acro) } }
        return doc.escribir()
    }
}
