import AppKit
import Nucleo
import PDFKit
import SwiftUI

/// Abre un PDF para mostrarlo. Se lee aparte porque uno que está en iCloud puede tardar en bajar, y mientras tanto la ventana
/// tiene que responder.
@MainActor func abrirAparte(_ url: URL) async throws -> PDFDocument {
    let datos = try await Task.detached { try Archivos.leer(url) }.value
    return try Archivos.documento(datos, de: url)
}

/// Lo que va en el sitio de la página mientras se lee. Menos de un segundo no dice nada, y después cuenta los segundos.
struct Espera: View {
    let texto: (Int) -> String
    @State private var inicio = Date()

    var body: some View {
        TimelineView(.periodic(from: inicio, by: 1)) { c in
            let s = Int(c.date.timeIntervalSince(inicio))
            Text(s >= 1 ? texto(s) : "").monospacedDigit().foregroundStyle(Estilo.suave).padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    init(_ texto: @escaping (Int) -> String) { self.texto = texto }
    init(leyendo url: URL?) { self.init { tr("Leyendo \(url?.lastPathComponent ?? ""), \($0) s") } }
}

/// Una zona marcada sobre una página, en sus coordenadas internas.
struct Marca: Equatable {
    enum Clase { case censura, censuraDeTexto, zona, fuera, renglon, quitado, agregado }
    var pagina: Int
    var rect: CGRect
    var clase: Clase
}

/// Muestra un PDF y deja marcar zonas o tocar un punto. Las marcas nunca se guardan en el archivo.
struct LienzoPDF: NSViewRepresentable {
    /// En `zona` un clic sin arrastrar también cuenta como tocar un punto.
    enum Modo { case leer, zona, punto, linea, lapiz }

    let documento: PDFDocument
    var marcas: [Marca] = []
    var modo = Modo.leer
    var irA: Int?
    /// Muestra la página completa en vez de usar todo el ancho.
    var paginaEntera = false
    var alMarcar: (Int, CGRect) -> Void = { _, _ in }
    var alTocar: (Int, CGPoint) -> Void = { _, _ in }
    /// Los dos extremos de una línea o todos los puntos de un trazo a mano.
    var alTrazar: (Int, [CGPoint]) -> Void = { _, _ in }

    final class Memoria {
        var puestas: [(PDFPage, PDFAnnotation)] = []
        var marcas: [Marca] = []
        var ultimaIda: Int?
    }

    func makeCoordinator() -> Memoria { Memoria() }

    func makeNSView(context: Context) -> VistaPDF {
        let v = VistaPDF()
        v.displayMode = .singlePageContinuous
        v.autoScales = true
        v.backgroundColor = NSColor(Estilo.fondo)
        v.setAccessibilityLabel(tr("Páginas del PDF"))
        return v
    }

    func updateNSView(_ v: VistaPDF, context: Context) {
        let m = context.coordinator
        (v.modo, v.alMarcar, v.alTocar, v.alTrazar, v.paginaEntera) = (modo, alMarcar, alTocar, alTrazar, paginaEntera)
        if v.document !== documento {
            // Al cambiar una versión por otra del mismo documento, se queda en el mismo punto de la página.
            let lugar = v.currentDestination, i = lugar?.page.flatMap { v.document?.index(for: $0) }, escala = v.scaleFactor, propia = !v.autoScales
            m.puestas = []
            m.marcas = []
            v.document = documento
            if propia, !paginaEntera { v.scaleFactor = escala }
            v.encajar()
            if let i, let lugar, let p = documento.page(at: i) { v.go(to: PDFDestination(page: p, at: lugar.point)) }
        }
        if m.marcas != marcas {
            for (p, a) in m.puestas { p.removeAnnotation(a) }
            m.puestas = marcas.compactMap { x in
                guard let p = documento.page(at: x.pagina) else { return nil }
                // El recuadro de un texto no cubre las tildes de las mayúsculas ni la punta de una "j". Al guardar se borran enteras.
                let r = x.rect, caja = x.clase == .censuraDeTexto ? CGRect(x: r.minX, y: r.minY - r.height * 0.1, width: r.width, height: r.height * 1.27) : r
                let a = PDFAnnotation(bounds: caja, forType: .square, withProperties: nil), b = PDFBorder(), acento = NSColor(srgbRed: 0.12, green: 0.37, blue: 0.48, alpha: 1)
                b.lineWidth = 1
                a.border = b
                switch x.clase {
                case .censura, .censuraDeTexto: (a.color, a.interiorColor) = (.black, .black)
                case .zona, .renglon: (a.color, a.interiorColor) = (acento, acento.withAlphaComponent(0.1))
                case .fuera: (a.color, a.interiorColor) = (.clear, NSColor(white: 0.35, alpha: 0.5))
                case .quitado: (a.color, a.interiorColor) = (.clear, NSColor(srgbRed: 0.85, green: 0.2, blue: 0.15, alpha: 0.25))
                case .agregado: (a.color, a.interiorColor) = (.clear, NSColor(srgbRed: 0.05, green: 0.6, blue: 0.35, alpha: 0.25))
                }
                p.addAnnotation(a)
                return (p, a)
            }
            m.marcas = marcas
        }
        if let irA, m.ultimaIda != irA, let p = documento.page(at: irA) { v.go(to: p) }
        m.ultimaIda = irA
    }
}

final class VistaPDF: PDFView {
    var modo = LienzoPDF.Modo.leer { didSet { if modo != oldValue { window?.invalidateCursorRects(for: self) } } }
    var alMarcar: (Int, CGRect) -> Void = { _, _ in }
    var alTocar: (Int, CGPoint) -> Void = { _, _ in }
    var alTrazar: (Int, [CGPoint]) -> Void = { _, _ in }
    var paginaEntera = false
    private var alto = 0.0
    private var inicio: NSPoint?
    private var recorrido: [NSPoint] = []
    private let guia = CAShapeLayer()

    override func layout() {
        super.layout()
        if bounds.height != alto { encajar() }
    }

    /// Escoge la escala con la que cabe entera la primera página. Después la persona puede acercarse.
    func encajar() {
        alto = bounds.height
        guard paginaEntera, alto > 0, let p = document?.page(at: 0) else { return }
        let r = rowSize(for: p)
        guard r.width > 0, r.height > 0 else { return }
        autoScales = false
        scaleFactor = min((alto - 8) / r.height, bounds.width / r.width) * scaleFactor
    }

    override func hitTest(_ p: NSPoint) -> NSView? {
        guard modo != .leer, let v = super.hitTest(p) else { return super.hitTest(p) }
        return v is NSScroller ? v : self
    }

    override func scrollWheel(with e: NSEvent) {
        if modo == .leer { super.scrollWheel(with: e) } else { documentView?.enclosingScrollView?.scrollWheel(with: e) }
    }

    override func resetCursorRects() {
        if modo == .leer { super.resetCursorRects() } else { addCursorRect(bounds, cursor: modo == .punto ? .pointingHand : .crosshair) }
    }

    override func mouseDown(with e: NSEvent) {
        guard modo != .leer else { return super.mouseDown(with: e) }
        window?.makeFirstResponder(self)
        inicio = convert(e.locationInWindow, from: nil)
        recorrido = [inicio!]
        guard modo != .punto else { return }
        wantsLayer = true
        guia.fillColor = modo == .zona ? NSColor(Estilo.acento).withAlphaComponent(0.15).cgColor : nil
        guia.strokeColor = NSColor(Estilo.acento).cgColor
        guia.actions = ["path": NSNull()]
        layer?.addSublayer(guia)
    }

    override func mouseDragged(with e: NSEvent) {
        guard modo != .leer, let a = inicio else { return super.mouseDragged(with: e) }
        let b = convert(e.locationInWindow, from: nil)
        switch modo {
        case .zona: guia.path = CGPath(rect: rect(a, b), transform: nil)
        case .linea: guia.path = Figura.camino([a, b])
        case .lapiz:
            recorrido.append(b)
            guia.path = Figura.camino(recorrido)
        default: break
        }
    }

    override func mouseUp(with e: NSEvent) {
        guard modo != .leer, let a = inicio else { return super.mouseUp(with: e) }
        inicio = nil
        guia.removeFromSuperlayer()
        guia.path = nil
        let b = convert(e.locationInWindow, from: nil)
        guard let p = page(for: a, nearest: true), let i = document?.index(for: p) else { return }
        switch modo {
        case .linea: if hypot(a.x - b.x, a.y - b.y) > 3 { alTrazar(i, [convert(a, to: p), convert(b, to: p)]) }
        case .lapiz: if recorrido.count > 1 { alTrazar(i, recorrido.map { convert($0, to: p) }) }
        case .zona:
            let r = convert(rect(a, b), to: p).intersection(p.bounds(for: .cropBox))
            if r.width > 3, r.height > 3 { alMarcar(i, r) } else if hypot(a.x - b.x, a.y - b.y) < 4 { alTocar(i, convert(a, to: p)) }
        default: alTocar(i, convert(a, to: p))
        }
    }

    private func rect(_ a: NSPoint, _ b: NSPoint) -> NSRect { NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
}
