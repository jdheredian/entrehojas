import Foundation
import PDFKit
import Testing
@testable import Nucleo

@Suite struct ConversionTests {
    static func consola(_ programa: String, _ args: [String]) async throws -> String { try await Externo.correr(URL(fileURLWithPath: programa), args) }

    @Test func firmaDigitalSeVerificaPorFuera() async throws {
        let t = try Taller(), a = try t.numerado("a", 2), p12 = t.carpeta.appendingPathComponent("c.p12").path
        let k = t.carpeta.appendingPathComponent("k.pem").path, c = t.carpeta.appendingPathComponent("c.pem").path
        _ = try await Self.consola("/usr/bin/openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", k, "-out", c, "-days", "30", "-subj", "/CN=Persona de Prueba"])
        _ = try await Self.consola("/usr/bin/openssl", ["pkcs12", "-export", "-inkey", k, "-in", c, "-out", p12, "-passout", "pass:prueba"])
        #expect(throws: ErrorPDF.self) { try Firmar.certificado(URL(fileURLWithPath: p12), clave: "mala") }
        let cert = try Firmar.certificado(URL(fileURLWithPath: p12), clave: "prueba")
        #expect(cert.titular == "Persona de Prueba")
        let zona = CGRect(x: 300, y: 80, width: 200, height: 60)
        let uno = try Firmar.firmar(a, pagina: 1, zona: zona, .nombre("Persona de Prueba"), certificado: cert, en: nil).archivos[0]
        let dos = try Firmar.firmar(uno, pagina: 0, zona: zona, .trazos([[CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 1), CGPoint(x: 1, y: 0)]], proporcion: 2), certificado: cert, en: nil).archivos[0]
        #expect(textos(dos).map { $0.contains("de a") } == [true, true])
        #expect(try Data(contentsOf: dos).starts(with: Data(contentsOf: uno)), "La segunda firma no puede tocar lo ya firmado")
        #expect(throws: ErrorPDF.self) { try Firmar.firmar(uno, pagina: 0, zona: zona, .nombre("x"), certificado: nil, en: nil) }
        if FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/pdfsig") {
            let r = try await Self.consola("/opt/homebrew/bin/pdfsig", ["-nocert", dos.path])
            #expect(r.components(separatedBy: "Signature is Valid").count == 3, "\(r)")
            var danado = try Data(contentsOf: uno)
            let i = danado.count / 5
            danado[i] = danado[i] ^ 1
            let r2 = (try? await Self.consola("/opt/homebrew/bin/pdfsig", ["-nocert", try t.escribir("d.pdf", danado).path])) ?? ""
            #expect(!r2.contains("Signature is Valid"))
        }
    }

    /// Se cancela antes de abrir el programa, mientras se abre y cuando ya corre.
    @Test(arguments: [0, 1, 5, 20, 300]) func cancelarDetieneElPrograma(ms: Int) async throws {
        let inicio = Date(), t = Task { try await Externo.correr(URL(fileURLWithPath: "/bin/sleep"), ["20"]) }
        if ms > 0 { try await Task.sleep(for: .milliseconds(ms)) }
        t.cancel()
        await #expect(throws: CancellationError.self) { _ = try await t.value }
        #expect(Date().timeIntervalSince(inicio) < 10)
    }

    @Test(.enabled(if: Externo.ghostscript.ruta != nil)) func pdfAQuedaMarcadoYConSuTexto() async throws {
        let t = try Taller(), a = try EstructuraTests.mezcla(t)
        let r = try await Ejecutor.correr(.pdfAPdfA, [a], Opciones(), en: nil).archivos[0]
        #expect(textos(r)[0].contains("Este renglón se queda"))
        let doc = try DocPDF(Data(contentsOf: r))
        guard case .flujo(let xmp) = doc.resolver(doc.obtener(doc.raiz).diccionario?["Metadata"]) else { return #expect(Bool(false)) }
        let s = String(decoding: doc.descomprimir(xmp).datos, as: UTF8.self)
        #expect(s.contains("part='2'") || s.contains("<pdfaid:part>2") || s.contains("part=\"2\""))
    }

    @MainActor @Test func htmlConVariasPaginasYSinRed() async throws {
        let t = try Taller(), renglones = (1...90).map { "<p>Renglón número \($0)</p>" }.joined()
        let h = try t.escribir("a.html", Data("<meta charset=utf-8><h1>Título ñ</h1><img src='https://example.com/x.png'>\(renglones)".utf8))
        let r = try await Ejecutor.correr(.htmlAPdf, [h], Opciones(), en: nil), s = textos(r.archivos[0])
        #expect(s.count > 1 && s[0].contains("Título ñ") && s.joined().contains("Renglón número 90"))
        #expect(r.avisos.count == 1)
    }

    @Test func compararMarcaLoQueCambia() throws {
        let t = try Taller()
        let a = try t.pdf("a.pdf", [{ c in
            Taller.texto("El valor del contrato es de 450 pesos y vence en marzo", 72, 700)(c)
            Taller.texto("La segunda cláusula no cambia", 72, 680)(c)
        }])
        let b = try t.pdf("b.pdf", [{ c in
            Taller.texto("El valor del contrato es de 900 pesos y vence en abril", 72, 700)(c)
            Taller.texto("La segunda cláusula no cambia", 72, 680)(c)
        }])
        let c = try Comparar.comparar(a, b)
        #expect(c.diferencias.map(\.antes) == ["450", "marzo"] && c.diferencias.map(\.despues) == ["900", "abril"])
        #expect(c.quitado[0]?.count == 2)
        #expect(try Comparar.comparar(a, a).diferencias.isEmpty)
        #expect(PDFDocument(url: try Comparar.informe(a, b, c, en: nil).archivos[0])!.pageCount == 1)
    }

    @Test func cambiosEnTextosLargos() throws {
        let a = (0..<20000).map { "p\($0 % 3000)" }
        var b = a
        b[5000] = "nueva"
        b.remove(at: 15000)
        let r = try Comparar.cambios(a, b)
        #expect(r.count == 2 && r[0].0 == 5000..<5001)
    }

    @Test func traducirDejaCadaParrafoEnSuSitio() async throws {
        let t = try Taller()
        let a = try t.pdf("a.pdf", [{ c in
            Taller.texto("Annual report", 72, 720, 20, "Helvetica-Bold")(c)
            Taller.texto("The company sold more this year than the", 72, 680)(c)
            Taller.texto("year before, mostly in the north.", 72, 665)(c)
        }])
        var vistos: [String] = []
        let r = try await Traducir.traducir(a, en: nil, Progreso()) { textos in
            vistos = textos
            return ["Informe anual", "La empresa vendió más este año que el anterior, sobre todo en el norte del país."]
        }
        #expect(vistos == ["Annual report", "The company sold more this year than the year before, mostly in the north."])
        let d = PDFDocument(url: r.archivos[0])!, s = d.string!.replacingOccurrences(of: "\n", with: " ")
        #expect(s.contains("Informe anual") && s.contains("La empresa vendió más") && s.contains("norte del país.") && !s.contains("company"))
        let caja = d.findString("La empresa", withOptions: [])[0].bounds(for: d.page(at: 0)!)
        #expect(abs(caja.minX - 72) < 3 && caja.minY < 681 && caja.maxY > 681)
    }

    @Test func flujoEncadenaPasos() async throws {
        let t = try Taller(), a = try t.numerado("a", 2), b = try t.numerado("b", 1)
        let f = Flujograma(nombre: "Entrega", pasos: [Paso(.unir), Paso(.numerar), Paso(.proteger)])
        #expect(try JSONDecoder().decode(Flujograma.self, from: JSONEncoder().encode(f)) == f)
        // Un flujo guardado antes de que existiera una opción la recibe con su valor inicial.
        var viejo = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode([f])) as? [[String: Any]])
        var pasos = try #require(viejo[0]["pasos"] as? [[String: Any]]), o = try #require(pasos[0]["opciones"] as? [String: Any])
        #expect(o.removeValue(forKey: "idiomaDocumento") != nil)
        pasos[0]["opciones"] = o
        viejo[0]["pasos"] = pasos
        #expect(try Flujograma.leer(JSONSerialization.data(withJSONObject: viejo)) == [f])
        let r = try await Ejecutor.correr(f, [a, b], clave: "abc", en: nil)
        #expect(r.archivos.map(\.lastPathComponent) == ["a (Entrega).pdf"])
        let d = PDFDocument(url: r.archivos[0])!
        #expect(d.unlock(withPassword: "abc") && d.pageCount == 3)
    }

    /// Necesita Docling: DOCLING=/ruta/docling scripts/probar.sh --filter markdown
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DOCLING"] != nil)) func markdownConTildesEImagenes() async throws {
        Externo.docling.fijar(ProcessInfo.processInfo.environment["DOCLING"].map { URL(fileURLWithPath: $0) })
        defer { Externo.docling.fijar(nil) }
        let t = try Taller(), a = try EstructuraTests.mezcla(t)
        let r = try await Ejecutor.correr(.pdfAMarkdown, [a], Opciones(), en: nil).archivos[0], s = try String(contentsOf: r, encoding: .utf8)
        #expect(s.contains("Este renglón se queda"), "\(s)")
        let enlace = try #require(s.firstMatch(of: #/\]\(([^)]+)\)/#)).1.removingPercentEncoding!
        #expect(FileManager.default.fileExists(atPath: t.carpeta.appendingPathComponent(enlace).path), "\(enlace)")
        #expect(enlace.unicodeScalars.count == enlace.precomposedStringWithCanonicalMapping.unicodeScalars.count, "\(enlace)")
        // Un PDF sin imágenes no deja una carpeta vacía al lado.
        let solo = try Taller("soloTexto"), b = try solo.numerado("nota", 1)
        _ = try await Ejecutor.correr(.pdfAMarkdown, [b], Opciones(), en: nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: solo.carpeta.path).sorted() == ["nota.md", "nota.pdf"])
    }

    /// Necesita un modelo abierto en el equipo: RESUMIR=1 scripts/probar.sh --filter resumir
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RESUMIR"] != nil)) func resumirConModeloLocal() async throws {
        let t = try Taller(), frases = ["El contrato de arriendo empieza el 1 de febrero de 2027 y dura doce meses.", "El canon mensual es de 1.850.000 pesos y se paga los primeros cinco días.",
                                         "El arrendatario entrega un depósito de 3.700.000 pesos.", "Las reparaciones estructurales las paga el arrendador."]
        let a = try t.pdf("arriendo.pdf", [{ c in for (i, f) in frases.enumerated() { Taller.texto(f, 72, 700 - 20 * Double(i))(c) } }])
        for (idioma, palabra) in [(Idioma.es, "mensual"), (.en, "month")] {
            var o = Opciones()
            o.idiomaResumen = idioma
            let r = try await Ejecutor.correr(.resumir, [a], o, en: nil)
            print("RESUMEN:", r.texto ?? "")
            #expect(r.texto?.localizedCaseInsensitiveContains(palabra) == true)
            #expect(r.texto?.replacingOccurrences(of: ",", with: ".").contains("1.850.000") == true)
        }
    }

    @Test func lasCopiasDeLosResumenesSeBorran() throws {
        let t = try Taller(), fm = FileManager.default, app = t.carpeta.appendingPathComponent("com.jdheredian.entrehojas")
        try fm.createDirectory(at: app.appendingPathComponent("fsCachedData"), withIntermediateDirectories: true)
        for n in ["Cache.db", "Cache.db-wal", "fsCachedData/uno", "otra.txt"] { try Data("texto".utf8).write(to: app.appendingPathComponent(n)) }
        Resumir.borrarCopias(en: t.carpeta)
        #expect(try fm.contentsOfDirectory(atPath: app.path) == ["otra.txt"])
    }

    @Test func partirTextoNoPierdeNada() {
        let s = (0..<500).map { "Párrafo \($0) con algo de texto." }.joined(separator: "\n") + String(repeating: "x", count: 5000)
        let p = Resumir.partes(s, de: 1000)
        #expect(p.allSatisfy { $0.count <= 1001 })
        #expect(p.joined().filter { !$0.isWhitespace } == s.filter { !$0.isWhitespace })
    }

    @Test func variosArchivosSigueSiUnoFalla() async throws {
        let t = try Taller(), a = try t.numerado("a", 1), malo = try t.escribir("malo.pdf", Data("no soy un pdf, solo texto suelto".utf8))
        let r = try await Ejecutor.correr(.numerar, [malo, a], Opciones(), en: nil)
        #expect(r.archivos.count == 1 && r.avisos.contains { $0.contains("malo.pdf") })
    }
}
