import CoreGraphics
import Foundation
import PDFKit

/// Algo que se dibuja encima de una página: un resaltado, una línea, una forma o una imagen.
public struct Figura: Sendable {
    public enum Clase: Sendable, Equatable {
        case resaltado([CGRect])
        /// Dos puntos hacen una línea y más puntos un trazo a mano.
        case trazo([CGPoint])
        case rectangulo(CGRect), ovalo(CGRect)
        case imagen(URL, CGRect)
    }

    public var pagina: Int
    /// En las coordenadas internas de la página.
    public var clase: Clase
    /// Rojo, verde y azul, de 0 a 1.
    public var color: [Double]
    public var grosor: Double
    public var rellena: Bool

    public init(pagina: Int, clase: Clase, color: [Double] = [0, 0, 0], grosor: Double = 1.5, rellena: Bool = false) {
        self.pagina = pagina
        self.clase = clase
        self.color = color
        self.grosor = grosor
        self.rellena = rellena
    }

    /// Los renglones que hay dentro de una zona, para que el resaltado siga el texto. Donde no hay texto se resalta la zona.
    public static func renglones(en zona: CGRect, de pagina: PDFPage) -> [CGRect] {
        let r = (pagina.selection(for: zona)?.selectionsByLine() ?? []).filter { !($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { $0.bounds(for: pagina) }.filter { $0.width > 1 && $0.height > 1 }
        return r.isEmpty ? [zona] : r
    }

    /// Dibuja en la página como se ve. `aVista` pasa de las coordenadas internas a esas.
    func dibujar(_ ctx: CGContext, _ aVista: CGAffineTransform) throws {
        let c = CGColor(srgbRed: color[0], green: color[1], blue: color[2], alpha: 1)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(c)
        ctx.setFillColor(c)
        ctx.setLineWidth(grosor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch clase {
        case .resaltado(let rects):
            // Oscurece lo que hay debajo en vez de taparlo, como un resaltador sobre el papel.
            ctx.setBlendMode(.multiply)
            ctx.fill(rects.map { $0.applying(aVista) })
        case .trazo(let puntos):
            ctx.addPath(Self.camino(puntos.map { $0.applying(aVista) }))
            ctx.strokePath()
        case .rectangulo(let r):
            if rellena { ctx.fill(r.applying(aVista)) } else { ctx.stroke(r.applying(aVista)) }
        case .ovalo(let r):
            if rellena { ctx.fillEllipse(in: r.applying(aVista)) } else { ctx.strokeEllipse(in: r.applying(aVista)) }
        case .imagen(let url, let zona):
            guard let f = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(f, 0, nil) else {
                throw ErrorPDF("No se pudo leer la imagen \(url.lastPathComponent).")
            }
            let r = zona.applying(aVista), e = min(r.width / Double(img.width), r.height / Double(img.height))
            let w = Double(img.width) * e, h = Double(img.height) * e
            ctx.draw(img, in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h))
        }
    }

    /// Une los puntos con curvas que pasan por la mitad de cada tramo, para que un trazo a mano no muestre esquinas.
    public static func camino(_ p: [CGPoint]) -> CGPath {
        let c = CGMutablePath()
        guard let primero = p.first else { return c }
        c.move(to: primero)
        for i in 1..<max(1, p.count) where p.count > 2 {
            c.addQuadCurve(to: CGPoint(x: (p[i - 1].x + p[i].x) / 2, y: (p[i - 1].y + p[i].y) / 2), control: p[i - 1])
        }
        c.addLine(to: p.last!)
        return c
    }
}
