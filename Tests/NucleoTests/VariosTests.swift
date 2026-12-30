import Foundation
import PDFKit
import Testing
@testable import Nucleo

/// El mismo cambio en muchos archivos a la vez.
@Suite struct VariosTests {
    @Test func laMismaClaveEnVarios() async throws {
        let t = try Taller(), xs = try ["a", "b", "c"].map { try t.numerado($0, 2) }
        var o = Opciones()
        o.clave = "vieja"
        let puestas = try await Ejecutor.correr(.proteger, xs, o, en: nil).archivos
        #expect(puestas.count == 3 && puestas.allSatisfy { PDFDocument(url: $0)!.isLocked })

        o.claveNueva = "nueva"
        let cambiadas = try await Ejecutor.correr(.cambiarClave, puestas, o, en: nil).archivos
        #expect(cambiadas.map(\.lastPathComponent) == ["a", "b", "c"].map { "\($0) (con contraseña) (contraseña nueva).pdf" })
        for u in cambiadas {
            #expect(!PDFDocument(url: u)!.unlock(withPassword: o.clave))
            #expect(PDFDocument(url: u)!.unlock(withPassword: o.claveNueva))
        }

        // Uno con otra contraseña y uno sin contraseña no detienen a los demás, y se sabe cuáles fueron.
        let mezcla = [puestas[0], cambiadas[1], xs[2], puestas[2]]
        let r = try await Ejecutor.correr(.desbloquear, mezcla, o, en: nil)
        #expect(r.fallas.map(\.archivo) == [cambiadas[1], xs[2]])
        #expect(r.avisos.count == 1 && r.avisos[0].contains("2 de 4") && r.avisos[0].contains("c.pdf no tiene contraseña"))
        #expect(r.archivos.count == 2 && r.archivos.allSatisfy { !PDFDocument(url: $0)!.isEncrypted })
        #expect(r.archivos.map(textos) == [textos(xs[0]), textos(xs[2])])

        // Si falta un dato, el motivo se dice una sola vez.
        o.claveNueva = ""
        await #expect(throws: ErrorPDF("Escribe la contraseña nueva.")) { try await Ejecutor.correr(.cambiarClave, puestas, o, en: nil) }
    }

    /// Cada grupo de archivos tiene su contraseña. No hay que decir cuál es de cuál, y cada grupo puede quedar con una nueva distinta.
    @Test func gruposConDistintaClave() async throws {
        let t = try Taller(), xs = try ["a", "b", "c", "d"].map { try t.numerado($0, 2) }, claves = ["uno", "dos", "uno", "tres"]
        var puestas: [URL] = [], o = Opciones()
        for (x, c) in zip(xs, claves) {
            o.clave = c
            puestas += try await Ejecutor.correr(.proteger, [x], o, en: nil).archivos
        }
        var otra = OtraClave()
        (o.clave, otra.actual) = (claves[0], claves[1])
        o.otrasClaves = [otra]
        let libres = try await Ejecutor.correr(.desbloquear, puestas, o, en: nil)
        #expect(libres.archivos.map(textos) == xs.prefix(3).map(textos))
        #expect(libres.fallas == [Falla(archivo: puestas[3], mensaje: "Ninguna de las contraseñas abre d (con contraseña).pdf.")])

        // Sin una nueva propia, el segundo grupo queda con la del primero.
        let comun = "comun", propia = "propia"
        o.claveNueva = comun
        var cambiadas = try await Ejecutor.correr(.cambiarClave, Array(puestas.prefix(3)), o, en: nil).archivos
        #expect(cambiadas.map { PDFDocument(url: $0)!.unlock(withPassword: comun) } == [true, true, true])
        o.otrasClaves[0].nueva = propia
        cambiadas = try await Ejecutor.correr(.cambiarClave, Array(puestas.prefix(3)), o, en: nil).archivos
        #expect(cambiadas.map { PDFDocument(url: $0)!.unlock(withPassword: comun) } == [true, false, true])
        #expect(cambiadas.map { PDFDocument(url: $0)!.unlock(withPassword: propia) } == [false, true, false])
        // Las contraseñas de los grupos tampoco se guardan con los flujos.
        #expect(try !String(decoding: JSONEncoder().encode(o), as: UTF8.self).contains(propia))
    }

    @Test func girarEnVarios() async throws {
        let t = try Taller(), a = try t.numerado("a", 3), b = try t.numerado("b", 1)
        let doc = PDFDocument(url: a)!
        doc.page(at: 1)!.rotation = 270
        let girado = try t.escribir("girado.pdf", doc.dataRepresentation()!)
        func giros(_ u: URL) -> [Int] { let d = PDFDocument(url: u)!; return (0..<d.pageCount).map { d.page(at: $0)!.rotation } }
        var o = Opciones()
        let todas = try await Ejecutor.correr(.girar, [girado, b], o, en: nil)
        #expect(todas.archivos.map(giros) == [[90, 0, 90], [90]])
        #expect(todas.archivos.map(textos) == [textos(a), textos(b)])
        #expect(todas.archivos[0].lastPathComponent == "girado (girado).pdf")
        (o.girarCuales, o.giroPaginas) = (.ultima, 180)
        #expect(try await Ejecutor.correr(.girar, [girado, b], o, en: nil).archivos.map(giros) == [[0, 270, 180], [180]])
        (o.girarCuales, o.paginas, o.giroPaginas) = (.escritas, "2-", 270)
        let r = try await Ejecutor.correr(.girar, [girado, b], o, en: nil)
        #expect(r.archivos.map(giros) == [[0, 180, 270]] && r.fallas.map(\.archivo) == [b])
        #expect(giros(girado) == [0, 270, 0])
    }

    @Test func quitarPaginasEnVarios() async throws {
        let t = try Taller(), a = try t.numerado("a", 4), b = try t.numerado("b", 2), c = try t.numerado("c", 1)
        var o = Opciones()
        o.quitarCuales = .ultima
        let r = try await Ejecutor.correr(.quitarPaginas, [a, b, c], o, en: nil)
        #expect(r.archivos.map(textos) == [["Hoja 1 de a", "Hoja 2 de a", "Hoja 3 de a"], ["Hoja 1 de b"]])
        #expect(r.fallas == [Falla(archivo: c, mensaje: "c.pdf quedaría sin páginas.")])
        o.quitarCuales = .escritas
        await #expect(throws: ErrorPDF("Escribe qué páginas, por ejemplo 1-3, 5.")) { try await Ejecutor.correr(.quitarPaginas, [a, b], o, en: nil) }
        o.paginas = "1, 3"
        let s = try await Ejecutor.correr(.quitarPaginas, [a, b], o, en: nil)
        #expect(s.archivos.map(textos) == [["Hoja 2 de a", "Hoja 4 de a"]] && s.fallas.map(\.archivo) == [b])

        // Las blancas están en sitios distintos en cada archivo.
        func hoja(_ s: String) -> (CGContext) -> Void { Taller.texto(s, 72, 700) }
        let x = try t.pdf("x.pdf", [{ _ in }, hoja("uno"), { _ in }, hoja("dos")]), y = try t.pdf("y.pdf", [hoja("tres"), { _ in }])
        o.quitarCuales = .blancas
        let z = try await Ejecutor.correr(.quitarPaginas, [x, y, a], o, en: nil)
        #expect(z.archivos.map(textos) == [["uno", "dos"], ["tres"]])
        #expect(z.fallas == [Falla(archivo: a, mensaje: "a.pdf no tiene páginas en blanco.")])
        #expect(z.avisos == ["No se procesó 1 de 3 archivos. a.pdf no tiene páginas en blanco.", "Páginas quitadas de x.pdf: 1, 3.", "Páginas quitadas de y.pdf: 2."])
    }

    /// La marca de una página se repite en los demás archivos según el tamaño de cada página.
    @Test func recortarVariosConUnaMarca() async throws {
        let t = try Taller(), a = try t.numerado("a", 2), b = try t.numerado("b", 1), doc = PDFDocument(url: b)!
        doc.page(at: 0)!.setBounds(CGRect(x: 0, y: 0, width: 306, height: 396), for: .mediaBox)
        let chico = try t.escribir("chico.pdf", doc.dataRepresentation()!), malo = try t.escribir("malo.pdf", Data("no soy un pdf, solo texto suelto".utf8))
        let r = try await Ejecutor.recortar([a, chico, malo], marca: CGRect(x: 0, y: 396, width: 612, height: 396), en: 1, de: a, soloEsa: false, carpeta: nil)
        func cajas(_ u: URL) -> [CGRect] { let d = PDFDocument(url: u)!; return (0..<d.pageCount).map { d.page(at: $0)!.bounds(for: .cropBox) } }
        #expect(r.archivos.map(cajas) == [Array(repeating: CGRect(x: 0, y: 396, width: 612, height: 396), count: 2), [CGRect(x: 0, y: 198, width: 306, height: 198)]])
        #expect(r.fallas.map(\.archivo) == [malo])
    }

    /// Poner, cambiar y quitar la contraseña no puede cambiar nada más del documento.
    @Test(arguments: [true, false]) func laClaveNoCambiaLoDemas(sinLimites: Bool) throws {
        let t = try Taller(), doc = PDFDocument(url: try t.numerado("a", 3))!
        Formularios.agregar(.texto, a: doc, pagina: 0, zona: CGRect(x: 72, y: 500, width: 200, height: 20))!.widgetStringValue = "Escrito"
        let indice = PDFOutline(), capitulo = PDFOutline(), enlace = PDFAnnotation(bounds: CGRect(x: 72, y: 650, width: 100, height: 20), forType: .link, withProperties: nil)
        capitulo.label = "Capítulo dos"
        capitulo.destination = PDFDestination(page: doc.page(at: 1)!, at: CGPoint(x: 0, y: 700))
        indice.insertChild(capitulo, at: 0)
        doc.outlineRoot = indice
        enlace.action = PDFActionGoTo(destination: PDFDestination(page: doc.page(at: 2)!, at: .zero))
        doc.page(at: 0)!.addAnnotation(enlace)
        doc.page(at: 1)!.rotation = 90
        // PDFKit no agrega adjuntos ni etiquetas de accesibilidad, así que se escriben directamente.
        let e = try DocPDF(doc.dataRepresentation()!)
        let adjunto = e.agregar(.flujo(Flujo(dic: ["Type": .nombre("EmbeddedFile")], datos: Data("contenido adjunto".utf8))))
        let ficha = e.agregar(.dic(["Type": .nombre("Filespec"), "F": .texto("nota.txt"), "UF": .texto("año.txt"), "EF": .dic(["F": .ref(adjunto)])]))
        e.editarDic(e.raiz) {
            $0["Names"] = .dic(["EmbeddedFiles": .dic(["Names": .arreglo([.texto("nota.txt"), .ref(ficha)])])])
            $0["PageLabels"] = .dic(["Nums": .arreglo([.entero(0), .dic(["S": .nombre("r")])])])
            $0["StructTreeRoot"] = .dic(["Type": .nombre("StructTreeRoot")])
            $0["MarkInfo"] = .dic(["Marked": .booleano(true)])
            $0["Lang"] = .texto("es-CO")
        }
        let base = try t.escribir("base.pdf", e.escribir())
        func rasgos(_ u: URL, _ clave: String) throws -> [String] {
            let d = PDFDocument(url: u)!
            d.unlock(withPassword: clave)
            let c = d.outlineRoot?.child(at: 0), l = d.page(at: 0)!.annotations.first { $0.type == "Link" }
            let a = (l?.action as? PDFActionGoTo)?.destination.page ?? l?.destination?.page
            return [c?.label ?? "", "\(c?.destination?.page.map { d.index(for: $0) } ?? -1)", "\(a.map { d.index(for: $0) } ?? -1)", Formularios.campos(d).first?.widgetStringValue ?? "",
                    "\(d.page(at: 1)!.rotation)", d.page(at: 1)!.label ?? "", (0..<d.pageCount).map { d.page(at: $0)!.string ?? "" }.joined()]
        }
        let antes = try rasgos(base, "")
        #expect(antes.prefix(6) == ["Capítulo dos", "1", "2", "Escrito", "90", "ii"])

        var o = Opciones()
        (o.clave, o.claveNueva, o.permitirCopiar, o.permitirImprimir) = ("vieja", "nueva", sinLimites, sinLimites)
        let puesta = try Contrasena.proteger(base, o, en: nil).archivos[0]
        #expect(try rasgos(puesta, "vieja") == antes)
        let cambiada = try Contrasena.cambiar(puesta, o, en: nil).archivos[0]
        #expect(try rasgos(cambiada, "nueva") == antes)
        o.clave = "nueva"
        let libre = try Contrasena.desbloquear(cambiada, o, en: nil).archivos[0]
        #expect(!PDFDocument(url: libre)!.isEncrypted)
        #expect(try rasgos(libre, "") == antes)
        let f = try DocPDF(Data(contentsOf: libre)), c = f.obtener(f.raiz).diccionario ?? [:]
        let nombres = f.resolver(f.resolver(f.resolver(c["Names"]).diccionario?["EmbeddedFiles"]).diccionario?["Names"]).lista ?? []
        let hallada = f.resolver(nombres.last).diccionario ?? [:]
        #expect(f.resolver(hallada["UF"]).texto == "año.txt")
        #expect(f.resolver(f.resolver(hallada["EF"]).diccionario?["F"]).comoFlujo.map { String(decoding: f.descomprimir($0).datos, as: UTF8.self) } == "contenido adjunto")
        #expect(c["StructTreeRoot"] != nil && c["MarkInfo"] != nil && f.resolver(c["Lang"]).texto == "es-CO")
    }

    /// Todo lo que se hace sin marcar nada en la página ni usar otro programa deja un resultado por archivo.
    @Test(arguments: [Funcion.dividir, .girar, .recortar, .numerar, .marcaDeAgua, .pdfAWord, .pdfAExcel, .pdfAPowerPoint, .pdfAImagenes, .comprimir, .reparar, .ocr, .proteger])
    func cadaFuncionRecibeVarios(f: Funcion) async throws {
        let t = try Taller("varios-\(f.rawValue)"), xs = try ["a", "b", "c"].map { try t.numerado($0, 1) }
        var o = Opciones()
        (o.clave, o.margenArriba) = ("abc", 10)
        let r = try await Ejecutor.correr(f, xs, o, en: nil)
        #expect(r.fallas.isEmpty && r.archivos.count == 3, "\(r.archivos.map(\.lastPathComponent)) \(r.avisos)")
    }

    @Test func elFlujoPasaArchivoPorArchivo() async throws {
        let t = try Taller(), malo = try t.escribir("malo.pdf", Data("no soy un pdf, solo texto suelto".utf8)), a = try t.numerado("a", 1), b = try t.numerado("b", 1)
        let r = try await Ejecutor.correr(Flujograma(nombre: "Entrega", pasos: [Paso(.numerar), Paso(.proteger)]), [malo, a, b], clave: "abc", en: nil)
        // Cada resultado lleva el nombre de su original, aunque falle uno anterior.
        #expect(r.archivos.map(\.lastPathComponent) == ["a (Entrega).pdf", "b (Entrega).pdf"])
        #expect(r.fallas.map(\.archivo) == [malo])
        let d = PDFDocument(url: r.archivos[1])!
        #expect(d.unlock(withPassword: "abc") && d.string!.contains("Hoja 1 de b"))
        // Si el flujo une, no se entrega una unión a la que le falte un archivo.
        await #expect(throws: ErrorPDF.self) { try await Ejecutor.correr(Flujograma(nombre: "Entrega", pasos: [Paso(.numerar), Paso(.unir)]), [malo, a, b], en: nil) }
    }
}
