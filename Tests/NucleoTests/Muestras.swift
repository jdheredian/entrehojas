import CoreText
import Foundation
import PDFKit
@testable import Nucleo

/// Una carpeta temporal por prueba, con PDF ficticios hechos ahí mismo. Con CONSERVAR=/ruta quedan ahí para verlos.
final class Taller {
    let carpeta: URL

    private let conservar = ProcessInfo.processInfo.environment["CONSERVAR"]

    init(_ prueba: String = #function) throws {
        let base = conservar.map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        carpeta = base.appendingPathComponent("entrehojas-\(prueba.prefix { $0 != "(" })-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
    }

    deinit { if conservar == nil { try? FileManager.default.removeItem(at: carpeta) } }

    func escribir(_ nombre: String, _ datos: Data) throws -> URL {
        let url = carpeta.appendingPathComponent(nombre)
        try datos.write(to: url)
        return url
    }

    /// Un PDF en Carta con lo que dibuje cada bloque.
    func pdf(_ nombre: String, _ paginas: [(CGContext) -> Void]) throws -> URL {
        let datos = NSMutableData()
        var caja = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: datos)!, mediaBox: &caja, nil)!
        for p in paginas {
            ctx.beginPage(mediaBox: &caja)
            p(ctx)
            ctx.endPage()
        }
        ctx.closePDF()
        return try escribir(nombre, datos as Data)
    }

    static func texto(_ s: String, _ x: Double, _ y: Double, _ tamano: Double = 12, _ fuente: String = "Helvetica", derecha: Bool = false) -> (CGContext) -> Void {
        { ctx in
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
                .init(kCTFontAttributeName as String): CTFontCreateWithName(fuente as CFString, tamano, nil),
            ]))
            ctx.textPosition = CGPoint(x: derecha ? x - CTLineGetTypographicBounds(l, nil, nil, nil) : x, y: y)
            CTLineDraw(l, ctx)
        }
    }

    /// Un PDF donde la página i dice "Página i de nombre".
    func numerado(_ nombre: String, _ n: Int) throws -> URL {
        try pdf("\(nombre).pdf", (1...n).map { i in { ctx in Taller.texto("Hoja \(i) de \(nombre)", 72, 700)(ctx) } })
    }

    /// Una foto con ruido, que pesa y no se deja comprimir sin pérdida.
    static func foto(_ w: Int, _ h: Int) -> CGImage {
        let ctx = Imagenes.lienzo(w, h)!
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        var semilla: UInt32 = 7
        for y in 0..<h {
            for x in 0..<w {
                semilla = semilla &* 1_664_525 &+ 1_013_904_223
                let r = Int(semilla >> 27), i = 4 * (y * w + x)
                p[i] = UInt8(min(255, 200 * x / w + r))
                p[i + 1] = UInt8(min(255, 200 * y / h + r))
                p[i + 2] = UInt8(min(255, 90 + r))
            }
        }
        return ctx.makeImage()!
    }
}

func textos(_ url: URL) -> [String] {
    guard let d = PDFDocument(url: url) else { return [] }
    return (0..<d.pageCount).map { d.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
}
