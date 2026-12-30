import Foundation
import PDFKit
import Testing
@testable import Nucleo

/// Unir, dividir, quitar y ordenar páginas no puede dañar lo que las conecta.
@Suite struct ReunirTests {
    /// Cuatro páginas con índice, enlaces, formulario, capas, números de página, adjunto y etiquetas.
    private func completo(_ t: Taller, _ nombre: String) throws -> URL {
        let e = try DocPDF(Data(contentsOf: try t.numerado(nombre, 4))), p = e.paginas()
        func dic(_ d: [String: Obj]) -> Obj { .ref(e.agregar(.dic(d))) }
        func a(_ i: Int) -> Obj { .arreglo([.ref(p[i]), .nombre("XYZ"), .entero(0), .entero(700), .nulo]) }
        let zona = Obj.rect(CGRect(x: 72, y: 600, width: 100, height: 20))
        func enlace(_ d: [String: Obj]) -> Obj { dic(["Type": .nombre("Annot"), "Subtype": .nombre("Link"), "Rect": zona].merging(d) { x, _ in x }) }

        // El campo "Nombre" se repite en la primera y en la última página. "Secreto" solo está en la tercera.
        let nombreCampo = e.agregar(.nulo)
        func casilla(_ d: [String: Obj]) -> Obj { dic(["Type": .nombre("Annot"), "Subtype": .nombre("Widget"), "Rect": zona].merging(d) { x, _ in x }) }
        let uno = casilla(["Parent": .ref(nombreCampo)]), dos = casilla(["Parent": .ref(nombreCampo)])
        let secreto = casilla(["FT": .nombre("Tx"), "T": .texto("Secreto"), "V": .texto("valor secreto")])
        e.cambiar(nombreCampo, .dic(["FT": .nombre("Tx"), "T": .texto("Nombre"), "V": .texto("de \(nombre)"), "Kids": .arreglo([uno, dos])]))

        let notas: [[Obj]] = [
            [enlace(["Dest": a(2)]), enlace(["A": .dic(["S": .nombre("GoTo"), "D": .texto("final")])]), enlace(["A": .dic(["S": .nombre("URI"), "URI": .texto("https://example.com")])]), uno],
            [enlace(["Dest": .nombre("viejo")])], [secreto], [dos],
        ]
        for (i, n) in notas.enumerated() { e.editarDic(p[i]) { $0["Annots"] = .arreglo(n) } }

        let indice = e.agregar(.nulo), c1 = e.agregar(.nulo), c2 = e.agregar(.nulo), s1 = e.agregar(.nulo), s2 = e.agregar(.nulo)
        e.cambiar(indice, .dic(["First": .ref(c1), "Last": .ref(c2), "Count": .entero(2)]))
        e.cambiar(c1, .dic(["Title": .texto("Uno"), "Parent": .ref(indice), "Next": .ref(c2), "Dest": a(0), "First": .ref(s1), "Last": .ref(s2), "Count": .entero(-2)]))
        e.cambiar(s1, .dic(["Title": .texto("Uno a"), "Parent": .ref(c1), "Next": .ref(s2), "Dest": .texto("medio")]))
        e.cambiar(s2, .dic(["Title": .texto("Uno b"), "Parent": .ref(c1), "Prev": .ref(s1), "Dest": a(2)]))
        e.cambiar(c2, .dic(["Title": .texto("Dos"), "Parent": .ref(indice), "Prev": .ref(c1), "A": .dic(["S": .nombre("GoTo"), "D": a(3)])]))

        let capa = dic(["Type": .nombre("OCG"), "Name": .texto("Capa de \(nombre)")])
        let adjunto = e.agregar(.flujo(Flujo(dic: ["Type": .nombre("EmbeddedFile")], datos: Data("adjunto de \(nombre)".utf8))))
        let ficha = dic(["Type": .nombre("Filespec"), "F": .texto("nota.txt"), "EF": .dic(["F": .ref(adjunto)])])
        let etiqueta = dic(["S": .nombre("P"), "Pg": .ref(p[2]), "ActualText": .texto("etiqueta secreta")])
        e.editarDic(e.raiz) {
            $0["Outlines"] = .ref(indice)
            $0["Dests"] = .dic(["viejo": a(3)])
            $0["Names"] = .dic([
                "Dests": .dic(["Kids": .arreglo([dic(["Names": .arreglo([.texto("final"), .dic(["D": a(3)]), .texto("medio"), a(1)])])])]),
                "EmbeddedFiles": .dic(["Names": .arreglo([.texto("nota.txt"), ficha])]),
            ])
            $0["AcroForm"] = .dic(["Fields": .arreglo([.ref(nombreCampo), secreto]), "DA": .texto("/Helv 0 Tf 0 g"), "CO": .arreglo([secreto])])
            $0["OCProperties"] = .dic(["OCGs": .arreglo([capa]), "D": .dic(["BaseState": .nombre("OFF"), "Order": .arreglo([capa])])])
            $0["PageLabels"] = .dic(["Nums": .arreglo([.entero(0), .dic(["S": .nombre("r")]), .entero(2), .dic(["S": .nombre("D"), "P": .texto("A-")])])])
            $0["StructTreeRoot"] = dic(["Type": .nombre("StructTreeRoot"), "K": .arreglo([etiqueta])])
            $0["Lang"] = .texto("es-CO")
        }
        e.editarTrailer { $0["Info"] = dic(["Title": .texto("Título de \(nombre)")]) }
        return try t.escribir("\(nombre).pdf", e.escribir())
    }

    /// Cada título con su nivel y la página a la que lleva.
    private func indice(_ d: PDFDocument) -> [String] {
        func bajar(_ o: PDFOutline, _ nivel: Int) -> [String] {
            (0..<o.numberOfChildren).flatMap { i -> [String] in
                let h = o.child(at: i)!, p = (h.destination ?? (h.action as? PDFActionGoTo)?.destination)?.page
                return ["\(nivel) \(h.label ?? "") \(p.map { d.index(for: $0) + 1 } ?? 0)"] + bajar(h, nivel + 1)
            }
        }
        return d.outlineRoot.map { bajar($0, 0) } ?? []
    }

    /// A qué página llevan los enlaces de una página. Es 0 si no llevan a ninguna.
    private func enlaces(_ d: PDFDocument, _ i: Int) -> [Int] {
        d.page(at: i)!.annotations.filter { $0.type == "Link" && $0.url == nil }.map { l in
            ((l.action as? PDFActionGoTo)?.destination ?? l.destination)?.page.map { d.index(for: $0) + 1 } ?? 0
        }
    }

    /// Todo lo que hay dentro de un archivo, sin comprimir, para buscar lo que no debería estar.
    private func crudo(_ u: URL) throws -> String {
        let e = try DocPDF(Data(contentsOf: u))
        return e.numeros.map { n in
            let o = e.obtener(n)
            return "\(o) \(o.comoFlujo.map { String(decoding: e.descomprimir($0).datos, as: UTF8.self) } ?? "")"
        }.joined(separator: "\n") + "\n" + e.numeros.flatMap { cadenas(e.obtener($0)) }.joined(separator: "\n")
    }

    private func cadenas(_ o: Obj) -> [String] {
        switch o {
        case .cadena: [o.texto ?? ""]
        case .arreglo(let a): a.flatMap(cadenas)
        case .dic(let d): d.values.flatMap(cadenas)
        case .flujo(let f): f.dic.values.flatMap(cadenas)
        default: []
        }
    }

    private func adjuntos(_ u: URL) throws -> [String] {
        let e = try DocPDF(Data(contentsOf: u)), nombres = e.resolver(e.obtener(e.raiz).diccionario?["Names"]).diccionario
        return e.parejas(nombres?["EmbeddedFiles"], "Names").map { k, v in
            let f = e.resolver(e.resolver(e.resolver(v).diccionario?["EF"]).diccionario?["F"]).comoFlujo!
            return "\(k.texto!): \(String(decoding: e.descomprimir(f).datos, as: UTF8.self))"
        }
    }

    @Test func ordenarYGirarConservaTodo() throws {
        let t = try Taller(), a = try completo(t, "a")
        let r = try Paginas.organizar(a, [3, 0, 1, 2].map { PaginaPuesta(indice: $0, giro: $0 == 0 ? -90 : 0) }, en: nil).archivos[0], d = PDFDocument(url: r)!
        #expect(textos(r) == [4, 1, 2, 3].map { "Hoja \($0) de a" })
        #expect((0..<4).map { d.page(at: $0)!.rotation } == [0, 270, 0, 0])
        #expect(indice(d) == ["0 Uno 2", "1 Uno a 3", "1 Uno b 4", "0 Dos 1"])
        #expect(d.outlineRoot!.child(at: 0)!.isOpen == false)
        #expect(enlaces(d, 1) == [4, 1] && enlaces(d, 2) == [1])
        #expect((0..<4).map { d.page(at: $0)!.label } == ["A-2", "i", "ii", "A-1"])
        #expect(d.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Título de a")
        #expect(Set(Formularios.campos(d).compactMap(\.fieldName)) == ["Nombre", "Secreto"])
        #expect(try adjuntos(r) == ["nota.txt: adjunto de a"])
        let e = try DocPDF(Data(contentsOf: r)), raiz = e.obtener(e.raiz).diccionario!
        #expect(raiz["StructTreeRoot"] != nil && e.resolver(raiz["Lang"]).texto == "es-CO")
        #expect(e.parejas(e.resolver(raiz["Names"]).diccionario?["Dests"], "Names").map { $0.0.texto } == ["final", "medio", "viejo"])
    }

    @Test func quitarUnaPaginaNoDejaNadaDeElla() throws {
        let t = try Taller(), a = try completo(t, "a")
        #expect(try crudo(a).contains("secret"))
        let r = try Paginas.organizar(a, [0, 1, 3].map { PaginaPuesta(indice: $0) }, en: nil).archivos[0], d = PDFDocument(url: r)!
        #expect(indice(d) == ["0 Uno 1", "1 Uno a 2", "0 Dos 3"])
        #expect(enlaces(d, 0) == [0, 3])
        #expect(d.page(at: 0)!.annotations.contains { $0.url?.absoluteString == "https://example.com" })
        #expect(Formularios.campos(d).compactMap(\.fieldName) == ["Nombre", "Nombre"])
        #expect((0..<3).map { d.page(at: $0)!.label } == ["i", "ii", "A-2"])
        #expect(try adjuntos(r).count == 1)
        let todo = try crudo(r).lowercased()
        #expect(!todo.contains("secret") && !todo.contains("hoja 3"))

        // Al extraer, un título sin su página se queda si adentro tiene otro que sí viene.
        let x = try Paginas.extraer(a, [PaginaPuesta(indice: 1)], en: nil).archivos[0]
        #expect(indice(PDFDocument(url: x)!) == ["0 Uno 1", "1 Uno a 1"])
        #expect(enlaces(PDFDocument(url: x)!, 0) == [0])
        #expect(try adjuntos(x).isEmpty)
        #expect(x.lastPathComponent == "a (extraído).pdf")
    }

    @Test func dividirDejaACadaParteLoSuyo() throws {
        let t = try Taller(), a = try completo(t, "a")
        var o = Opciones()
        o.cadaTantas = 2
        let r = try Paginas.dividir(a, o, en: nil, Progreso()).archivos, d = r.map { PDFDocument(url: $0)! }
        #expect(d.map(indice) == [["0 Uno 1", "1 Uno a 2"], ["0 Uno 1", "1 Uno b 1", "0 Dos 2"]])
        #expect(enlaces(d[0], 0) == [0, 0])
        #expect(Formularios.campos(d[0]).count == 1 && Formularios.campos(d[1]).count == 2)
        #expect(d[1].page(at: 0)!.label == "A-1")
        #expect(try !crudo(r[0]).contains("secret") && adjuntos(r[0]).isEmpty)
    }

    @Test func unirNoMezclaLosDocumentos() throws {
        let t = try Taller(), a = try completo(t, "a"), b = try completo(t, "b"), c = try t.numerado("c", 1)
        let r = try Paginas.unir([a, c, b], en: nil, Progreso()).archivos[0], d = PDFDocument(url: r)!
        #expect(d.pageCount == 9)
        #expect(indice(d) == ["0 Uno 1", "1 Uno a 2", "1 Uno b 3", "0 Dos 4", "0 Uno 6", "1 Uno a 7", "1 Uno b 8", "0 Dos 9"])
        // Los dos usan el nombre "final" para una página, y cada enlace va a la de su documento.
        #expect(enlaces(d, 0) == [3, 4] && enlaces(d, 1) == [4] && enlaces(d, 5) == [8, 9] && enlaces(d, 6) == [9])
        #expect(try adjuntos(r) == ["nota.txt: adjunto de a", "nota.txt (2): adjunto de b"])
        let e = try DocPDF(Data(contentsOf: r)), raiz = e.obtener(e.raiz).diccionario!
        let campos = e.resolver(e.resolver(raiz["AcroForm"]).diccionario?["Fields"]).lista!.map { e.resolver($0).diccionario! }
        #expect(campos.map { "\($0["T"]!.texto!) \($0["V"]!.texto!)" } == ["Nombre de a", "Secreto valor secreto", "Nombre (2) de b", "Secreto (2) valor secreto"])
        // Las capas que estaban apagadas siguen apagadas.
        let capas = e.resolver(raiz["OCProperties"]).diccionario!, apagadas = e.resolver(e.resolver(capas["D"]).diccionario?["OFF"]).lista!
        #expect(apagadas.compactMap { e.resolver($0).diccionario?["Name"]?.texto } == ["Capa de a", "Capa de b"])
        #expect(e.resolver(capas["OCGs"]).lista!.count == 2)
    }

    @Test func girarUnPDFConRestricciones() throws {
        let t = try Taller(), a = try t.numerado("a", 2)
        let r = try t.escribir("r.pdf", try DocPDF(Data(contentsOf: a)).escribir(con: Proteccion(clave: "", claveDueno: "x", permitirImprimir: false, permitirCopiar: false)))
        let d = PDFDocument(url: try Paginas.organizar(r, [PaginaPuesta(indice: 1, giro: 90), PaginaPuesta(indice: 0)], en: nil).archivos[0])!
        #expect(d.page(at: 0)!.rotation == 90 && d.page(at: 0)!.string!.contains("Hoja 2"))
        #expect(try textos(Paginas.unir([r, a], en: nil, Progreso()).archivos[0]).count == 4)
    }
}
