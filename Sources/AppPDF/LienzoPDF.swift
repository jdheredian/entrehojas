import AppKit
import Nucleo
import PDFKit
import SwiftUI

/// Una zona marcada sobre una página, en sus coordenadas internas.
struct Marca: Equatable {
    enum Clase { case censura, zona, renglon, cambio, quitado, agregado }
    var pagina: Int
    var rect: CGRect
    var clase: Clase
}

/// Muestra un PDF y deja marcar zonas o tocar un punto. Las marcas nunca se guardan en el archivo.
struct LienzoPDF: NSViewRepresentable {
    enum Modo { case leer, zona, punto }

    let documento: PDFDocument
    var marcas: [Marca] = []
    var modo = Modo.leer
    var irA: Int?
    var alMarcar: (Int, CGRect) -> Void = { _, _ in }
    var alTocar: (Int, CGPoint) -> Void = { _, _ in }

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
        (v.modo, v.alMarcar, v.alTocar) = (modo, alMarcar, alTocar)
        if v.document !== documento {
            // Al cambiar una versión por otra del mismo documento, se queda en el mismo punto de la página.
            let lugar = v.currentDestination, i = lugar?.page.flatMap { v.document?.index(for: $0) }, escala = v.scaleFactor, propia = !v.autoScales
            m.puestas = []
            m.marcas = []
            v.document = documento
            if propia { v.scaleFactor = escala }
            if let i, let lugar, let p = documento.page(at: i) { v.go(to: PDFDestination(page: p, at: lugar.point)) }
        }
        if m.marcas != marcas {
            for (p, a) in m.puestas { p.removeAnnotation(a) }
            m.puestas = marcas.compactMap { x in
                guard let p = documento.page(at: x.pagina) else { return nil }
                let a = PDFAnnotation(bounds: x.rect, forType: .square, withProperties: nil), b = PDFBorder(), acento = NSColor(srgbRed: 0.12, green: 0.37, blue: 0.48, alpha: 1)
                b.lineWidth = 1
                a.border = b
                switch x.clase {
                case .censura: (a.color, a.interiorColor) = (.black, .black)
                case .zona, .renglon: (a.color, a.interiorColor) = (acento, acento.withAlphaComponent(0.1))
                case .cambio: (a.color, a.interiorColor) = (acento.withAlphaComponent(0.35), nil)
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
    private var inicio: NSPoint?
    private let guia = CAShapeLayer()

    override func hitTest(_ p: NSPoint) -> NSView? {
        guard modo != .leer, let v = super.hitTest(p) else { return super.hitTest(p) }
        return v is NSScroller ? v : self
    }

    override func scrollWheel(with e: NSEvent) {
        if modo == .leer { super.scrollWheel(with: e) } else { documentView?.enclosingScrollView?.scrollWheel(with: e) }
    }

    override func resetCursorRects() {
        if modo == .leer { super.resetCursorRects() } else { addCursorRect(bounds, cursor: modo == .zona ? .crosshair : .pointingHand) }
    }

    override func mouseDown(with e: NSEvent) {
        guard modo != .leer else { return super.mouseDown(with: e) }
        window?.makeFirstResponder(self)
        inicio = convert(e.locationInWindow, from: nil)
        guard modo == .zona else { return }
        wantsLayer = true
        guia.fillColor = NSColor(Estilo.acento).withAlphaComponent(0.15).cgColor
        guia.strokeColor = NSColor(Estilo.acento).cgColor
        guia.actions = ["path": NSNull()]
        layer?.addSublayer(guia)
    }

    override func mouseDragged(with e: NSEvent) {
        guard modo == .zona, let a = inicio else { return super.mouseDragged(with: e) }
        guia.path = CGPath(rect: rect(a, convert(e.locationInWindow, from: nil)), transform: nil)
    }

    override func mouseUp(with e: NSEvent) {
        guard modo != .leer, let a = inicio else { return super.mouseUp(with: e) }
        inicio = nil
        guia.removeFromSuperlayer()
        guia.path = nil
        let b = convert(e.locationInWindow, from: nil)
        guard let p = page(for: a, nearest: true), let i = document?.index(for: p) else { return }
        if modo == .punto { return alTocar(i, convert(a, to: p)) }
        let r = convert(rect(a, b), to: p).intersection(p.bounds(for: .cropBox))
        if r.width > 3, r.height > 3 { alMarcar(i, r) }
    }

    private func rect(_ a: NSPoint, _ b: NSPoint) -> NSRect { NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
}
