import CoreText
import Foundation
import PDFKit
import Testing
@testable import Nucleo

/// El texto de los PDF que no escriben los espacios, donde PDFKit entrega "AnaPrueba".
@Suite struct TextoTests {
    static let contrato = ConversorTests.muestra("contrato"), columnas = ConversorTests.muestra("dos_columnas")

    private func leer(_ u: URL) throws -> String { try LectorDeTexto(u).leer(PDFDocument(url: u)!).map(\.s).joined(separator: "\n") }

    @Test func lasPalabrasQuedanSeparadas() throws {
        let c = try leer(Self.contrato), d = try leer(Self.columnas)
        for s in ["Entre la Fundación Ejemplo, que en adelante se llama la contratante, y Ana Prueba, que", "1. La contratista entrega el diseño de la encuesta y el manual de campo.",
                  "Diseño de la encuesta 15 de enero $4.500.000", "guardar en reserva los datos de los hogares,"] { #expect(c.contains(s), "\(s)") }
        for s in ["Los precios de los alimentos subieron en noviembre por se-\ngunda vez en el año.", "Figura 1: Índice de precios de alimentos", "La diferencia entre la ciudad más cara y la más barata"] { #expect(d.contains(s), "\(s)") }
        // Solo se agregan espacios.
        #expect(c.filter { !$0.isWhitespace } == textos(Self.contrato)[0].filter { !$0.isWhitespace })
    }

    @Test func cadaTramoVuelveASuSitio() throws {
        let p = PDFDocument(url: Self.contrato)!.page(at: 0)!, t = LectorDeTexto(Self.contrato).leer(p, 0), r = (t.s as NSString).range(of: "la Fundación Ejemplo, que")
        #expect(p.selection(for: t.enPDFKit(r))?.string == "laFundaciónEjemplo,que")
        #expect(t.desde(t.enPDFKit(r)) == "la Fundación Ejemplo, que")
        #expect(t.enPDFKit(NSRange(location: 0, length: 0)).length == 0)
    }

    /// Un título con las letras separadas, el número de una nota y un texto con sus espacios quedan como estaban.
    @Test func noPoneEspaciosDeMas() throws {
        let t = try Taller()
        func linea(_ partes: [(String, Double, Double)], _ y: Double, separado: Double = 0) -> (CGContext) -> Void {
            { c in
                let s = NSMutableAttributedString()
                for (x, tam, alza) in partes {
                    s.append(NSAttributedString(string: x, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, tam, nil),
                                                                        .init(kCTBaselineOffsetAttributeName as String): alza, .init(kCTKernAttributeName as String): separado]))
                }
                c.textPosition = CGPoint(x: 72, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(s), c)
            }
        }
        let a = try t.pdf("a.pdf", [{ c in
            linea([("CONTRATO", 12, 0)], 740, separado: 2.4)(c)
            linea([("Ana Prueba", 12, 0), ("1", 7, 5), (", Luis Ejemplo", 12, 0), ("2", 7, 5), (" y otros", 12, 0)], 700)(c)
            linea([("Un renglón común, con 12.500 pesos (de 2026) y pan a la mesa.", 12, 0)], 680)(c)
        }])
        #expect(try leer(a) == PDFDocument(url: a)!.page(at: 0)!.string)
        // El título se encuentra aunque sus letras estén separadas.
        #expect(try Censurar.buscar("contrato", en: a)[0]?.count == 1 && Censurar.buscar("Ana Prueba", en: a)[0]?.count == 1 && Censurar.buscar("pana", en: a).isEmpty)
    }

    @Test(arguments: ["Ana Prueba", "fundacion ejemplo", "datos de los hogares", "y el manual"]) func censurarEncuentraLoQueSeVe(frase: String) throws {
        let t = try Taller(), zonas = try Censurar.buscar(frase, en: Self.contrato)
        #expect(zonas.values.flatMap { $0 }.count == 1)
        let r = try Censurar.aplicar(Self.contrato, zonas, en: t.carpeta), s = TextoDePagina.llano(textos(r.archivos[0])[0]).filter { !$0.isWhitespace }
        #expect(!s.contains(TextoDePagina.llano(frase).filter { !$0.isWhitespace }))
        #expect(r.avisos.count == 1 && s.count == textos(Self.contrato)[0].filter { !$0.isWhitespace }.count - frase.filter { !$0.isWhitespace }.count, "Se borró algo más")
    }

    /// Lo que se busca puede pasar de un renglón a otro, también en medio de una palabra.
    @Test(arguments: ["noviembre es el más alto", "segunda vez", "por segunda vez en"]) func censurarSigueEnElOtroRenglon(frase: String) throws {
        let t = try Taller(), zonas = try Censurar.buscar(frase, en: Self.columnas)
        #expect(zonas.values.flatMap { $0 }.count == 2)
        let r = try Censurar.aplicar(Self.columnas, zonas, en: t.carpeta), s = try leer(r.archivos[0])
        for x in frase == "noviembre es el más alto" ? ["nivel de noviembre", "es el más alto"] : ["gunda vez"] { #expect(!s.contains(x), "\(x)") }
        #expect(s.contains("El nivel de") || frase != "noviembre es el más alto")
    }

    /// Con los renglones muy pegados solo se borra lo marcado, completo, y lo de arriba y lo de abajo se queda.
    @Test(arguments: [8.0, 9, 10, 11, 12], ["Helvetica", "Times New Roman", "Arial", "Verdana"]) func censurarConRenglonesPegados(salto: Double, letra: String) throws {
        let t = try Taller(), renglon = "El dato secreto queda aparte"
        let a = try t.pdf("a.pdf", [{ c in
            for (k, s) in ["Primero va la bodega de Pasto", renglon, "Tercero va la bodega de Tunja"].enumerated() { Taller.texto(s, 72, 700 - Double(k) * salto, 12, letra)(c) }
        }])
        for frase in ["dato secreto", "dato", "queda aparte", "El dato"] {
            let s = textos(try Censurar.aplicar(a, try Censurar.buscar(frase, en: a), en: t.carpeta).archivos[0])[0]
            let queda = "Primero va la bodega de Pasto \(renglon.replacingOccurrences(of: frase, with: "")) Tercero va la bodega de Tunja"
            #expect(s.filter { !$0.isWhitespace } == queda.filter { !$0.isWhitespace }, "\(frase)")
        }
    }

    /// La comprobación del final ve lo que siga en la zona, también con renglones pegados o texto girado.
    @Test func laComprobacionVeLoQueQueda() throws {
        let t = try Taller()
        let pegado = try t.pdf("pegado.pdf", [{ c in for k in 0..<3 { Taller.texto("El dato secreto queda aparte", 72, 700 - 10 * Double(k), 12)(c) } }])
        let girado = try t.pdf("girado.pdf", [{ c in
            c.translateBy(x: 200, y: 300)
            c.rotate(by: .pi / 4)
            Taller.texto("El dato secreto queda aparte", 0, 0, 24)(c)
        }])
        for a in [pegado, girado] {
            let zonas = try Censurar.buscar("dato secreto", en: a), r = try Censurar.aplicar(a, zonas, en: t.carpeta)
            let antes = try Data(contentsOf: a), despues = try Data(contentsOf: r.archivos[0])
            #expect(Censurar.quedaTexto(antes, zonas) == [0] && Censurar.quedaTexto(despues, zonas).isEmpty && r.avisos.count == 1, "\(a.lastPathComponent)")
        }
    }

    /// Una letra que cambia de largo al compararla, como la "ﬁ" unida, no daña la búsqueda en el resto de la página.
    @Test func buscarConLetrasUnidas() throws {
        let t = try Taller(), f = Taller.texto
        let a = try t.pdf("a.pdf", [{ c in
            f("La o\u{FB01}cina de Ana Pérez en la calle Weiß y el o\u{FB03}ce", 72, 700, 12, "Times New Roman", false)(c)
            f("Firma ANA PEREZ", 72, 680, 12, "Times New Roman", false)(c)
        }])
        #expect(try Censurar.buscar("ana perez", en: a)[0]?.count == 2 && Censurar.buscar("Oficina", en: a)[0]?.count == 1 && Censurar.buscar("calle weiss", en: a)[0]?.count == 1, "\(textos(a))")
        let p = PDFDocument(url: a)!.page(at: 0)!, x = LectorDeTexto(a).leer(p, 0)
        #expect(Frase("ana pérez")!.tramos(x, p).map { p.selection(for: $0)!.string! } == ["Ana Pérez", "ANA PEREZ"])
    }

    /// Una portada con los nombres en letras separadas y el apellido en otro renglón, que PDFKit entrega después de lo que hay al lado.
    @Test func censurarEnUnaPortada() throws {
        let t = try Taller(), f = Taller.texto
        func suelto(_ s: String, _ x: Double, _ y: Double) -> (CGContext) -> Void { f(s.map(String.init).joined(separator: " "), x, y, 11, "Helvetica", false) }
        let a = try t.pdf("portada.pdf", [{ c in
            f("Prueba firma en la segunda parte", 72, 500, 12, "Helvetica", false)(c)
            suelto("PRUEBA", 72, 686)(c)
            suelto("ANA", 72, 702)(c)
            f("Independiente", 320, 702, 12, "Helvetica", false)(c)
        }, f("La señora Ana Prueba, con C.C. 52.123.456, escribe desde Pasto.", 72, 700, 12, "Helvetica", false)])
        let escrito = try Censurar.buscar("ana prueba", en: a)
        #expect(escrito.mapValues(\.count) == [0: 2, 1: 1], "\(textos(a))")
        let h = try DatosPersonales.buscar(a, [.nombres])
        #expect(h.map(\.texto) == ["Ana Prueba"] && h.first?.lugares.map(\.pagina) == [0, 0, 1])
        for zonas in [escrito, Dictionary(grouping: h.flatMap(\.lugares), by: \.pagina).mapValues { $0.map(\.rect) }] {
            let s = textos(try Censurar.aplicar(a, zonas, en: t.carpeta).archivos[0]).map(TextoDePagina.junto)
            #expect(s[0].filter { $0 != " " }.contains("independiente") && s[0].contains("pruebafirma") && s[0].count == "independientepruebafirmaenlasegundaparte".count, "\(s)")
            #expect(!s[1].contains("prueba") && s[1].contains("escribedesdepasto"))
        }
    }

    @Test func compararDividirYEditar() throws {
        let t = try Taller(), rs = try EditarTexto.renglones(Self.contrato, pagina: 0)
        let r = try #require(rs.first { $0.texto == "informar cada semana el avance del trabajo." }, "\(rs.map(\.texto))")
        let otro = try EditarTexto.aplicar(Self.contrato, [.init(pagina: 0, renglon: r, nuevo: "informar cada mes el avance del trabajo.")], [], en: t.carpeta).archivos[0]
        let c = try Comparar.comparar(Self.contrato, otro)
        #expect(c.diferencias.map(\.antes) == ["semana"] && c.diferencias.map(\.despues) == ["mes"], "\(c.diferencias)")
        #expect(c.quitado[0]?.count == 1 && (20...60).contains(c.quitado[0]?.first?.width ?? 0))

        var o = Opciones()
        o.division = .texto
        o.textoDivision = "Entre la Fundación"
        #expect(try Paginas.dividir(Paginas.unir([Self.contrato, otro], en: t.carpeta, Progreso()).archivos[0], o, en: t.carpeta, Progreso()).archivos.count == 2)
    }
}
