import Foundation
import PDFKit
import Testing
@testable import Nucleo

/// Prueba con los PDF de una carpeta: CORPUS=/ruta swift test. Sin esa variable no corre.
@Suite struct CorpusTests {
    static let archivos: [URL] = {
        guard let ruta = ProcessInfo.processInfo.environment["CORPUS"] else { return [] }
        return (try? String(contentsOfFile: ruta, encoding: .utf8))?.split(separator: "\n").map { URL(fileURLWithPath: String($0)) } ?? []
    }()

    @Test(arguments: archivos) func reescribirYSuperponer(url: URL) throws {
        guard let original = PDFDocument(url: url), !original.isLocked, !original.isEncrypted else { return }
        let doc = try DocPDF(Data(contentsOf: url)), n = url.lastPathComponent
        #expect(doc.paginas().count == original.pageCount, "\(n): páginas")
        #expect(!doc.reconstruido, "\(n): se reconstruyó sin estar dañado")
        // Pasa todas las instrucciones por el intérprete sin cambiar nada, y se tienen que ver igual.
        let pocas = Array(doc.paginas().prefix(4))
        for p in pocas { doc.reemplazarContenido(p, Contenido.escribir(Recorrido(doc).recorrerPagina(p))) }
        guard let nuevo = PDFDocument(data: doc.escribir()) else {
            Issue.record("\(n): no abre")
            return
        }
        for i in pocas.indices {
            guard let a = Imagenes.pagina(original.page(at: i)!, ppp: 50), let b = Imagenes.pagina(nuevo.page(at: i)!, ppp: 50),
                  let x = DocPDF.pixeles(a, gris: true), let y = DocPDF.pixeles(b, gris: true) else { continue }
            let distintos = x.count == y.count ? zip(x, y).filter { abs(Int($0) - Int($1)) > 24 }.count : x.count
            #expect(distintos <= x.count / 1000, "\(n) pág. \(i + 1): cambian \(distintos) puntos de \(x.count)")
        }
        // Los renglones que lee el intérprete tienen que caer sobre el texto que ve PDFKit.
        if let p = original.page(at: 0), let s = p.string, s.count > 200 {
            let leido = LectorDeRenglones(try DocPDF(Data(contentsOf: url))).leer(doc.paginas()[0], p).map(\.texto).joined().filter { !$0.isWhitespace }.count
            let total = s.filter { !$0.isWhitespace }.count
            #expect(Double(leido) > 0.85 * Double(total), "\(n): el intérprete ubica \(leido) de \(total) letras")
        }
    }

    /// Censura una palabra en todo el documento y la busca después con otro programa.
    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/pdftotext")), arguments: archivos)
    func censurarUnaPalabra(url: URL) async throws {
        guard let doc = PDFDocument(url: url), !doc.isLocked, !doc.isEncrypted, doc.pageCount <= 60, let s = doc.page(at: 0)?.string else { return }
        let n = url.lastPathComponent, t = try Taller("censura-\(n)")
        func leer(_ u: URL) async throws -> String { try await Externo.correr(URL(fileURLWithPath: "/opt/homebrew/bin/pdftotext"), ["-raw", u.path, "-"]) }
        let antes = try await leer(url)
        let palabras = s.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 6 && $0.allSatisfy(\.isASCII) && antes.contains($0) }
        guard let palabra = palabras.max(by: { $0.count < $1.count }) else { return }
        let r = try Censurar.aplicar(url, Censurar.buscar(palabra, en: doc), en: t.carpeta)
        let despues = try await leer(r.archivos[0])
        func veces(_ x: String) -> Int { x.lowercased().components(separatedBy: palabra.lowercased()).count - 1 }
        #expect(veces(despues) == 0, "\(n): \"\(palabra)\" quedó \(veces(despues)) de \(veces(antes)) veces")
        // Lo demás se queda: se pierde como mucho lo censurado y sus vecinas pegadas.
        let a = antes.filter { !$0.isWhitespace }.count, d = despues.filter { !$0.isWhitespace }.count
        let comoImagen = r.avisos.count > 1
        if comoImagen { print("IMAGEN: \(n): \(r.avisos[1])") }
        #expect(comoImagen || a - d <= veces(antes) * (palabra.count + 3) + a / 100, "\(n): se perdieron \(a - d) letras de \(a) al censurar \(veces(antes)) veces \"\(palabra)\"")
    }
}
