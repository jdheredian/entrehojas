import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import Nucleo

/// Dividir según lo que dicen las páginas.
@Suite struct PorContenidoTests {
    @Test func unaFacturaDeDosPaginasQuedaJunta() {
        let p = PorContenido.porTexto("Factura No.", [
            "Factura No. 0042 Página 1 de 2\nCliente A", "FACTURA NO. 0042 Página 2 de 2\nTotal", "Anexo sin número", "Factura No. 0043\nVer también la Factura No. 0042",
        ])
        #expect(p.map(\.paginas) == [[0, 1, 2], [3]])
        #expect(p.map(\.nombre) == ["Factura No. 0042", "Factura No. 0043"])
    }

    @Test func otrosTextos() {
        // Un nombre después de dos puntos.
        #expect(PorContenido.porTexto("Empleado:", ["Empleado: Ana Pérez", "Empleado: Ana Pérez", "Empleado: Luis Gómez"]).map(\.paginas) == [[0, 1], [2]])
        // Un título sin dato divide cada vez, y no cuentan las menciones dentro de un párrafo.
        #expect(PorContenido.porTexto("Comprobante de pago", ["Portada", "Comprobante de pago", "Guarda este comprobante de pago", "Comprobante de pago"]).map(\.paginas) == [[0], [1, 2], [3]])
        #expect(PorContenido.porTexto("capitulo", ["Capítulo 1. Inicio", "Texto", "Capítulo 2. Fin"]).map(\.paginas) == [[0, 1], [2]])
        #expect(PorContenido.porTexto("nada", ["a", "b"]).count == 1)
    }

    @Test func dividirPorTextoIndiceYBlancas() throws {
        let t = try Taller(), hoja = { (s: String) in Taller.texto(s, 72, 700) }
        let a = try t.pdf("cuentas.pdf", [hoja("Cuenta No. 7/A"), hoja("Detalle"), { _ in }, hoja("Cuenta No. 8")])
        var o = Opciones()
        o.division = .texto
        o.textoDivision = "Cuenta No."
        let r = try Paginas.dividir(a, o, en: nil, Progreso()).archivos
        #expect(r.map(\.lastPathComponent) == ["cuentas Cuenta No. 7-A.pdf", "cuentas Cuenta No. 8.pdf"])
        #expect(r.map { textos($0).count } == [3, 1])
        o.textoDivision = "Recibo"
        #expect(throws: ErrorPDF.self) { try Paginas.dividir(a, o, en: nil, Progreso()) }

        o.division = .blancas
        #expect(try Paginas.dividir(a, o, en: nil, Progreso()).archivos.map { textos($0) } == [["Cuenta No. 7/A", "Detalle"], ["Cuenta No. 8"]])

        o.division = .indice
        #expect(throws: ErrorPDF.self) { try Paginas.dividir(a, o, en: nil, Progreso()) }
        let doc = PDFDocument(url: a)!, raiz = PDFOutline(), titulo = PDFOutline()
        titulo.label = "Informe"
        titulo.destination = PDFDestination(page: doc.page(at: 0)!, at: .zero)
        for (i, (n, p)) in [("Inicio", 1), ("Cierre", 3)].enumerated() {
            let c = PDFOutline()
            c.label = n
            c.destination = PDFDestination(page: doc.page(at: p)!, at: .zero)
            titulo.insertChild(c, at: i)
        }
        raiz.insertChild(titulo, at: 0)
        doc.outlineRoot = raiz
        let conIndice = try t.escribir("informe.pdf", doc.dataRepresentation()!)
        #expect(try Paginas.dividir(conIndice, o, en: nil, Progreso()).archivos.map(\.lastPathComponent) == ["informe pág. 1.pdf", "informe 1 Inicio.pdf", "informe 2 Cierre.pdf"])
    }

    /// El papel de un escaneado no es blanco del todo, tiene manchas y sombra en el borde.
    @Test func hojaEnBlancoEscaneada() throws {
        let t = try Taller()
        func papel(_ ctx: CGContext) {
            ctx.setFillColor(CGColor(gray: 0.88, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 612, height: 792))
            ctx.setFillColor(CGColor(gray: 0.2, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 12, height: 792))
            for (x, y) in [(100, 200), (300, 500), (420, 90)] { ctx.fillEllipse(in: CGRect(x: x, y: y, width: 2, height: 2)) }
        }
        let a = try t.pdf("escaneado.pdf", [papel, { papel($0); Taller.texto("Una sola línea corta", 72, 700)($0) }])
        let doc = PDFDocument(url: a)!
        #expect(PorContenido.esBlanca(doc.page(at: 0)!))
        #expect(!PorContenido.esBlanca(doc.page(at: 1)!))
    }
}

/// Los datos personales que se proponen para censurar. Todos los de estas pruebas son inventados.
@Suite struct DatosPersonalesTests {
    private func hallar(_ s: String, _ c: Set<DatoPersonal> = Set(DatoPersonal.allCases)) -> [DatoPersonal: [String]] {
        Dictionary(grouping: DatosPersonales.detectar(s, c), by: \.clase).mapValues { $0.map { (s as NSString).substring(with: $0.rango) } }
    }

    @Test func enEspanol() {
        let r = hallar("""
        CONTRATO DE PRESTACIÓN DE SERVICIOS
        Entre los suscritos, Ana María Pérez Gómez, identificada con cédula de ciudadanía No. 52.123.456 de Bogotá, y Carlos Rodríguez, con C.C. 1.020.304.050,
        se pagará a la señora Pérez la suma de $1.491.000. El Banco Ejemplo consignará en la cuenta de ahorros No. 123-456789-01.
        Correo: ana.perez@ejemplo.com.co. Teléfono 310 555 1234 o (601) 555 1234. Dirección: Calle 78 # 9-91, apto 302.
        LUIS GÓMEZ
        Contador
        Tarjeta 4111 1111 1111 1111. NIT 900.123.456-7. El 15 de noviembre de 2026 se hizo la entrega. En Neiva 401.480 y 409.660.
        """)
        #expect(r[.nombres]?.contains("Ana María Pérez Gómez") == true)
        #expect(r[.nombres]?.contains("Carlos Rodríguez") == true)
        #expect(r[.nombres]?.contains("LUIS GÓMEZ") == true)
        #expect(r[.nombres]?.contains("Contador") == false)
        #expect(r[.correos] == ["ana.perez@ejemplo.com.co"])
        #expect(r[.telefonos] == ["310 555 1234", "(601) 555 1234"])
        #expect(r[.documentos] == ["52.123.456", "1.020.304.050", "900.123.456-7"])
        #expect(r[.cuentas] == ["123-456789-01", "4111 1111 1111 1111"])
        #expect(r[.direcciones] == ["Calle 78 # 9-91, apto 302"])
    }

    @Test func enIngles() {
        let r = hallar("""
        Mr. John Smith lives at 742 Evergreen Terrace, Springfield, IL 62704. Call (555) 123-4567 or write to john@example.com.
        His SSN is 123-45-6789. Mary Jane Watson signed on November 15, 2026. Total due: 1,491,000.50. Order 2026-000123.
        """)
        #expect(r[.nombres] == ["John Smith", "Mary Jane Watson"])
        #expect(r[.correos] == ["john@example.com"])
        #expect(r[.telefonos] == ["(555) 123-4567"])
        #expect(r[.documentos] == ["123-45-6789"])
        #expect(r[.direcciones]?.first?.hasPrefix("742 Evergreen Terrace") == true)
        #expect(r[.cuentas] == nil)
    }

    @Test func soloLoPedidoYSinConfundir() {
        #expect(hallar("C.C. 3101234567 y celular 3105551234", [.telefonos]) == [.telefonos: ["3105551234"]])
        #expect(hallar("Código A-01, 12 unidades a $38.000 son $456.000. Página 3 de 10. Ley 1581 de 2012. Año 2026.").isEmpty)
        #expect(DatosPersonales.esTarjeta("5500-0000-0000-0004"))
        #expect(!DatosPersonales.esTarjeta("5500-0000-0000-0005"))
    }

    /// Lo propuesto se censura y no se puede volver a leer, tampoco donde el dato aparece solo.
    @Test func deLaBusquedaALaCensura() throws {
        let t = try Taller(), f = Taller.texto
        let a = try t.pdf("carta.pdf", [
            { f("La señora Ana Pérez, con C.C. 52.123.456, escribe desde ana@ejemplo.com.", 72, 700, 12, "Helvetica", false)($0) },
            { f("Referencia 52.123.456 del expediente. ANA PÉREZ firma.", 72, 700, 12, "Helvetica", false)($0) },
        ])
        let h = try DatosPersonales.buscar(a, Set(DatoPersonal.allCases))
        #expect(h.map(\.texto).sorted() == ["52.123.456", "Ana Pérez", "ana@ejemplo.com"])
        #expect(h.first { $0.clase == .documentos }?.lugares.map(\.pagina) == [0, 1])
        let zonas = Dictionary(grouping: h.flatMap(\.lugares), by: \.pagina).mapValues { $0.map(\.rect) }
        let r = textos(try Censurar.aplicar(a, zonas, en: nil).archivos[0]).joined(separator: " ")
        for s in ["52.123.456", "Pérez", "PÉREZ", "ana@"] { #expect(!r.contains(s)) }
        #expect(r.contains("escribe desde") && r.contains("del expediente"))
    }
}

/// Lo que se dibuja sobre la página y los campos que se detectan en un formulario impreso.
@Suite struct FigurasYCamposTests {
    @Test func figurasSobreUnaPagina() throws {
        let t = try Taller()
        let a = try t.pdf("a.pdf", [{ ctx in
            Taller.texto("Primera línea del texto", 72, 700)(ctx)
            Taller.texto("Segunda línea del texto", 72, 680)(ctx)
        }])
        let foto = try t.escribir("foto.png", Imagenes.codificar(Taller.foto(40, 20), .png)!)
        let hoja = PDFDocument(url: a)!.page(at: 0)!
        let lineas = Figura.renglones(en: CGRect(x: 70, y: 675, width: 60, height: 40), de: hoja)
        #expect(lineas.count == 2)
        #expect(Figura.renglones(en: CGRect(x: 300, y: 100, width: 50, height: 50), de: hoja) == [CGRect(x: 300, y: 100, width: 50, height: 50)])
        let r = try EditarTexto.aplicar(a, [], [.init(pagina: 0, punto: CGPoint(x: 305, y: 420), texto: "Encima", tamano: 12, color: [1, 1, 1])], [
            Figura(pagina: 0, clase: .resaltado(lineas), color: [1, 0.9, 0.3]),
            Figura(pagina: 0, clase: .rectangulo(CGRect(x: 300, y: 400, width: 100, height: 50)), color: [0.1, 0.3, 0.8], rellena: true),
            Figura(pagina: 0, clase: .ovalo(CGRect(x: 300, y: 300, width: 100, height: 50)), color: [0.8, 0.1, 0.1], grosor: 3),
            Figura(pagina: 0, clase: .trazo([CGPoint(x: 72, y: 200), CGPoint(x: 272, y: 200)]), grosor: 4),
            Figura(pagina: 0, clase: .imagen(foto, CGRect(x: 72, y: 300, width: 100, height: 100))),
        ], en: nil).archivos[0]
        #expect(textos(r)[0].contains("Segunda línea del texto") && textos(r)[0].contains("Encima"))
        // Mira el color de unos puntos, desde abajo a la izquierda.
        let img = Imagenes.pagina(PDFDocument(url: r)!.page(at: 0)!, ppp: 72)!, puntos = DocPDF.pixeles(img, gris: false)!
        func color(_ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(puntos[((791 - y) * 612 + x) * 3 + $0]) } }
        func cerca(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 30 } }
        #expect(cerca(color(395, 445), [25, 76, 204]))
        #expect(cerca(color(350, 325), [255, 255, 255]))
        #expect(cerca(color(170, 200), [0, 0, 0]))
        #expect(color(122, 350) != [255, 255, 255] && color(122, 390) == [255, 255, 255])
        // El resaltado pinta el fondo y deja las letras oscuras.
        let renglon = (72..<200).map { color($0, 704) }
        #expect(renglon.contains { cerca($0, [255, 230, 76]) } && renglon.contains { $0[0] < 110 })
    }

    @Test func detectaCamposYNoSeparadores() throws {
        let t = try Taller(), f = Taller.texto
        func linea(_ x0: Double, _ x1: Double, _ y: Double) -> (CGContext) -> Void {
            { $0.move(to: CGPoint(x: x0, y: y)); $0.addLine(to: CGPoint(x: x1, y: y)); $0.strokePath() }
        }
        let a = try t.pdf("formulario.pdf", [{ ctx in
            ctx.setLineWidth(0.7)
            f("Solicitud de vacaciones", 72, 740, 16, "Helvetica-Bold", false)(ctx)
            linea(72, 540, 732)(ctx)
            f("Nombre: ______________________", 72, 690, 12, "Helvetica", false)(ctx)
            f("Cédula:", 72, 660, 12, "Helvetica", false)(ctx)
            linea(125, 300, 658)(ctx)
            f("Fecha:", 320, 660, 12, "Helvetica", false)(ctx)
            linea(362, 500, 658)(ctx)
            ctx.stroke(CGRect(x: 72, y: 620, width: 10, height: 10))
            f("Remunerada", 88, 621, 12, "Helvetica", false)(ctx)
            ctx.stroke(CGRect(x: 72, y: 540, width: 400, height: 60))
            linea(72, 250, 460)(ctx)
            f("Firma", 72, 447, 12, "Helvetica", false)(ctx)
            // Una tabla y un índice, que no son para llenar.
            linea(72, 500, 380)(ctx)
            f("Ciudad", 76, 366, 11, "Helvetica", false)(ctx)
            linea(72, 500, 360)(ctx)
            f("Pasto", 76, 346, 11, "Helvetica", false)(ctx)
            linea(72, 500, 340)(ctx)
            f("Introducción .............................. 4", 72, 300, 11, "Helvetica", false)(ctx)
            linea(72, 220, 120)(ctx)
            f("1 Una nota al pie.", 72, 108, 9, "Helvetica", false)(ctx)
        }])
        let h = try Formularios.detectar(a)
        #expect(h.map(\.nombre) == ["Nombre", "Cédula", "Fecha", nil, nil, nil])
        #expect(h.map(\.tipo) == [.texto, .texto, .texto, .casilla, .texto, .texto])
        #expect(h.last.map { abs($0.zona.minY - 460) < 1 } == true)
        // Con los campos puestos ya no queda nada por detectar.
        let doc = PDFDocument(url: a)!
        for x in h { Formularios.agregar(x.tipo, a: doc, pagina: x.pagina, zona: x.zona, nombre: x.nombre) }
        let r = try Formularios.guardar(doc, origen: a, aplanar: false, en: nil).archivos[0]
        #expect(Formularios.campos(PDFDocument(url: r)!).compactMap(\.fieldName) == ["Nombre", "Cédula", "Fecha", "Campo 1", "Campo 2", "Campo 3"])
        #expect(try Formularios.detectar(r).isEmpty)
    }
}
