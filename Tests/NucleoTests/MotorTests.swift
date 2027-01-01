import CoreGraphics
import Foundation
@testable import Nucleo
import Testing

/// El puente entre Swift y el conversor, sin el conversor.
@Suite struct PuenteTests {
    private func js(_ guion: String) async throws -> String {
        let motor = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../motor").standardizedFileURL
        return try await Motor(motor).evaluar(motor.appendingPathComponent("base.js"), guion)
    }

    @Test func textosYBytes() async throws {
        #expect(try await js("new TextDecoder().decode(new TextEncoder().encode('Ñandú 😀 $450.000'))") == "Ñandú 😀 $450.000")
        #expect(try await js("atob(btoa('hola')) + Buffer.from('café').toString('base64') + Buffer.from('Y2Fmw6k=', 'base64').toString('utf8')") == "holaY2Fmw6k=café")
        #expect(try await js("Buffer.from([0x61, 0, 0xf1, 0]).toString('utf16le') + Buffer.from([0xf1]).toString('latin1')") == "aññ")
        #expect(try await js("const b = Buffer.alloc(8); b.writeUInt32BE(0xdeadbeef, 2); [b.readUInt16BE(2), b.readInt16BE(4), b.subarray(2, 4).readUInt16LE(0), b.subarray(2) instanceof Buffer].join()") == "57005,-16657,44510,true")
    }

    @Test func comprimirYResumen() async throws {
        #expect(try await js("const t = Buffer.from('abc'.repeat(5000)), z = nodo.zlib.deflateSync(t); [z.length < 200, nodo.zlib.inflateSync(z).equals(t), nodo.zlib.inflateRawSync(z.subarray(2)).equals(t)].join()") == "true,true,true")
        // "hola hola" comprimido con brotli.
        #expect(try await js("nodo.zlib.brotliDecompressSync(Buffer.from('CwSAaG9sYSBob2xhAw==', 'base64')).toString('utf8')") == "hola hola")
        #expect(try await js("nodo.crypto.createHash('sha256').update('abc').digest('hex').slice(0, 16)") == "ba7816bf8f01cfea")
    }

    @Test func archivosDeFuentes() async throws {
        #expect(try await js("""
        const r = '/System/Library/Fonts/Helvetica.ttc', d = nodo.fs.openSync(r), b = Buffer.alloc(4)
        nodo.fs.readSync(d, b, 0, 4, 0)
        ;[b.toString('latin1'), nodo.fs.statSync(r).isFile(), nodo.fs.readdirSync('/System/Library/Fonts', { withFileTypes: true }).some((e) => e.name === 'Helvetica.ttc' && e.isFile())].join()
        """) == "ttcf,true,true")
        // Solo puede leer fuentes.
        #expect(try await js("try { nodo.fs.readFileSync('/etc/hosts'); 'leyó' } catch (e) { e.code }") == "ENOENT")
    }

    @Test func promesasTurnosYErrores() async throws {
        #expect(try await js("new Promise((r) => setTimeout(() => setImmediate(() => r('listo')), 50))") == "listo")
        await #expect(throws: ErrorPDF.self) { _ = try await js("Promise.reject(new Error('no salió'))") }
        await #expect(throws: ErrorPDF.self) { _ = try await js("new Promise(() => {})") }
        await #expect(throws: ErrorPDF.self) { _ = try await js("noExiste()") }
    }
}

@Suite struct AOfficeTests {
    @Test func avisosPorPagina() {
        func p(_ n: Int, _ e: String) -> Motor.Pagina { .init(page: n, status: e) }
        #expect(AOffice.avisos([p(1, "ok"), p(2, "ok")], .docx).isEmpty)
        #expect(AOffice.avisos([p(1, "ok"), p(2, "ocr"), p(3, "degraded"), p(4, "degraded"), p(5, "degraded")], .docx) == [
            "Páginas escaneadas con texto que hay que revisar contra el original: 2.",
            "Páginas que quedaron como imagen porque su diseño no se podía reconstruir bien: 3, 4, 5.",
        ])
        #expect(AOffice.avisos([p(1, "scanned"), p(2, "scanned")], .xlsx) == ["Páginas que no se pudieron pasar a celdas porque no se reconoció su texto: 1, 2."])
    }
}

/// Convierte los documentos de Tests/Muestras con el conversor empacado.
@Suite(.serialized, .enabled(if: Motor.incluido)) struct ConversorTests {
    static func muestra(_ n: String) -> URL { URL(fileURLWithPath: #filePath).appendingPathComponent("../../Muestras/\(n).pdf").standardizedFileURL }

    @Test(arguments: ["factura", "dos_columnas", "contrato"], [Funcion.pdfAWord, .pdfAExcel, .pdfAPowerPoint])
    func convertir(nombre: String, funcion: Funcion) async throws {
        let t = try Taller("\(nombre)-\(funcion.rawValue)"), t0 = Date()
        let r = try await Ejecutor.correr(funcion, [Self.muestra(nombre)], Opciones(), en: t.carpeta)
        print("TIEMPO: \(nombre) \(funcion.rawValue) \(Int(Date().timeIntervalSince(t0) * 1000)) ms \(r.avisos)")
        #expect(r.avisos.isEmpty)
        #expect(try Data(contentsOf: r.archivos[0]).starts(with: Data("PK".utf8)))
    }

    /// Las celdas de cada tabla de un Word, fila por fila.
    private func tablas(_ docx: URL) async throws -> [[[String]]] {
        try await parte(docx, "word/document.xml").trozos("w:tbl").map { $0.trozos("w:tr").map { $0.trozos("w:tc").map(\.textoXML) } }
    }

    private func parte(_ archivo: URL, _ nombre: String) async throws -> String {
        try await Externo.correr(URL(fileURLWithPath: "/usr/bin/unzip"), ["-p", archivo.path, nombre])
    }

    private func convertida(_ url: URL, _ f: Funcion, _ t: Taller) async throws -> URL {
        try await Ejecutor.correr(f, [url], Opciones(), en: t.carpeta).archivos[0]
    }

    @Test func tablasSinBordes() async throws {
        let t = try Taller("tablas")
        #expect(try await tablas(convertida(Self.muestra("dos_columnas"), .pdfAWord, t)) == [[
            ["Ciudad", "Octubre", "Noviembre"], ["Pasto", "412.300", "418.900"], ["Ibagué", "398.750", "405.120"], ["Neiva", "401.480", "409.660"],
        ]])
        #expect(try await tablas(convertida(Self.muestra("contrato"), .pdfAWord, t)) == [[
            ["Producto", "Fecha", "Valor"], ["Diseño de la encuesta", "15 de enero", "$4.500.000"], ["Manual de campo", "28 de febrero", "$3.250.000"],
        ]])
    }

    /// Una matriz con frases en las celdas ocupa todo el ancho, como dos columnas de texto, pero es una sola tabla.
    @Test func tablaAnchaConFrases() async throws {
        let t = try Taller("ancha")
        let titulos = ["Actividad", "Riesgo", "Causa", "Medida", "Responsable", "Fecha"]
        let celdas = [
            [["Encuesta a los", "hogares de la", "zona rural"], ["Los hogares no", "abren la puerta", "a la persona"], ["Desconfianza por", "robos recientes", "en las veredas"], ["Avisar antes con", "la junta de", "acción comunal"], ["Coordinación de", "campo con apoyo", "de la alcaldía"], ["Antes del inicio", "del trabajo de", "campo, en enero"]],
            [["Digitación de los", "formularios en", "la base"], ["Errores al pasar", "las respuestas", "al computador"], ["Formularios con", "letra que no se", "entiende bien"], ["Digitar dos veces", "el diez por", "ciento"], ["Equipo de datos y", "dos personas de", "apoyo"], ["Cada viernes", "durante los dos", "meses de campo"]],
            [["Entrevistas con", "funcionarios de", "las entidades"], ["Las personas", "citadas cambian", "la fecha"], ["Agendas llenas al", "cierre del año", "fiscal"], ["Pedir las citas", "con un mes de", "anticipación"], ["Dirección del", "proyecto y", "asistente"], ["Primera quincena", "de febrero, sin", "los festivos"]],
        ]
        let pdf = try t.pdf("matriz.pdf", [{ c in
            for (k, s) in titulos.enumerated() { Taller.texto(s, 60 + 82 * Double(k), 700, 8)(c) }
            for (f, fila) in celdas.enumerated() {
                for (k, celda) in fila.enumerated() {
                    for (r, s) in celda.enumerated() { Taller.texto(s, 60 + 82 * Double(k), 684 - 41 * Double(f) - 11 * Double(r), 8)(c) }
                }
            }
        }])
        let salen = try await tablas(convertida(pdf, .pdfAWord, t))
        #expect(salen.count == 1 && salen[0].allSatisfy { $0.count == 6 }, "\(salen.map { "\($0.count) x \($0.first?.count ?? 0)" })")
        #expect(salen.first?.first == titulos)
    }

    /// Una tabla de lado a lado con un hueco justo donde se separan las dos columnas de texto de abajo.
    @Test func tablaAnchaSobreDosColumnas() async throws {
        let t = try Taller("sobre")
        let filas = [
            ["Variable", "Media", "Mediana", "Máximo"], ["Ingreso", "329,2", "310,5", "474,0"], ["Activos", "139,3", "120,1", "622,5"],
            ["Ventas", "243,6", "201,9", "280,5"], ["Deuda", "119,3", "101,4", "366,0"],
        ]
        let pdf = try t.pdf("sobre.pdf", [{ c in
            for (f, fila) in filas.enumerated() {
                for (k, s) in fila.enumerated() { Taller.texto(s, [60, 190, 312, 440][k], 700 - 14 * Double(f), 10)(c) }
            }
            for y in [714.0, 696, 638] { c.fill(CGRect(x: 60, y: y, width: 492, height: 0.5)) }
            for r in 0..<20 {
                Taller.texto("El ingreso de los hogares creció en las regiones \(r + 10)", 60, 600 - 14 * Double(r), 9)(c)
                Taller.texto("La deuda de las familias bajó en las ciudades del \(r + 10)", 312, 600 - 14 * Double(r), 9)(c)
            }
        }])
        #expect(try await tablas(convertida(pdf, .pdfAWord, t)) == [filas])
    }

    @Test func parrafosListasYGuiones() async throws {
        let t = try Taller("parrafos")
        let columnas = try await parte(convertida(Self.muestra("dos_columnas"), .pdfAWord, t), "word/document.xml")
        let parrafos = columnas.trozos("w:p").map(\.textoXML)
        #expect(columnas.contains("w:num=\"2\""))
        #expect(parrafos.contains { $0.hasPrefix("Los precios de los alimentos subieron en noviembre por segunda vez en el año.") && $0.hasSuffix("en estos productos.") })
        #expect(parrafos.contains("La siguiente tabla compara la canasta básica en tres ciudades."))
        let contrato = try await parte(convertida(Self.muestra("contrato"), .pdfAWord, t), "word/document.xml").trozos("w:p")
        let items = contrato.filter { $0.contains("<w:numPr>") }.map(\.textoXML)
        #expect(items == [
            "La contratista entrega el diseño de la encuesta y el manual de campo.", "La contratante entrega la muestra de hogares antes del inicio del trabajo.",
            "El contrato dura tres meses desde la firma.", "guardar en reserva los datos de los hogares,", "informar cada semana el avance del trabajo.",
        ])
        #expect(contrato.map(\.textoXML).contains("Contrato de prestación de servicios"))
    }

    /// Lo que se perdía al abrir el resultado en Word y PowerPoint, aunque el texto estuviera bien.
    @Test func loQueSeVeEnWordYPowerPoint() async throws {
        let t = try Taller("vista")
        async let contrato = convertida(Self.muestra("contrato"), .pdfAWord, t)
        async let columnas = convertida(Self.muestra("dos_columnas"), .pdfAWord, t)
        async let factura = convertida(Self.muestra("factura"), .pdfAWord, t)
        async let lamina = convertida(Self.muestra("contrato"), .pdfAPowerPoint, t)
        let c = try await parte(contrato, "word/document.xml")
        #expect(c.contains("<w:footnoteReference "), "La nota al pie se queda sin su llamada")
        #expect(c.contains("w:ascii=\"Times New Roman\"") || c.contains("w:ascii=\"Arial\""), "Word cambiaría la letra por otra más ancha")
        let encabezado = try #require(c.trozos("w:tbl").first?.trozos("w:tr").first)
        #expect(encabezado.contains("<w:bottom w:val=\"single\""), "La tabla sin bordes trae una línea bajo el encabezado")
        #expect(try await parte(columnas, "word/document.xml").contains("<a:blip "), "La gráfica de barras no puede desaparecer")
        #expect(try await parte(factura, "word/document.xml").contains("<w:tab/>"), "La fecha y el NIT quedarían pegados")
        let l = try await parte(lamina, "ppt/slides/slide1.xml")
        #expect(l.contains("baseline=\"30000\""), "La nota al pie pierde su número")
        #expect(l.contains("<a:lnL w=\"0\"><a:noFill/>") || l.contains("<a:noFill/></a:lnL>"), "PowerPoint le pondría bordes negros a la tabla")
    }

    /// Lo que mostraron los artículos y notas reales: texto girado, superíndices, encabezados alternos y fórmulas.
    @Test func documentoLargoComoUnArticulo() async throws {
        let t = try Taller("articulo")
        let renglon = "El efecto del programa sobre el empleo se mantiene en todas las regiones del pais estudiadas"
        let a = try t.pdf("a.pdf", (1...6).map { i in { c in
            Taller.texto(i % 2 == 0 ? "Revista de prueba, volumen 3" : "Efectos del programa de empleo", i % 2 == 0 ? 72 : 380, 750, 9)(c)
            for r in 0..<24 { Taller.texto("\(renglon) \(i * 100 + r)", 72, 700 - Double(r) * 16, 11, "Times-Roman")(c) }
            if i == 1 {
                Taller.texto("La varianza es 4 m", 72, 300, 11, "Times-Roman")(c)
                Taller.texto("2", 160, 304.5, 7, "Times-Roman")(c)
                c.saveGState(); c.translateBy(x: 30, y: 300); c.rotate(by: .pi / 2)
                Taller.texto("MARCA LATERAL 2609", 0, 0, 18, "Times-Roman")(c)
                c.restoreGState()
            }
        } })
        let r = try await convertida(a, .pdfAWord, t), x = try await parte(r, "word/document.xml")
        #expect(!x.textoXML.contains("MARCA") && x.contains("<a:blip "), "El texto girado va como imagen y no entre los renglones")
        #expect(x.contains("w:vertAlign w:val=\"superscript\""))
        let margen = try #require(try Regex("<w:pgMar[^>]*w:left=\"(\\d+)\"").firstMatch(in: x)?[1].substring).flatMap { Int($0) }
        #expect(abs((margen ?? 0) - 1440) < 60, "La imagen del borde no corre el margen: \(margen ?? 0)")
        #expect(try await parte(r, "word/settings.xml").contains("evenAndOddHeaders"))
    }

    @Test func cifrasDeLaFactura() async throws {
        let t = try Taller("cifras")
        let hoja = try await parte(convertida(Self.muestra("factura"), .pdfAExcel, t), "xl/worksheets/sheet1.xml")
        let filas = hoja.trozos("row").map { $0.trozos("c").filter { !$0.contains("t=\"") }.compactMap { $0.trozos("v").first.map(\.textoXML) }.compactMap(Double.init) }.filter { !$0.isEmpty }
        #expect(filas == [[1, 450_000, 450_000], [12, 38000, 456_000], [250, 900, 225_000], [50, 7200, 360_000], [1_491_000]])
    }

    /// Un escaneado no trae texto: el conversor lo lee con Vision.
    /// En "412.300" el punto puede ser de miles o decimal, y el documento no trae otras cifras que lo aclaren.
    @Test func elIdiomaDecideLasCifrasAmbiguas() async throws {
        let pdf = try Data(contentsOf: Self.muestra("dos_columnas"))
        for (idioma, esperada) in [(Idioma.es, 412_300.0), (.en, 412.3)] {
            let t = try Taller("idioma")
            let hoja = try await parte(try t.escribir("hoja.xlsx", Motor.compartido.convertir(pdf, a: .xlsx, idioma, Progreso()).archivo), "xl/worksheets/sheet1.xml")
            #expect(hoja.trozos("v").map(\.textoXML).compactMap(Double.init).contains(esperada))
        }
    }

    @Test func escaneado() async throws {
        let t = try Taller("escaneado")
        let pagina = try #require(CGPDFDocument(Self.muestra("factura") as CFURL)?.page(at: 1)), k = 200 / 72.0
        let ctx = try #require(CGContext(data: nil, width: 1654, height: 2339, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.scaleBy(x: k, y: k); ctx.drawPDFPage(pagina)
        let foto = try #require(ctx.makeImage())
        let r = try await Ejecutor.correr(.pdfAWord, [t.pdf("escaneado", [{ $0.draw(foto, in: CGRect(x: 0, y: 0, width: 595, height: 842)) }])], Opciones(), en: t.carpeta)
        #expect(r.avisos == ["Páginas escaneadas con texto que hay que revisar contra el original: 1."])
        let texto = try await parte(r.archivos[0], "word/document.xml").textoXML
        for esperado in ["Factura de venta 0042", "Impresión de formularios", "1.491.000"] { #expect(texto.contains(esperado), "\(texto)") }
    }
}

private extension String {
    /// Los elementos con esa etiqueta, sin los que van dentro de otro igual.
    func trozos(_ etiqueta: String) -> [String] {
        matches(of: try! Regex("(?s)<\(etiqueta)(?: [^>]*[^/])?>.*?</\(etiqueta)>")).map { String(self[$0.range]) }
    }

    var textoXML: String {
        replacingOccurrences(of: "<w:br/>", with: " ").replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
