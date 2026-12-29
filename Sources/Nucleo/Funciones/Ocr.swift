import CoreText
import Foundation
import PDFKit
import Vision

public enum Ocr {
    struct Renglon: Sendable {
        var texto: String
        /// De 0 a 1 sobre la página, con el origen abajo a la izquierda.
        var caja: CGRect
        var confianza: Double
    }

    /// Qué parte de la imagen es casi blanca. En un documento escaneado es casi toda y en una foto, poca.
    static func papel(_ img: CGImage) -> Double {
        guard let c = Imagenes.lienzo(200, 200, gris: true) else { return 1 }
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        c.draw(img, in: CGRect(x: 0, y: 0, width: 200, height: 200))
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return 1 }
        let blancos = (0..<200).reduce(0) { n, y in n + (0..<200).filter { p[y * c.bytesPerRow + $0] >= 235 }.count }
        return Double(blancos) / 40000
    }

    static func leer(_ img: CGImage, _ idioma: Idioma) throws -> [Renglon] {
        let pedido = VNRecognizeTextRequest()
        pedido.recognitionLevel = .accurate
        pedido.usesLanguageCorrection = true
        pedido.recognitionLanguages = idioma.paraLeer
        try VNImageRequestHandler(cgImage: img).perform([pedido])
        return (pedido.results ?? []).compactMap { r in
            r.topCandidates(1).first.map { Renglon(texto: $0.string, caja: r.boundingBox, confianza: Double($0.confidence)) }
        }
    }

    static func reconocer(_ url: URL, _ o: Opciones, en carpeta: URL?, _ progreso: Progreso) throws -> Resultado {
        let vista = try Archivos.abrir(url), doc = try Archivos.abrirEstructura(url), paginas = doc.paginas()
        guard paginas.count == vista.pageCount else { throw ErrorPDF("El PDF está dañado. Usa primero Reparar.") }
        var elegidas: [Int] = [], renglones: [[Renglon]] = [], sinTexto: [Int] = []
        for i in 0..<vista.pageCount {
            try progreso.paso(i, de: vista.pageCount)
            let pagina = vista.page(at: i)!
            let letras = pagina.string?.filter { !$0.isWhitespace }.count ?? 0
            guard o.ocrEnTodas || letras < 10 else { continue }
            try autoreleasepool {
                guard let img = Imagenes.pagina(pagina, ppp: 300) ?? Imagenes.pagina(pagina, ppp: 100) else { throw ErrorPDF("No se pudo dibujar la página \(i + 1).") }
                let r = try leer(img, o.idiomaDocumento)
                if r.isEmpty { sinTexto.append(i + 1) }
                elegidas.append(paginas[i])
                renglones.append(r)
            }
        }
        guard !elegidas.isEmpty else { throw ErrorPDF("Todas las páginas ya tienen texto que se puede seleccionar.") }
        try doc.superponer(en: elegidas) { ctx, t, k in
            ctx.setTextDrawingMode(.invisible)
            for r in renglones[k] {
                let alto = r.caja.height * t.height, ancho = r.caja.width * t.width
                let l = Marcas.linea(r.texto, CTFontCreateWithName("Helvetica" as CFString, max(1, alto * 0.8), nil), CGColor(gray: 0, alpha: 1))
                let medido = CTLineGetTypographicBounds(l, nil, nil, nil)
                guard medido > 0 else { continue }
                // El texto invisible se estira para que cada palabra quede sobre su imagen.
                ctx.saveGState()
                ctx.translateBy(x: r.caja.minX * t.width, y: r.caja.minY * t.height + alto * 0.2)
                ctx.scaleBy(x: ancho / medido, y: 1)
                ctx.textPosition = .zero
                CTLineDraw(l, ctx)
                ctx.restoreGState()
            }
        }
        let salida = Archivos.salida(para: url, sufijo: Funcion.ocr.sufijo, en: carpeta)
        try Archivos.guardar(doc.escribir(), en: salida)
        let avisos = sinTexto.isEmpty ? [] : [tr("No se encontró texto en estas páginas: \(sinTexto.map(String.init).joined(separator: ", ")).")]
        return Resultado(archivos: [salida], avisos: avisos)
    }
}
