import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

public enum Imagenes {
    // MARK: Imágenes a PDF

    static func aPdf(_ urls: [URL], _ o: Opciones, en carpeta: URL?, _ progreso: Progreso) throws -> Resultado {
        let datos = NSMutableData()
        guard let consumidor = CGDataConsumer(data: datos), let ctx = CGContext(consumer: consumidor, mediaBox: nil, nil) else {
            throw ErrorPDF("No se pudo preparar el PDF.")
        }
        for (i, url) in urls.enumerated() {
            try progreso.paso(i, de: urls.count)
            guard let fuente = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(fuente) > 0 else {
                throw ErrorPDF("No se pudo leer la imagen \(url.lastPathComponent).")
            }
            // Un TIFF puede traer varias páginas.
            for k in 0..<CGImageSourceGetCount(fuente) {
                guard let (img, ppp) = leer(fuente, k) else { throw ErrorPDF("No se pudo leer la imagen \(url.lastPathComponent).") }
                var hoja = CGSize(width: Double(img.width) * 72 / ppp + 2 * o.margenHoja, height: Double(img.height) * 72 / ppp + 2 * o.margenHoja)
                if o.hoja != .comoImagen {
                    hoja = o.hoja == .carta ? CGSize(width: 612, height: 792) : CGSize(width: 595.28, height: 841.89)
                    if img.width > img.height { hoja = CGSize(width: hoja.height, height: hoja.width) }
                }
                let hueco = CGRect(origin: .zero, size: hoja).insetBy(dx: o.margenHoja, dy: o.margenHoja)
                let escala = min(hueco.width / Double(img.width), hueco.height / Double(img.height))
                let t = CGSize(width: Double(img.width) * escala, height: Double(img.height) * escala)
                var caja = CGRect(origin: .zero, size: hoja)
                ctx.beginPage(mediaBox: &caja)
                ctx.draw(img, in: CGRect(x: hueco.midX - t.width / 2, y: hueco.midY - t.height / 2, width: t.width, height: t.height))
                ctx.endPage()
            }
        }
        ctx.closePDF()
        let salida = Archivos.salida(para: urls[0], sufijo: urls.count > 1 ? tr("\(urls.count) imágenes") : "", en: carpeta)
        try Archivos.guardar(datos as Data, en: salida)
        return Resultado(archivos: [salida])
    }

    /// Lee una imagen ya derecha, aunque la cámara la haya guardado girada, con sus puntos por pulgada.
    private static func leer(_ fuente: CGImageSource, _ k: Int) -> (CGImage, Double)? {
        let p = CGImageSourceCopyPropertiesAtIndex(fuente, k, nil) as? [CFString: Any] ?? [:]
        let ppp = (p[kCGImagePropertyDPIWidth] as? Double).flatMap { $0 >= 36 ? $0 : nil } ?? 72
        guard (p[kCGImagePropertyOrientation] as? Int ?? 1) != 1 else {
            return CGImageSourceCreateImageAtIndex(fuente, k, nil).map { ($0, ppp) }
        }
        let lado = max(p[kCGImagePropertyPixelWidth] as? Int ?? 0, p[kCGImagePropertyPixelHeight] as? Int ?? 0)
        return CGImageSourceCreateThumbnailAtIndex(fuente, k, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: lado,
        ] as CFDictionary).map { ($0, ppp) }
    }

    // MARK: PDF a imágenes

    static func dePdf(_ url: URL, _ o: Opciones, en carpeta: URL?, _ progreso: Progreso) throws -> Resultado {
        let base = url.deletingPathExtension().lastPathComponent
        let dentro = Archivos.libre(carpeta ?? url.deletingLastPathComponent(), tr("\(base) (imágenes)"), "")
        var archivos: [URL] = []
        func guardar(_ datos: Data, _ nombre: String, _ ext: String) throws {
            if archivos.isEmpty { try FileManager.default.createDirectory(at: dentro, withIntermediateDirectories: true) }
            let salida = Archivos.libre(dentro, nombre, ext)
            try Archivos.guardar(datos, en: salida)
            archivos.append(salida)
        }
        if o.soloImagenesDentro {
            let doc = try Archivos.abrirEstructura(url)
            let nums = doc.numeros.filter { doc.resolver(doc.obtener($0).comoFlujo?.dic["Subtype"]).comoNombre == "Image" }
            // Las máscaras de transparencia son imágenes auxiliares, no fotos del documento.
            let mascaras = Set(nums.compactMap { doc.obtener($0).diccionario?["SMask"]?.referencia ?? doc.obtener($0).diccionario?["Mask"]?.referencia })
            for (i, n) in nums.filter({ !mascaras.contains($0) }).enumerated() {
                try progreso.paso(i, de: nums.count)
                guard case .flujo(let f) = doc.obtener(n) else { continue }
                let (crudo, filtro) = doc.descomprimir(f)
                if filtro == "DCTDecode" {
                    try guardar(crudo, tr("\(base) imagen \(i + 1)"), "jpg")
                } else if let img = doc.imagen(f), let png = codificar(img, .png) {
                    try guardar(png, tr("\(base) imagen \(i + 1)"), "png")
                }
            }
            guard !archivos.isEmpty else { throw ErrorPDF("\(url.lastPathComponent) no tiene imágenes adentro.") }
            return Resultado(archivos: archivos)
        }
        let doc = try Archivos.abrir(url), cifras = String(doc.pageCount).count
        for i in 0..<doc.pageCount {
            try progreso.paso(i, de: doc.pageCount)
            try autoreleasepool {
                guard let img = pagina(doc.page(at: i)!, ppp: Double(o.puntosPorPulgada)),
                      let datos = codificar(img, o.formatoImagen == .jpg ? .jpeg : .png, calidad: 0.9) else {
                    throw ErrorPDF("No se pudo dibujar la página \(i + 1).")
                }
                try guardar(datos, tr("\(base) pág. \(String(format: "%0\(cifras)d", i + 1))"), o.formatoImagen.rawValue)
            }
        }
        return Resultado(archivos: archivos)
    }

    /// Dibuja una página como se ve, sobre fondo blanco.
    public static func pagina(_ p: PDFPage, ppp: Double) -> CGImage? {
        let caja = p.bounds(for: .cropBox), escala = ppp / 72
        let t = p.rotation % 180 == 0 ? caja.size : CGSize(width: caja.height, height: caja.width)
        let w = max(1, Int((t.width * escala).rounded())), h = max(1, Int((t.height * escala).rounded()))
        guard w < 30000, h < 30000, let ctx = lienzo(w, h) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: escala, y: escala)
        p.draw(with: .cropBox, to: ctx)
        return ctx.makeImage()
    }

    static func abrir(_ d: Data) -> CGImage? {
        CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    static func lienzo(_ w: Int, _ h: Int, gris: Bool = false) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: gris ? w : w * 4,
                  space: gris ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: gris ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    static func codificar(_ img: CGImage, _ tipo: UTType, calidad: Double = 1) -> Data? {
        let datos = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(datos, tipo.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: calidad] as CFDictionary)
        return CGImageDestinationFinalize(d) ? datos as Data : nil
    }
}

// MARK: - Imágenes dentro de un PDF

extension DocPDF {
    /// Decodifica una imagen de cualquier filtro o espacio de color.
    ///
    /// Se arma un PDF de una página con solo esa imagen y lo dibuja el sistema, que ya sabe leer todos
    /// los formatos que el PDF permite. La transparencia se deja por fuera.
    func imagen(_ f: Flujo, ancho: Int? = nil, alto: Int? = nil, gris: Bool = false) -> CGImage? {
        guard let w = resolver(f.dic["Width"]).comoEntero, let h = resolver(f.dic["Height"]).comoEntero, w > 0, h > 0 else { return nil }
        let (tw, th) = (ancho ?? w, alto ?? h)
        guard tw * th < 400_000_000 else { return nil }
        var sola = f
        for k in ["SMask", "Mask", "OC", "Metadata", "Alternates", "StructParent", "SMaskInData"] { sola.dic[k] = nil }
        let mini = DocPDF()
        var mapa: [Int: Int] = [:]
        let img = mini.agregar(mini.importar(.flujo(sola), de: self, mapa: &mapa))
        let contenido = mini.agregar(.flujo(Flujo(dic: [:], datos: Data("0 g \(w) 0 0 \(h) 0 0 cm /I Do".utf8))))
        let pagina = mini.agregar(.dic([
            "Type": .nombre("Page"), "Parent": .ref(2), "MediaBox": .rect(CGRect(x: 0, y: 0, width: w, height: h)),
            "Contents": .ref(contenido), "Resources": .dic(["XObject": .dic(["I": .ref(img)])]),
        ]))
        mini.cambiar(2, .dic(["Type": .nombre("Pages"), "Kids": .arreglo([.ref(pagina)]), "Count": .entero(1)]))
        guard let proveedor = CGDataProvider(data: mini.escribir(compacto: false) as CFData), let pdf = CGPDFDocument(proveedor),
              let hoja = pdf.page(at: 1), let ctx = Imagenes.lienzo(tw, th, gris: gris) else { return nil }
        ctx.setFillColor(gris ? CGColor(gray: 1, alpha: 1) : .white)
        ctx.fill(CGRect(x: 0, y: 0, width: tw, height: th))
        ctx.interpolationQuality = tw == w ? .none : .high
        ctx.scaleBy(x: Double(tw) / Double(w), y: Double(th) / Double(h))
        ctx.drawPDFPage(hoja)
        return ctx.makeImage()
    }

    /// Los bytes de una imagen en escala de grises o en RGB, sin el relleno de cada fila.
    static func pixeles(_ img: CGImage, gris: Bool) -> Data? {
        guard let ctx = Imagenes.lienzo(img.width, img.height, gris: gris) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        guard let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let n = img.width * img.height
        if gris { return Data(bytes: base, count: n) }
        var r = [UInt8](repeating: 0, count: n * 3)
        for i in 0..<n {
            r[3 * i] = base[4 * i]
            r[3 * i + 1] = base[4 * i + 1]
            r[3 * i + 2] = base[4 * i + 2]
        }
        return Data(r)
    }
}
