import Foundation
import PDFKit
import Testing
@testable import Nucleo

/// Office a PDF. Las que convierten solo corren si LibreOffice está instalado.
@Suite struct OfficeTests {
    @Test func formaDeCadaCsv() {
        func f(_ s: String, _ c: String.Encoding = .utf8) -> String { String(ConExternos.filtroCsv(s.data(using: c)!).dropFirst("Text - txt - csv (StarCalc):".count)) }
        #expect(f("Código;Total\nA-01;450.000\n") == "59,34,76,1,1/2/2/2")
        #expect(f("Código;Total\r\nñ;1,5\r\n", .windowsCP1252) == "59,34,1,1,1/2/2/2")
        #expect(f("a,b,c\n\"x; y\",\"2;3\",4\n") == "44,34,76,1,1/2/2/2/3/2")
        #expect(f("a\tb\n1,5\t2\n", .utf16) == "9,34,65535,1,1/2/2/2")
        // La nota del final no tiene separador.
        #expect(f("a,b\n1,2\nFuente DANE\n") == "44,34,76,1,1/2/2/2")
        #expect(f("sola\n") .hasSuffix("1,1/2"))
    }

    private func pasar(_ t: Taller, _ nombre: String, _ d: Data) async throws -> String {
        textos(try await Ejecutor.correr(.officeAPdf, [try t.escribir(nombre, d)], Opciones(), en: nil).archivos[0]).joined()
    }

    @Test(.enabled(if: Externo.libreOffice.ruta != nil)) func convierteYExplicaLasFallas() async throws {
        let t = try Taller()
        let csv = try await pasar(t, "Año 100% d'accord #1 (v1.2).csv", "Código;Total\nDiseño;450.000\nAño;1.491.000\n".data(using: .windowsCP1252)!)
        #expect(["Código", "Diseño", "450.000", "1.491.000"].allSatisfy(csv.contains) && !csv.contains(";"), "\(csv)")
        #expect(try await pasar(t, "nota.rtf", Data(#"{\rtf1\ansi Total \'f1}"#.utf8)).contains("Total ñ"))
        for (n, d) in [("vacio.docx", Data()), ("roto.docx", Data("PK\u{3}\u{4}no es un documento".utf8))] {
            await #expect(throws: ErrorPDF.self) { _ = try await pasar(t, n, d) }
        }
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
        print("\(u.lastPathComponent): \(PDFDocument(url: r.archivos[0])?.pageCount ?? 0) páginas")
    }
}
