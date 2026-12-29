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
}
