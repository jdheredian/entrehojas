import AppKit
import CoreText
import Foundation

enum Marcas {
    static func linea(_ s: String, _ fuente: CTFont, _ color: CGColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            .init(kCTFontAttributeName as String): fuente, .init(kCTForegroundColorAttributeName as String): color,
        ]))
    }

    static func numerar(_ url: URL, _ o: Opciones, en carpeta: URL?) throws -> Resultado {
        let doc = try Archivos.abrirEstructura(url), todas = doc.paginas()
        let desde = max(1, o.desdePagina)
        guard desde <= todas.count else { throw ErrorPDF("El PDF tiene \(todas.count) páginas y la numeración empieza en la \(desde).") }
        let paginas = Array(todas[(desde - 1)...]), total = o.primerNumero + paginas.count - 1
        let fuente = CTFontCreateWithName("Helvetica" as CFString, o.tamanoNumero, nil)
        try doc.superponer(en: paginas) { ctx, t, i in
            let n = o.primerNumero + i
            let s = switch o.formatoNumero {
            case .solo: "\(n)"
            case .deTotal: tr("\(String(n)) de \(String(total))")
            case .pagina: tr("Página \(String(n))")
            case .paginaDeTotal: tr("Página \(String(n)) de \(String(total))")
            }
            let l = linea(s, fuente, CGColor(gray: 0, alpha: 1))
            let ancho = CTLineGetTypographicBounds(l, nil, nil, nil), margen = 36.0
            let x = switch o.lugar {
            case .arribaIzquierda, .abajoIzquierda: margen
            case .arribaCentro, .abajoCentro: (t.width - ancho) / 2
            case .arribaDerecha, .abajoDerecha: t.width - margen - ancho
            }
            let y = switch o.lugar {
            case .arribaIzquierda, .arribaCentro, .arribaDerecha: t.height - 24 - o.tamanoNumero * 0.72
            default: 24.0
            }
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(l, ctx)
        }
        let salida = Archivos.salida(para: url, sufijo: Funcion.numerar.sufijo, en: carpeta)
        try Archivos.guardar(doc.escribir(), en: salida)
        return Resultado(archivos: [salida])
    }

    static func marcaDeAgua(_ url: URL, _ o: Opciones, en carpeta: URL?) throws -> Resultado {
        let doc = try Archivos.abrirEstructura(url)
        var imagen: CGImage?, l: CTLine?, tamano: CGSize
        if let ruta = o.imagenMarca {
            guard let fuente = CGImageSourceCreateWithURL(ruta as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(fuente, 0, nil) else {
                throw ErrorPDF("No se pudo leer la imagen \(ruta.lastPathComponent).")
            }
            imagen = img
            // El tamaño escogido es el alto de la marca en puntos.
            tamano = CGSize(width: o.tamanoMarca * Double(img.width) / Double(img.height), height: o.tamanoMarca)
        } else {
            guard !o.textoMarca.trimmingCharacters(in: .whitespaces).isEmpty else { throw ErrorPDF("Escribe el texto de la marca de agua.") }
            let f = CTFontCreateWithName("Helvetica-Bold" as CFString, o.tamanoMarca, nil)
            l = linea(o.textoMarca, f, CGColor(gray: 0.35, alpha: 1))
            tamano = CGSize(width: CTLineGetTypographicBounds(l!, nil, nil, nil), height: o.tamanoMarca * 0.72)
        }
        try doc.superponer(en: doc.paginas(), debajo: o.marcaDebajo) { ctx, t, _ in
            ctx.setAlpha(o.opacidad)
            let a = o.giroMarca * .pi / 180
            // Una marca más ancha que la página se encoge hasta que quepa girada.
            let ancho = abs(tamano.width * cos(a)) + abs(tamano.height * sin(a)), alto = abs(tamano.width * sin(a)) + abs(tamano.height * cos(a))
            let escala = min(1, 0.95 * t.width / ancho, 0.95 * t.height / alto)
            func poner(_ x: Double, _ y: Double) {
                ctx.saveGState()
                ctx.translateBy(x: x, y: y)
                ctx.rotate(by: a)
                ctx.scaleBy(x: escala, y: escala)
                if let imagen {
                    ctx.draw(imagen, in: CGRect(x: -tamano.width / 2, y: -tamano.height / 2, width: tamano.width, height: tamano.height))
                } else if let l {
                    ctx.textPosition = CGPoint(x: -tamano.width / 2, y: -tamano.height / 2)
                    CTLineDraw(l, ctx)
                }
                ctx.restoreGState()
            }
            guard o.mosaico else { return poner(t.width / 2, t.height / 2) }
            let dx = ancho * escala + 40, dy = alto * escala + 40
            for y in stride(from: dy / 2, to: t.height + dy / 2, by: dy) {
                for x in stride(from: dx / 2, to: t.width + dx / 2, by: dx) { poner(x, y) }
            }
        }
        let salida = Archivos.salida(para: url, sufijo: Funcion.marcaDeAgua.sufijo, en: carpeta)
        try Archivos.guardar(doc.escribir(), en: salida)
        return Resultado(archivos: [salida])
    }
}
