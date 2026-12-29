import AppKit
import Foundation
import WebKit

/// Convierte una página HTML guardada en el equipo. No carga nada de internet.
@MainActor
enum Html {
    static let sinRed = """
    [{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^wss?:"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^ftp:"},"action":{"type":"block"}}]
    """

    private final class Espera: NSObject, WKNavigationDelegate {
        var listo: CheckedContinuation<Void, Error>?
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { cerrar(nil) }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { cerrar(e) }
        func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { cerrar(e) }
        private func cerrar(_ e: Error?) {
            if let e { listo?.resume(throwing: e) } else { listo?.resume() }
            listo = nil
        }
        var impreso: CheckedContinuation<Bool, Never>?
        @objc func termino(_ op: NSPrintOperation, _ bien: Bool, _ info: UnsafeMutableRawPointer?) {
            impreso?.resume(returning: bien)
            impreso = nil
        }
    }

    static func convertir(_ url: URL, _ o: Opciones, en carpeta: URL?) async throws -> Resultado {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        guard let regla = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "sin-red", encodedContentRuleList: sinRed) else {
            throw ErrorPDF("No se pudo bloquear la conexión, así que no se convirtió el archivo.")
        }
        config.userContentController.add(regla)
        let hoja = o.hoja == .a4 ? NSSize(width: 595.28, height: 841.89) : NSSize(width: 612, height: 792)
        let web = WKWebView(frame: NSRect(origin: .zero, size: hoja), configuration: config), espera = Espera()
        // La vista tiene que estar en una ventana para poderse imprimir. La ventana nunca se muestra.
        let ventana = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: false)
        ventana.isReleasedWhenClosed = false
        ventana.contentView = web
        web.navigationDelegate = espera
        try await withCheckedThrowingContinuation { c in
            espera.listo = c
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        _ = try? await web.callAsyncJavaScript("await document.fonts.ready", contentWorld: .defaultClient)
        let remotos = (try? await web.evaluateJavaScript("[...document.querySelectorAll('img[src],script[src],link[rel=stylesheet]')].filter(e => /^https?:/.test(e.src || e.href)).length")) as? Int ?? 0

        let temporal = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporal) }
        let info = NSPrintInfo()
        info.paperSize = hoja
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (42, 42, 42, 42)
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = temporal
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        let op = web.printOperation(with: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.view?.frame = web.frame
        let bien = await withCheckedContinuation { c in
            espera.impreso = c
            op.runModal(for: ventana, delegate: espera, didRun: #selector(Espera.termino(_:_:_:)), contextInfo: nil)
        }
        guard bien, let datos = try? Data(contentsOf: temporal), !datos.isEmpty else { throw ErrorPDF("No se pudo convertir \(url.lastPathComponent).") }
        let salida = Archivos.salida(para: url, sufijo: "", en: carpeta)
        try Archivos.guardar(datos, en: salida)
        return Resultado(archivos: [salida], avisos: remotos > 0 ? ["La página usa \(remotos) elementos de internet que no se cargaron, porque la app no se conecta."] : [])
    }
}
