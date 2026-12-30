import Foundation
import PDFKit
import Testing
@testable import Nucleo

@Suite struct PaginasTests {
    @Test func unirConservaPaginasYOrden() throws {
        let t = try Taller(), a = try t.numerado("a", 2), b = try t.numerado("b", 3)
        let r = try Paginas.unir([b, a], en: nil, Progreso())
        #expect(textos(r.archivos[0]) == ["Hoja 1 de b", "Hoja 2 de b", "Hoja 3 de b", "Hoja 1 de a", "Hoja 2 de a"])
    }

    @Test func dividirPorRangosYCadaTantas() throws {
        let t = try Taller(), a = try t.numerado("a", 5)
        var o = Opciones()
        o.cadaTantas = 2
        #expect(try Paginas.dividir(a, o, en: nil, Progreso()).archivos.map { textos($0).count } == [2, 2, 1])
        o.division = .rangos
        o.rangos = "2-3, 5"
        let r = try Paginas.dividir(a, o, en: nil, Progreso())
        #expect(r.archivos.map(textos) == [["Hoja 2 de a", "Hoja 3 de a"], ["Hoja 5 de a"]])
        o.rangos = "4-9"
        #expect(throws: ErrorPDF.self) { try Paginas.dividir(a, o, en: nil, Progreso()) }
    }

    @Test func ordenarQuitarYRotar() throws {
        let t = try Taller(), a = try t.numerado("a", 3)
        let r = try Paginas.organizar(a, [PaginaPuesta(indice: 2, giro: 90), PaginaPuesta(indice: 0)], en: nil)
        #expect(textos(r.archivos[0]) == ["Hoja 3 de a", "Hoja 1 de a"])
        #expect(PDFDocument(url: r.archivos[0])!.page(at: 0)!.rotation == 90)
    }

    @Test func nuncaSobrescribe() throws {
        let t = try Taller(), a = try t.numerado("a", 1), antes = try Data(contentsOf: a)
        let uno = try Marcas.numerar(a, Opciones(), en: nil).archivos[0], dos = try Marcas.numerar(a, Opciones(), en: nil).archivos[0]
        #expect(uno != dos)
        #expect(try Data(contentsOf: a) == antes)
        #expect(throws: ErrorPDF.self) { try Archivos.guardar(Data(), en: a) }
    }

    @Test func recortarCambiaLoVisible() async throws {
        let t = try Taller(), a = try t.numerado("a", 1)
        let r = try await Ejecutor.recortar([a], marca: CGRect(x: 0, y: 396, width: 612, height: 396), en: 0, de: a, soloEsa: false, carpeta: nil)
        #expect(PDFDocument(url: r.archivos[0])!.page(at: 0)!.bounds(for: .cropBox) == CGRect(x: 0, y: 396, width: 612, height: 396))
    }

    @Test func numerarYMarcarConservanElTexto() throws {
        let t = try Taller(), a = try t.numerado("a", 3)
        var o = Opciones()
        o.formatoNumero = .paginaDeTotal
        o.desdePagina = 2
        let n = try Marcas.numerar(a, o, en: nil).archivos[0]
        #expect(textos(n)[0] == "Hoja 1 de a")
        #expect(textos(n)[2].contains("Hoja 3 de a") && textos(n)[2].contains("Página 2 de 2"))
        let m = try Marcas.marcaDeAgua(n, o, en: nil).archivos[0]
        #expect(textos(m).allSatisfy { $0.contains("BORRADOR") && $0.contains("Hoja") })
    }

    @Test func numerarUnaPaginaGirada() throws {
        let t = try Taller(), a = try t.numerado("a", 1)
        let g = try Paginas.organizar(a, [PaginaPuesta(indice: 0, giro: 90)], en: nil).archivos[0]
        let n = PDFDocument(url: try Marcas.numerar(g, Opciones(), en: nil).archivos[0])!
        // En una página girada 90 grados, el centro de abajo como se ve es el borde derecho por dentro.
        let caja = n.findString("1", withOptions: []).map { $0.bounds(for: n.page(at: 0)!) }.max { $0.midX < $1.midX }!
        #expect(caja.midX > 570 && abs(caja.midY - 396) < 10)
    }

    @Test func contrasenaDeIdaYVuelta() throws {
        let t = try Taller(), a = try t.numerado("a", 2)
        var o = Opciones()
        o.clave = "ñandú 123"
        #expect(throws: ErrorPDF.self) { try Contrasena.proteger(a, o, en: nil) }
        o.clave = "clave 123"
        o.permitirCopiar = false
        let p = try Contrasena.proteger(a, o, en: nil).archivos[0]
        #expect(PDFDocument(url: p)!.isLocked)
        #expect(throws: ErrorPDF.self) { try Marcas.numerar(p, o, en: nil) }
        var mala = o
        mala.clave = "otra"
        #expect(throws: ErrorPDF.self) { try Contrasena.desbloquear(p, mala, en: nil) }
        let d = try Contrasena.desbloquear(p, o, en: nil).archivos[0]
        #expect(!PDFDocument(url: d)!.isEncrypted)
        #expect(textos(d) == textos(a))
        #expect(try DocPDF(Data(contentsOf: d)).paginas().count == 2)
    }
}

@Suite struct FormulariosTests {
    @Test func llenarYAplanar() throws {
        let t = try Taller(), a = try t.numerado("a", 1), doc = PDFDocument(url: a)!
        let campo = Formularios.agregar(.texto, a: doc, pagina: 0, zona: CGRect(x: 72, y: 500, width: 200, height: 20))!
        campo.widgetStringValue = "Valor escrito"
        Formularios.agregar(.casilla, a: doc, pagina: 0, zona: CGRect(x: 72, y: 460, width: 14, height: 14))!.buttonWidgetState = .onState
        let r = try Formularios.guardar(doc, origen: a, aplanar: false, en: nil).archivos[0], leido = PDFDocument(url: r)!
        #expect(Formularios.campos(leido).map(\.fieldName) == ["Campo 1", "Campo 2"])
        #expect(Formularios.campos(leido)[0].widgetStringValue == "Valor escrito")
        #expect(Formularios.campos(leido)[1].buttonWidgetState == .onState)
        let plano = try Formularios.guardar(doc, origen: a, aplanar: true, en: nil).archivos[0]
        #expect(Formularios.campos(PDFDocument(url: plano)!).isEmpty)
        #expect(textos(plano)[0].contains("Valor escrito"))
    }

    /// Un campo agregado a un documento que ya tenía formulario queda en la lista de campos junto a los anteriores.
    @Test func agregarAUnFormulario() throws {
        let t = try Taller(), a = try t.numerado("a", 1), doc = PDFDocument(url: a)!
        Formularios.agregar(.texto, a: doc, pagina: 0, zona: CGRect(x: 72, y: 500, width: 200, height: 20))
        let uno = try Formularios.guardar(doc, origen: a, aplanar: false, en: nil).archivos[0], otra = PDFDocument(url: uno)!
        Formularios.agregar(.casilla, a: otra, pagina: 0, zona: CGRect(x: 72, y: 460, width: 14, height: 14))
        let dos = try Formularios.guardar(otra, origen: uno, aplanar: false, en: nil).archivos[0]
        let e = try DocPDF(Data(contentsOf: dos))
        let campos = e.resolver(e.resolver(e.obtener(e.raiz).diccionario?["AcroForm"]).diccionario?["Fields"]).lista ?? []
        #expect(Set(campos.compactMap { e.resolver($0).diccionario?["T"]?.texto }) == ["Campo 1", "Campo 2"])
        #expect(Formularios.campos(PDFDocument(url: dos)!).count == 2)
    }
}
