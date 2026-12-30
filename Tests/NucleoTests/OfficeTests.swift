import Foundation
import PDFKit
import Testing
@testable import Nucleo

/// Office a PDF. Las que convierten solo corren si LibreOffice está instalado.
@Suite struct OfficeTests {
    @Test func formaDeCadaCsv() {
        func f(_ s: String, _ c: String.Encoding = .utf8) -> String { ConExternos.formaCsv(s.data(using: c)!) }
        #expect(f("Código;Total\nA-01;450.000\n") == "59,34,76,1,1/2/2/2")
        #expect(f("Código;Total\r\nñ;1,5\r\n", .windowsCP1252) == "59,34,1,1,1/2/2/2")
        #expect(f("a,b,c\n\"x; y\",\"2;3\",4\n") == "44,34,76,1,1/2/2/2/3/2")
        #expect(f("a\tb\n1,5\t2\n", .utf16) == "9,34,65535,1,1/2/2/2")
        // La nota del final no tiene separador.
        #expect(f("a,b\n1,2\nFuente DANE\n") == "44,34,76,1,1/2/2/2")
        #expect(f("sola\n").hasSuffix("1,1/2"))
    }

    private func pasar(_ t: Taller, _ nombre: String, _ d: Data) async throws -> String {
        textos(try await Ejecutor.correr(.officeAPdf, [try t.escribir(nombre, d)], Opciones(), en: nil).archivos[0]).joined()
    }

    @Test(.enabled(if: Externo.libreOffice.ruta != nil)) func convierteYExplicaLasFallas() async throws {
        let t = try Taller()
        let csv = try await pasar(t, "Año 100% d'accord #1 (v1.2).csv", "Código;Total\nDiseño;450.000\nAño;1.491.000\n".data(using: .windowsCP1252)!)
        #expect(["Código", "Diseño", "450.000", "1.491.000"].allSatisfy(csv.contains) && !csv.contains(";"), "\(csv)")
        #expect(try await pasar(t, "nota.rtf", Data(#"{\rtf1\ansi Total \'f1}"#.utf8)).contains("Total ñ"))
        // LibreOffice agrega el nombre de la hoja y "Page 1" a lo que no trae encabezado.
        for (n, d) in [("gastos.csv", "Rubro;Total\nArriendo;5\n"), ("gastos.xls", "<html><body><table><tr><td>Arriendo</td></tr></table></body></html>")] {
            let r = try await pasar(t, n, Data(d.utf8))
            #expect(r.contains("Arriendo") && !r.contains("Page") && !r.contains("gastos") && !r.contains("Sheet"), "\(r)")
        }
        for (n, d) in [("vacio.docx", Data()), ("roto.docx", Data("PK\u{3}\u{4}no es un documento".utf8))] {
            await #expect(throws: ErrorPDF.self) { _ = try await pasar(t, n, d) }
        }
    }

    @Test(.enabled(if: Externo.libreOffice.ruta != nil)) func avisaDeLosCambiosSinAceptar() async throws {
        let t = try Taller(), autores = #"{\*\revtbl {Unknown;}{Ana;}}"#
        for (cuerpo, avisa) in [(#"Queda {\deleted\revauthdel1\revdttmdel1 borrado} fin"#, true), (#"Queda {\revised\revauth1\revdttm1 agregado} fin"#, true), ("Queda fin", false)] {
            let r = try await Ejecutor.correr(.officeAPdf, [try t.escribir("nota.rtf", Data("{\\rtf1\\ansi\(autores) \(cuerpo)}".utf8))], Opciones(), en: nil)
            #expect(r.avisos.count == (avisa ? 1 : 0), "\(cuerpo)")
        }
    }

    @Test(.enabled(if: Externo.libreOffice.ruta != nil)) func unaTablaAnchaQuedaEnUnaPagina() async throws {
        let t = try Taller()
        func tabla(_ columnas: Int, ajustar: Bool) async throws -> PDFDocument {
            let filas = (0..<5).map { f in (0..<columnas).map { "f\(f)c\($0) valor" }.joined(separator: ";") }.joined(separator: "\n")
            var o = Opciones()
            o.ajustarAncho = ajustar
            return try #require(PDFDocument(url: try await Ejecutor.correr(.officeAPdf, [try t.escribir("tabla.csv", Data(filas.utf8))], o, en: nil).archivos[0]))
        }
        let ancha = try await tabla(25, ajustar: true), partida = try await tabla(25, ajustar: false), angosta = try await tabla(3, ajustar: true)
        #expect(ancha.pageCount == 1 && ancha.string?.contains("f4c24") == true)
        #expect(partida.pageCount > 1)
        // Un texto largo en la última columna tampoco pasa a otra página.
        let larga = "a;b\n1;" + String(repeating: "palabra ", count: 30) + "fin"
        let r = try await Ejecutor.correr(.officeAPdf, [try t.escribir("larga.csv", Data(larga.utf8))], Opciones(), en: nil)
        #expect(PDFDocument(url: r.archivos[0])?.pageCount == 1)
        // La que ya cabe no cambia.
        let (a, b) = (ancha.page(at: 0)!.bounds(for: .cropBox), angosta.page(at: 0)!.bounds(for: .cropBox))
        #expect(a.width > a.height && b.width < b.height)
    }

    /// Sin la lista de letras, LibreOffice cambia todas por las que trae adentro.
    @Test(.enabled(if: Externo.libreOffice.ruta != nil)) func usaLasLetrasDelMac() async throws {
        let t = try Taller()
        for (pide, usa) in [("Georgia", "Georgia"), ("Letra Que No Existe", "HelveticaNeue"), ("Symbol", "OpenSymbol")] {
            let rtf = #"{\rtf1\ansi{\fonttbl{\f0 "# + pide + #";}}\f0 Hola}"#
            let r = try await Ejecutor.correr(.officeAPdf, [try t.escribir("\(pide).rtf", Data(rtf.utf8))], Opciones(), en: nil)
            #expect(try Data(contentsOf: r.archivos[0]).range(of: Data("+\(usa)".utf8)) != nil, "\(pide)")
        }
    }

    /// Convierte los documentos de una lista: OFFICE=lista.txt CONSERVAR=/ruta bash scripts/probar.sh --filter OfficeTests.
    @Test(arguments: (ProcessInfo.processInfo.environment["OFFICE"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? "").split(separator: "\n").map(String.init))
    func documentosReales(ruta: String) async throws {
        let t = try Taller(), u = URL(fileURLWithPath: ruta), r = try await Ejecutor.correr(.officeAPdf, [u], Opciones(), en: t.carpeta)
        print("\(u.lastPathComponent): \(PDFDocument(url: r.archivos[0])?.pageCount ?? 0) páginas. \(r.avisos.joined())")
    }
}
