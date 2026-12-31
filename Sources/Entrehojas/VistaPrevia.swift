import Nucleo
import PDFKit
import Quartz
import SwiftUI

/// Los archivos que hizo una función para mirarlos antes de guardar. Están en una carpeta temporal que se borra con ellos.
final class Muestra: Sendable {
    /// Lo que hay que hacer para tener la muestra. Si algo cambia, se hace otra.
    struct Pedido: Equatable, Sendable {
        var funcion: Funcion?
        var flujo: Flujograma?
        /// Los archivos que entran: el que se está viendo, o todos si la función los junta.
        var urls: [URL]
        var opciones = Opciones()

        var previa: Funcion.Previa {
            if let funcion { return funcion.previa }
            guard let flujo, !flujo.pasos.isEmpty else { return .ninguna }
            return flujo.pasos.allSatisfy { $0.funcion.previa == .sola } ? .sola : .alPedir
        }

        var peso: Int64 { urls.reduce(0) { $0 + Muestra.peso($1) } }
    }

    private static let base = FileManager.default.temporaryDirectory.appendingPathComponent("entrehojas-previa")

    let carpeta: URL
    let archivos: [URL]

    private init(_ carpeta: URL, _ archivos: [URL]) { (self.carpeta, self.archivos) = (carpeta, archivos) }
    deinit { try? FileManager.default.removeItem(at: carpeta) }

    static func hacer(_ p: Pedido) async throws -> Muestra {
        let c = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
        do {
            let r: Resultado
            if let f = p.flujo {
                r = try await Ejecutor.correr(f, p.urls, clave: p.opciones.clave, en: c)
            } else {
                // Con la contraseña nueva no se podría ver, así que se muestra sin ninguna.
                r = try await Ejecutor.correr(p.funcion == .cambiarClave ? .desbloquear : p.funcion!, p.urls, p.opciones, en: c)
            }
            try Task.checkCancellation()
            return Muestra(c, r.archivos)
        } catch {
            try? FileManager.default.removeItem(at: c)
            throw error
        }
    }

    /// Borra las que quedaron si la app se cerró con una abierta.
    static func limpiar() { try? FileManager.default.removeItem(at: base) }

    static func peso(_ u: URL) -> Int64 { Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
}

/// La página a la izquierda y el panel a la derecha, igual en todas las funciones que reciben archivos.
struct ConVistaPrevia<Panel: View>: View {
    let pedido: Muestra.Pedido
    @ViewBuilder let panel: Panel

    var body: some View {
        HStack(spacing: 0) {
            VistaPrevia(pedido: pedido)
            Rectangle().fill(Estilo.linea).frame(width: 1)
            VStack(alignment: .leading, spacing: 16) { panel }
                .padding(20)
                .frame(width: 340)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

/// Muestra el archivo escogido en la lista, como está y como va quedando con las opciones.
struct VistaPrevia: View {
    let pedido: Muestra.Pedido
    @Environment(Modelo.self) private var modelo
    @State private var comoQueda = false
    @State private var muestra: Muestra?
    @State private var cual = 0
    @State private var falla: String?
    @State private var inicio: Date?

    private var alAbrir: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["PREVIA"] != nil { return pedido.previa != .ninguna }
        #endif
        return pedido.previa == .sola && pedido.peso <= Self.limite
    }

    /// Un archivo más pesado que esto no se prepara solo, para no poner lento el equipo.
    private static let limite: Int64 = 30_000_000

    private struct Clave: Equatable { var pedido: Muestra.Pedido, comoQueda: Bool }

    private var seHace: Bool {
        guard pedido.previa != .ninguna else { return false }
        let funciones = pedido.funcion.map { [$0] } ?? pedido.flujo?.pasos.map(\.funcion) ?? []
        return funciones.allSatisfy { Programas.app.falta($0) == nil }
    }

    var body: some View {
        // Si todavía no se puede hacer, por ejemplo porque faltan los números de página, se sigue viendo el original.
        let hechos = comoQueda && falla == nil ? muestra?.archivos ?? [] : [], url = hechos.isEmpty ? modelo.alaVista : hechos[min(cual, hechos.count - 1)]
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if seHace {
                    Picker("Qué se ve", selection: $comoQueda) {
                        Text("Original").tag(false)
                        Text("Cómo queda").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                rotulo(url, hechos)
                Spacer(minLength: 0)
                if hechos.count > 1 { Pasar(cual: $cual, total: hechos.count) }
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(Estilo.superficie)
            .overlay(alignment: .bottom) { Rectangle().fill(Estilo.linea).frame(height: 1) }
            if comoQueda, let falla {
                Text(falla).foregroundStyle(Estilo.suave).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) { Rectangle().fill(Estilo.linea).frame(height: 1) }
            }
            if let url { Hoja(url: url) } else { Color.clear }
        }
        .onChange(of: pedido.urls, initial: true) { comoQueda = alAbrir }
        .onChange(of: pedido.previa) { comoQueda = alAbrir }
        .task(id: Clave(pedido: pedido, comoQueda: comoQueda && seHace)) { await preparar() }
    }

    @ViewBuilder private func rotulo(_ url: URL?, _ hechos: [URL]) -> some View {
        TimelineView(.periodic(from: inicio ?? .now, by: 1)) { c in
            let s = inicio.map { Int(c.date.timeIntervalSince($0)) } ?? 0
            Text(s >= 1 ? tr("Preparando, \(s) s") : nombre(url, hechos)).font(.letra(12.5)).monospacedDigit().foregroundStyle(Estilo.suave).lineLimit(1).truncationMode(.middle)
        }
        .help(url?.lastPathComponent ?? "")
    }

    private func nombre(_ url: URL?, _ hechos: [URL]) -> String {
        guard let url else { return "" }
        guard pedido.funcion == .comprimir, hechos.count == 1, let antes = pedido.urls.first else { return url.lastPathComponent }
        return tr("\(Self.peso(url)), antes \(Self.peso(antes))")
    }

    private static func peso(_ u: URL) -> String { ByteCountFormatter.string(fromByteCount: Muestra.peso(u), countStyle: .file) }

    private func preparar() async {
        guard comoQueda, seHace else { return inicio = nil }
        // Mientras se escribe o se mueve un control, se espera a que la persona pare.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        inicio = Date()
        let p = pedido
        do {
            let m = try await Task.detached { try await Muestra.hacer(p) }.valorCancelable()
            guard !Task.isCancelled else { return }
            (muestra, falla) = (m, nil)
            if cual >= m.archivos.count { cual = 0 }
        } catch {
            guard !Task.isCancelled else { return }
            falla = error.localizedDescription
        }
        inicio = nil
    }
}

/// Pasa de un archivo a otro cuando salen varios.
struct Pasar: View {
    @Binding var cual: Int
    let total: Int

    var body: some View {
        HStack(spacing: 8) {
            Button("Anterior") { cual -= 1 }.disabled(cual == 0)
            Text("\(cual + 1) de \(total)").monospacedDigit().foregroundStyle(Estilo.suave).fixedSize()
            Button("Siguiente") { cual += 1 }.disabled(cual >= total - 1)
        }
        .buttonStyle(BotonSimple())
    }
}

/// Un archivo como se ve: las páginas si es un PDF, y lo que muestra macOS si es de otra clase.
struct Hoja: View {
    let url: URL
    var paginaEntera = false
    @State private var doc: PDFDocument?
    @State private var falla: String?

    var body: some View {
        Group {
            if url.pathExtension.lowercased() != "pdf" {
                VistaRapida(url: url)
            } else if let falla {
                Text(falla).foregroundStyle(Estilo.suave).padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let doc {
                LienzoPDF(documento: doc, paginaEntera: paginaEntera)
            } else {
                Color.clear
            }
        }
        .task(id: url) {
            guard url.pathExtension.lowercased() == "pdf" else { return }
            // Se lee completo porque los archivos de una muestra se borran cuando llega la siguiente.
            // Se lee aparte porque uno que está en iCloud puede tardar en bajar, y mientras tanto la ventana tiene que responder.
            let u = url, tarda = Task { if (try? await Task.sleep(for: .milliseconds(400))) != nil { doc = nil } }
            let datos = await Task.detached { try? Data(contentsOf: u, options: .mappedIfSafe) }.value
            tarda.cancel()
            guard !Task.isCancelled else { return }
            let d = datos.flatMap(PDFDocument.init(data:))
            falla = d == nil ? tr("Este PDF no abre. Prueba con Reparar.") : d!.isLocked ? tr("Este PDF pide una contraseña para abrirse.") : nil
            doc = falla == nil ? d : nil
        }
    }
}

/// La vista rápida de macOS, la misma que abre el Finder con la barra espaciadora.
private struct VistaRapida: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let v = QLPreviewView(frame: .zero, style: .normal)!
        v.shouldCloseWithWindow = false
        v.previewItem = url as NSURL
        return v
    }

    func updateNSView(_ v: QLPreviewView, context: Context) {
        if (v.previewItem as? NSURL) as URL? != url { v.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ v: QLPreviewView, coordinator: ()) { v.close() }
}
