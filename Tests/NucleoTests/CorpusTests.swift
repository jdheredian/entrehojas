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

    /// Voltea el orden de las páginas, une y divide. El texto, la imagen, los enlaces y el índice tienen que seguir a su página.
    @Test(arguments: archivos) func moverPaginas(url: URL) throws {
        guard let a = PDFDocument(url: url), !a.isLocked, a.pageCount <= 800 else { return }
        let n = url.lastPathComponent, t = try Taller("mover"), total = a.pageCount
        /// Lo que se ve y a dónde lleva cada página. `de` dice qué página del original quedó en cada lugar.
        func comparar(_ sale: URL, _ de: [Int], _ que: String) {
            guard let b = PDFDocument(url: sale), b.pageCount == de.count + (que == "unir" ? 1 : 0) else {
                Issue.record("\(n): \(que) no tiene las páginas que son")
                return
            }
            var lugar: [Int: Int] = [:]
            for (i, k) in de.enumerated() where lugar[k] == nil { lugar[k] = i }
            func llega(_ d: PDFDocument, _ x: PDFDestination?) -> Int? { x?.page.map { d.index(for: $0) }.flatMap { $0 < d.pageCount ? $0 : nil } }
            func destino(_ x: PDFAnnotation) -> PDFDestination? { (x.action as? PDFActionGoTo)?.destination ?? x.destination }
            for (i, k) in de.enumerated() {
                let p = a.page(at: k)!, q = b.page(at: i)!
                let v = p.bounds(for: .cropBox), w = q.bounds(for: .cropBox)
                // Las letras son las mismas, aunque PDFKit a veces lee en otro orden dos partes que están a la misma altura.
                #expect(p.string?.sorted() == q.string?.sorted() && p.rotation == q.rotation && abs(v.width - w.width) + abs(v.height - w.height) + abs(v.minX - w.minX) + abs(v.minY - w.minY) < 0.001, "\(n): \(que) cambia la página \(k + 1)")
                #expect(p.annotations.count == q.annotations.count, "\(n): \(que) cambia las anotaciones de la página \(k + 1)")
                for (x, y) in zip(p.annotations, q.annotations) {
                    #expect(llega(a, destino(x)).flatMap { lugar[$0] } == llega(b, destino(y)), "\(n): \(que) cambia un enlace de la página \(k + 1)")
                }
                if i < 4, let x = Imagenes.pagina(p, ppp: 50).flatMap({ DocPDF.pixeles($0, gris: true) }), let y = Imagenes.pagina(q, ppp: 50).flatMap({ DocPDF.pixeles($0, gris: true) }) {
                    let distintos = x.count == y.count ? zip(x, y).filter { abs(Int($0) - Int($1)) > 24 }.count : x.count
                    #expect(distintos <= x.count / 1000, "\(n): \(que) se ve distinta la página \(k + 1)")
                }
            }
            func titulos(_ d: PDFDocument, _ o: PDFOutline?) -> [(String, Int?)] {
                (0..<(o?.numberOfChildren ?? 0)).flatMap { i -> [(String, Int?)] in
                    let h = o!.child(at: i)!
                    return [(h.label ?? "", llega(d, h.destination ?? (h.action as? PDFActionGoTo)?.destination))] + titulos(d, h)
                }
            }
            let x = titulos(a, a.outlineRoot).compactMap { s, k in k.flatMap { lugar[$0] }.map { "\(s) \($0)" } }
            let y = titulos(b, b.outlineRoot).compactMap { s, k in k.map { "\(s) \($0)" } }
            if de.count < total {
                // Un título de una página que ya no está se conserva si tiene subtítulos, así que puede haber otros en medio.
                var faltan = x[...]
                for s in y where s == faltan.first { faltan.removeFirst() }
                #expect(faltan.isEmpty, "\(n): \(que) pierde o cambia de orden un título, \(faltan.first ?? "")")
            } else {
                #expect(y.prefix(x.count) == x[...], "\(n): \(que) cambia el índice, \(x.count) y \(y.count) títulos")
            }
        }
        let alReves = Array((0..<total).reversed())
        comparar(try Paginas.organizar(url, alReves.map { PaginaPuesta(indice: $0) }, en: t.carpeta).archivos[0], alReves, "organizar")
        let otro = try t.numerado("otro", 1), unido = try Paginas.unir([url, otro], en: t.carpeta, Progreso()).archivos[0]
        comparar(unido, Array(0..<total), "unir")
        if total > 1 {
            var o = Opciones()
            o.cadaTantas = (total + 1) / 2
            let partes = try Paginas.dividir(url, o, en: t.carpeta, Progreso()).archivos
            comparar(partes[0], Array(0..<o.cadaTantas), "dividir")
            comparar(partes[1], Array(o.cadaTantas..<total), "dividir")
            o.quitarCuales = .primera
            comparar(try Paginas.quitar(url, o, en: t.carpeta, Progreso()).archivos[0], Array(1..<total), "quitar")
        }
        // Un giro a la derecha y otro a la izquierda dejan el documento como estaba.
        var o = Opciones()
        let girado = try Paginas.girar(url, o, en: t.carpeta, Progreso()).archivos[0], d = PDFDocument(url: girado)!
        #expect((0..<total).allSatisfy { d.page(at: $0)!.rotation == (a.page(at: $0)!.rotation + 90) % 360 }, "\(n): girar no gira todas las páginas")
        o.giroPaginas = 270
        comparar(try Paginas.girar(girado, o, en: t.carpeta, Progreso()).archivos[0], Array(0..<total), "girar")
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
        let r = try Censurar.aplicar(url, try Censurar.buscar(palabra, en: url), en: t.carpeta)
        let despues = try await leer(r.archivos[0])
        func veces(_ x: String) -> Int { x.lowercased().components(separatedBy: palabra.lowercased()).count - 1 }
        #expect(veces(despues) == 0, "\(n): \"\(palabra)\" quedó \(veces(despues)) de \(veces(antes)) veces")
        // Lo demás se queda: se pierde como mucho lo censurado y sus vecinas pegadas.
        let a = antes.filter { !$0.isWhitespace }.count, d = despues.filter { !$0.isWhitespace }.count
        let comoImagen = r.avisos.contains { $0.contains("como imagen") }
        if comoImagen { print("IMAGEN: \(n): \(r.avisos.last!)") }
        #expect(comoImagen || a - d <= veces(antes) * (palabra.count + 3) + a / 100, "\(n): se perdieron \(a - d) letras de \(a) al censurar \(veces(antes)) veces \"\(palabra)\"")
    }

    /// Busca frases que otro programa ve en las primeras páginas. Las tiene que encontrar y no pueden quedar después de censurarlas.
    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/pdftotext")), arguments: archivos)
    func censurarFrases(url: URL) async throws {
        guard let doc = PDFDocument(url: url), !doc.isLocked, !doc.isEncrypted, doc.pageCount <= 40 else { return }
        let n = url.lastPathComponent, t = try Taller("frases")
        func leer(_ u: URL) async throws -> String { try await Externo.correr(URL(fileURLWithPath: "/opt/homebrew/bin/pdftotext"), ["-raw", "-l", "3", u.path, "-"]) }
        func junto(_ s: String) -> String { TextoDePagina.llano(s.precomposedStringWithCompatibilityMapping).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let antes = try await leer(url)
        // Parejas de palabras del mismo renglón, repartidas por el texto.
        let todas = antes.split(separator: "\n").flatMap { r -> [String] in
            let p = r.split(separator: " ").map(String.init)
            return zip(p, p.dropFirst()).filter { a, b in [a, b].allSatisfy { x in x.count >= 4 && x.allSatisfy { $0.isLetter && $0.isASCII } } }.map { "\($0) \($1)" }
        }
        let frases = Set(stride(from: 0, to: todas.count, by: max(1, todas.count / 6)).map { todas[$0] })
        guard !frases.isEmpty else { return }
        var zonas: [Int: [CGRect]] = [:]
        for f in frases {
            let z = try Censurar.buscar(f, en: url)
            #expect(!z.isEmpty, "\(n): no encuentra \"\(f)\"")
            zonas.merge(z) { $0 + $1 }
        }
        guard !zonas.isEmpty else { return }
        let r = try Censurar.aplicar(url, zonas, en: t.carpeta), despues = junto(try await leer(r.archivos[0]))
        for f in frases { #expect(!despues.contains(junto(f)), "\(n): quedó \"\(f)\"") }
        print("FRASES", frases.count, n)
    }
}
