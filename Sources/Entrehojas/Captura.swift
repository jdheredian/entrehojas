#if DEBUG
import AppKit
import Nucleo
import SwiftUI

/// Guarda una imagen de cada pantalla para revisar el diseño. Solo existe en la versión de prueba:
/// scripts/construir.sh --captura, y después se abre con CAPTURA=/carpeta y ARCHIVOS=a.pdf:b.pdf.
@MainActor
enum Captura {
    static func empezar(_ modelo: Modelo) async {
        let e = ProcessInfo.processInfo.environment
        guard let carpeta = e["CAPTURA"].map({ URL(fileURLWithPath: $0) }) else { return }
        if e["OSCURO"] != nil { NSApp.appearance = NSAppearance(named: .darkAqua) } else { NSApp.appearance = NSAppearance(named: .aqua) }
        modelo.destino = carpeta
        NSApp.activate()
        var ventana: NSWindow?
        for _ in 0..<50 where ventana == nil {
            try? await Task.sleep(for: .milliseconds(100))
            ventana = NSApp.windows.first { $0.contentView != nil && $0.isVisible && $0.frame.width > 400 }
        }
        guard let v = ventana else { return NSApp.terminate(nil) }
        v.setContentSize(NSSize(width: Double(e["ANCHO"] ?? "") ?? 1180, height: 760))
        await foto(v, carpeta, "vacia")
        modelo.agregar((e["ARCHIVOS"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) })
        (modelo.opciones.clave, modelo.opciones.claveNueva) = (e["CLAVE"] ?? "", e["CLAVENUEVA"] ?? "")
        for x in (e["OTRASCLAVES"] ?? "").split(separator: ":") {
            var c = OtraClave()
            c.actual = String(x)
            modelo.opciones.otrasClaves.append(c)
        }
        if e["BLANCAS"] != nil { modelo.opciones.quitarCuales = .blancas }
        modelo.opciones.modelo = e["MODELO"].flatMap(Resumir.Modelo.init(rawValue:))
        if e["PORCARPETA"] != nil { modelo.opciones.unirPorCarpeta = true }
        modelo.opciones.listaClaves = e["LISTACLAVES"].map { URL(fileURLWithPath: $0) }
        if let x = e["BAJANDO"].flatMap(Externo.init(rawValue:)) {
            Programas.app.enCurso[x] = .init(avance: .init(paso: .bajando, hecho: 120_000_000, total: x.descarga), desde: Date().addingTimeInterval(-20))
        }
        let pedidas = e["FUNCIONES"]?.split(separator: ",").map(String.init)
        for f in Funcion.allCases where pedidas?.contains(f.rawValue) ?? true {
            modelo.seccion = .funcion(f)
            if e["ESPERAR"] != nil { try? await Task.sleep(for: .seconds(2)) }
            await foto(v, carpeta, f.rawValue)
        }
        if pedidas?.contains("correr") ?? true {
            for f in (e["CORRER"] ?? "numerar").split(separator: ",").compactMap({ Funcion(rawValue: String($0)) }) {
                modelo.seccion = .funcion(f)
                try? await Task.sleep(for: .milliseconds(200))
                modelo.correr(f)
                try? await Task.sleep(for: .milliseconds(300))
                while modelo.trabajo.corriendo { try? await Task.sleep(for: .milliseconds(50)) }
                await foto(v, carpeta, "terminado-\(f.rawValue)")
            }
        }
        if pedidas?.contains("flujos") ?? true {
            let antes = modelo.flujos
            modelo.flujos = [Flujograma(nombre: "Entrega", pasos: [Paso(.unir), Paso(.numerar), Paso(.proteger)])]
            modelo.seccion = .flujos
            await foto(v, carpeta, "flujos")
            modelo.flujos = antes
        }
        let manos = Manos(modelo: modelo, v: v, carpeta: carpeta)
        if pedidas?.contains("gestos1") ?? false { await manos.marcarYEscribir() }
        if pedidas?.contains("gestos2") ?? false { await manos.organizarYLlenar() }
        if pedidas?.contains("gestos3") ?? false { await manos.buscarYDibujar() }
        if pedidas?.contains("gestos4") ?? false { await manos.detectarCampos() }
        if pedidas?.contains("gestos5") ?? false { await manos.recortarVarios() }
        if pedidas?.contains("gestos6") ?? false { await manos.censurarVarios() }
        if pedidas?.contains("gestos7") ?? false { await manos.firmarVarios() }
        if pedidas?.contains("gestos8") ?? false { await manos.llenarConLista() }
        if let x = e["BUSCAR"] { await manos.censurarBuscando(x) }
        if pedidas?.contains("lento") ?? false { await manos.abrirLento() }
        if pedidas?.contains("previa") ?? false { await manos.verComoQueda((e["PREVIA"] ?? "").split(separator: ",").compactMap { Funcion(rawValue: String($0)) }) }
        // INSTALAR y DESINSTALAR reciben los programas. Con SOLOAPP no se usan los que ya tenga el Mac.
        let programas = { (n: String) in (e[n] ?? "").split(separator: ",").compactMap { Externo(rawValue: String($0)) } }
        for x in programas("INSTALAR") { await manos.instalar(x) }
        if pedidas?.contains("ajustes") ?? false {
            let a = NSWindow(contentViewController: NSHostingController(rootView: Ajustes()))
            a.makeKeyAndOrderFront(nil)
            await foto(a, carpeta, "ajustes")
            for x in programas("DESINSTALAR") { await Manos(modelo: modelo, v: a, carpeta: carpeta).desinstalar(x) }
        }
        if let escaneado = e["ESCANEADO"] { await manos.escanear(URL(fileURLWithPath: escaneado)) }
        modelo.destino = nil
        NSApp.terminate(nil)
    }

    static func foto(_ v: NSWindow, _ carpeta: URL, _ nombre: String) async {
        try? await Task.sleep(for: .milliseconds(900))
        guard var img = retrato(v) else { return }
        // La ventana del resultado es otra, así que se pinta en su sitio encima de la principal.
        if let h = v.attachedSheet, let encima = retrato(h), let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            let e = Double(img.width) / v.frame.width
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.2))
            ctx.fill(CGRect(x: 0, y: 0, width: img.width, height: img.height))
            ctx.draw(encima, in: CGRect(x: (h.frame.minX - v.frame.minX) * e, y: (h.frame.minY - v.frame.minY) * e, width: h.frame.width * e, height: h.frame.height * e))
            img = ctx.makeImage()!
        }
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: carpeta.appendingPathComponent("\(nombre).png"))
    }

    /// Una app puede fotografiar su propia ventana sin pedir permiso. El SDK nuevo ya no publica esta función.
    private static func retrato(_ v: NSWindow) -> CGImage? {
        typealias Foto = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(f, to: Foto.self)(.null, 1 << 3, UInt32(v.windowNumber), 1 << 0 | 1 << 4)?.takeRetainedValue()
    }
}

/// Mide cuánto tarda la ventana en responder. Le pregunta desde otro hilo cada 20 milésimas de segundo.
private final class Pulso: @unchecked Sendable {
    private var peor = 0.0, sigue = true

    init() {
        Thread.detachNewThread { [self] in
            while sigue {
                let t = Date()
                DispatchQueue.main.sync {}
                peor = max(peor, Date().timeIntervalSince(t))
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
    }

    func parar() -> Int {
        sigue = false
        return Int(peor * 1000)
    }
}

/// Usa la app con clics y teclas, como lo haría una persona. Los puntos van desde arriba a la izquierda.
@MainActor
private struct Manos {
    let modelo: Modelo
    let v: NSWindow
    let carpeta: URL

    private func raton(_ tipo: NSEvent.EventType, _ p: CGPoint) {
        let q = NSPoint(x: p.x, y: v.frame.height - p.y)
        if let e = NSEvent.mouseEvent(with: tipo, location: q, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: v.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.sendEvent(e) }
    }
    private func arrastrar(_ puntos: [CGPoint]) async {
        raton(.leftMouseDown, puntos[0])
        for p in puntos.dropFirst() {
            try? await Task.sleep(for: .milliseconds(20))
            raton(.leftMouseDragged, p)
        }
        raton(.leftMouseUp, puntos.last!)
        try? await Task.sleep(for: .milliseconds(200))
    }
    private func tecla(_ s: String, _ codigo: UInt16, _ m: NSEvent.ModifierFlags = []) {
        for t in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: v.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: codigo) {
                // Los atajos solo llegan a la ventana de adelante, y puede que la persona esté usando otra.
                if m.contains(.command), !v.isKeyWindow { if t == .keyDown { _ = v.performKeyEquivalent(with: e) } } else { NSApp.sendEvent(e) }
            }
        }
    }
    private func correr() async {
        tecla("\r", 36, .command)
        try? await Task.sleep(for: .milliseconds(300))
        while modelo.trabajo.corriendo { try? await Task.sleep(for: .milliseconds(50)) }
    }
    private func abrir(_ f: Funcion) async {
        modelo.seccion = .funcion(f)
        try? await Task.sleep(for: .milliseconds(700))
    }

    private func foto(_ nombre: String) async { await Captura.foto(v, carpeta, nombre) }

    func marcarYEscribir() async {
        await abrir(.censurar)
        await arrastrar([CGPoint(x: 320, y: 150), CGPoint(x: 380, y: 170), CGPoint(x: 440, y: 185)])
        await correr()
        await foto("gesto-censurar")

        await abrir(.editarTexto)
        raton(.leftMouseDown, CGPoint(x: 370, y: 164))
        raton(.leftMouseUp, CGPoint(x: 370, y: 164))
        try? await Task.sleep(for: .milliseconds(900))
        tecla("a", 0, .command)
        (v.firstResponder as? NSTextView)?.insertText("Renglón cambiado en la app", replacementRange: NSRange(location: NSNotFound, length: 0))
        try? await Task.sleep(for: .milliseconds(200))
        await foto("gesto-editar-1")
        tecla("\r", 36)
        try? await Task.sleep(for: .milliseconds(700))
        await correr()
        await foto("gesto-editar-2")

        await abrir(.firmar)
        await arrastrar((0...24).map { i in CGPoint(x: 900 + Double(i) * 9, y: 300 + 35 * sin(Double(i) / 2)) })
        await arrastrar([CGPoint(x: 500, y: 550), CGPoint(x: 600, y: 600), CGPoint(x: 720, y: 640)])
        await correr()
        await foto("gesto-firmar")

        await abrir(.recortar)
        await arrastrar([CGPoint(x: 300, y: 80), CGPoint(x: 500, y: 300), CGPoint(x: 700, y: 640)])
        await correr()
        await foto("gesto-recortar")
    }

    func organizarYLlenar() async {
        await abrir(.organizar)
        raton(.leftMouseDown, CGPoint(x: 390, y: 300))
        raton(.leftMouseUp, CGPoint(x: 390, y: 300))
        try? await Task.sleep(for: .milliseconds(500))
        tecla("\u{7F}", 51)
        try? await Task.sleep(for: .milliseconds(300))
        await correr()
        await foto("gesto-organizar")

        await abrir(.formularios)
        raton(.leftMouseDown, CGPoint(x: 888, y: 232))
        raton(.leftMouseUp, CGPoint(x: 888, y: 232))
        try? await Task.sleep(for: .milliseconds(300))
        await arrastrar([CGPoint(x: 500, y: 200), CGPoint(x: 600, y: 210), CGPoint(x: 760, y: 224)])
        await correr()
        await foto("gesto-formularios")
    }

    private func clic(_ x: Double, _ y: Double) async {
        raton(.leftMouseDown, CGPoint(x: x, y: y))
        raton(.leftMouseUp, CGPoint(x: x, y: y))
        try? await Task.sleep(for: .milliseconds(400))
    }

    func buscarYDibujar() async {
        await abrir(.censurar)
        await clic(910, 290)
        try? await Task.sleep(for: .milliseconds(1200))
        await foto("gesto-buscar-datos")
        await correr()
        await foto("gesto-censurar-datos")

        await abrir(.editarTexto)
        await clic(887, 263)
        await arrastrar([CGPoint(x: 360, y: 134), CGPoint(x: 420, y: 140), CGPoint(x: 520, y: 150)])
        await clic(887, 286)
        await arrastrar((0...40).map { i in CGPoint(x: 380 + Double(i) * 6, y: 260 + 40 * sin(Double(i) / 4)) })
        await clic(887, 308)
        await arrastrar([CGPoint(x: 380, y: 400), CGPoint(x: 500, y: 380), CGPoint(x: 640, y: 350)])
        await clic(887, 330)
        await arrastrar([CGPoint(x: 380, y: 450), CGPoint(x: 450, y: 480), CGPoint(x: 560, y: 520)])
        await clic(887, 353)
        await arrastrar([CGPoint(x: 600, y: 450), CGPoint(x: 700, y: 480), CGPoint(x: 780, y: 520)])
        try? await Task.sleep(for: .milliseconds(500))
        await foto("gesto-dibujar")
        await correr()
        await foto("gesto-dibujar-guardado")
    }

    func detectarCampos() async {
        await abrir(.formularios)
        await clic(939, 361)
        try? await Task.sleep(for: .milliseconds(800))
        await foto("gesto-detectar-campos")
        await correr()
        await foto("gesto-detectar-guardado")
    }

    func recortarVarios() async {
        await abrir(.recortar)
        await clic(888, 247)
        await arrastrar([CGPoint(x: 330, y: 110), CGPoint(x: 500, y: 300), CGPoint(x: 740, y: 400)])
        await correr()
        await foto("gesto-recortar-varios")
    }

    /// Busca en todos, revisa los dos primeros y censura esos.
    func censurarVarios() async {
        await abrir(.censurar)
        await clic(888, 247)
        await foto("gesto-censurar-varios-1")
        await clic(937, 478)
        try? await Task.sleep(for: .milliseconds(1500))
        await foto("gesto-censurar-varios-2")
        for _ in 0..<2 { await clic(964, 330) }
        await foto("gesto-censurar-varios-3")
        await correr()
        await foto("gesto-censurar-varios-4")
    }

    /// Escribe un texto en el campo que lo marca en todo el documento y guarda sin él.
    func censurarBuscando(_ texto: String) async {
        await abrir(.censurar)
        // Un clic simulado deja el campo esperando que se suelte un ratón de verdad, así que se entra sin él.
        func campos(_ x: NSView) -> [NSTextField] { (x as? NSTextField).map { [$0] } ?? x.subviews.flatMap(campos) }
        guard let c = campos(v.contentView!).first(where: { $0.isEditable && $0.placeholderString == tr("Nombre, número o frase") }) else { return print("no está el campo") }
        v.makeFirstResponder(c)
        (v.firstResponder as? NSTextView)?.insertText(texto, replacementRange: NSRange(location: NSNotFound, length: 0))
        tecla("\r", 36)
        try? await Task.sleep(for: .milliseconds(1200))
        await foto("gesto-buscar-texto-1")
        await correr()
        await foto("gesto-buscar-texto-2")
    }

    /// Abre archivos que se demoran en leer, como los de iCloud, y dice cuánto dejó de responder la ventana.
    func abrirLento() async {
        for f in [Funcion.editarTexto, .firmar, .organizar, .comparar] {
            let p = Pulso()
            modelo.seccion = .funcion(f)
            try? await Task.sleep(for: .milliseconds(2600))
            await foto("lento-\(f.rawValue)-1")
            try? await Task.sleep(for: .seconds(f == .comparar ? 12 : 3))
            print(f.rawValue, "la ventana dejó de responder como máximo", p.parar(), "ms")
            await foto("lento-\(f.rawValue)-2")
        }
    }

    func firmarVarios() async {
        await abrir(.firmar)
        await arrastrar((0...24).map { i in CGPoint(x: 900 + Double(i) * 9, y: 300 + 35 * sin(Double(i) / 2)) })
        await arrastrar([CGPoint(x: 500, y: 550), CGPoint(x: 600, y: 600), CGPoint(x: 720, y: 640)])
        await clic(888, 580)
        await foto("gesto-firmar-varios-1")
        await correr()
        await foto("gesto-firmar-varios-2")
    }

    /// Las funciones que no muestran solas cómo queda. Con PREVIA lo piden al abrirse.
    func verComoQueda(_ funciones: [Funcion]) async {
        for f in funciones {
            await abrir(f)
            try? await Task.sleep(for: .seconds(f.programa == nil ? 3 : 9))
            await foto("previa-\(f.rawValue)")
        }
    }

    /// Baja un programa de verdad, con el botón de su función, y convierte los archivos de la lista.
    func instalar(_ e: Externo) async {
        let f = Funcion.allCases.first { $0.programa == e } ?? .resumir, n = e.rawValue
        await abrir(f)
        try? await Task.sleep(for: .seconds(1))
        await foto("\(n)-1-falta")
        // Dónde está el botón depende de cuántos archivos haya.
        let donde = (ProcessInfo.processInfo.environment["BOTON"] ?? "1090,154").split(separator: ",").compactMap { Double($0) }
        await clic(donde[0], donde[1])
        var i = 0
        let inicio = Date()
        while let c = Programas.app.enCurso[e] {
            let s = Int(Date().timeIntervalSince(inicio))
            print(n, s, c.texto(Date()))
            if i % 5 == 1 { await foto("\(n)-2-va-\(s)") }
            i += 1
            // El botón Cancelar queda donde estaba el de instalar.
            if let x = ProcessInfo.processInfo.environment["CANCELAR"].flatMap(Int.init), s >= x { await clic(donde[0] - 25, donde[1]) }
            try? await Task.sleep(for: .seconds(2))
        }
        print(n, "terminó en", Int(Date().timeIntervalSince(inicio)), Programas.app.fallas[e] ?? "sin fallas", Instalador.app.peso(e), e.ruta?.path ?? "sin ruta")
        try? await Task.sleep(for: .seconds(1))
        await foto("\(n)-3-instalado")
        guard e.esDeLaApp else { return }
        let antes = Date()
        await correr()
        print(n, "convirtió en", Int(Date().timeIntervalSince(antes)))
        await foto("\(n)-4-resultado")
    }

    /// Lo quita con el botón de su renglón en Ajustes.
    func desinstalar(_ e: Externo) async {
        let y = 279 + 65 * Double(Externo.allCases.firstIndex(of: e)!)
        await clic(650, y)
        await foto("\(e.rawValue)-5-pregunta")
        await clic(650, y)
        let inicio = Date()
        while e.esDeLaApp || FileManager.default.fileExists(atPath: URL.applicationSupportDirectory.appendingPathComponent("Entrehojas/programas/\(e.rawValue)").path) {
            guard Date().timeIntervalSince(inicio) < 60 else { return print(e.rawValue, "no se quitó") }
            try? await Task.sleep(for: .milliseconds(200))
        }
        print(e.rawValue, "se quitó en", Date().timeIntervalSince(inicio))
        await foto("\(e.rawValue)-6-quitado")
    }

    /// La lista llega por LISTA, porque aquí no se puede usar la ventana para escoger archivos.
    func llenarConLista() async {
        await abrir(.formularios)
        await foto("gesto-llenar-1")
        await correr()
        await foto("gesto-llenar-2")
    }

    /// Entrega un archivo como lo hace el iPhone al escanear.
    func escanear(_ archivo: URL) async {
        modelo.seccion = .funcion(.ocr)
        guard let p = NSItemProvider(contentsOf: archivo) else { return }
        await modelo.recibir([p])
        await foto("gesto-escanear")
    }
}
#endif
