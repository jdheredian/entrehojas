import AppKit
import Nucleo
import Observation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Lo que está abierto en la barra lateral.
enum Seccion: Hashable {
    case funcion(Funcion)
    case flujos
}

/// No hay ningún modelo con qué resumir.
private struct FaltaModelo: Error {}

/// Un trabajo en curso y cómo terminó.
@MainActor @Observable
final class Trabajo {
    enum Fin {
        case bien(Resultado)
        case mal(String)
        case cancelado
        /// No empezó, porque a esa función le falta un programa o un modelo.
        case falta(Funcion, Externo)
        case faltaModelo
    }

    private(set) var corriendo = false
    private(set) var inicio = Date()
    private(set) var hecho = 0
    private(set) var total = 0
    private(set) var fin: Fin?
    /// La ventana con el resultado o con lo que falló.
    var mostrando = false
    private var tarea: Task<Void, Never>?

    /// Guarda cómo terminó y abre la ventana. Si la persona canceló, basta con decirlo abajo.
    func terminar(_ f: Fin) {
        fin = f
        if case .cancelado = f { mostrando = false } else { mostrando = true }
    }

    func olvidar() { (fin, mostrando) = (nil, false) }

    func correr(_ accion: @escaping @Sendable (Progreso) async throws -> Resultado) {
        guard !corriendo else { return }
        corriendo = true
        inicio = Date()
        (hecho, total) = (0, 0)
        olvidar()
        Programas.app.ocupado = true
        let progreso = Progreso { h, t in Task { @MainActor in (self.hecho, self.total) = (h, t) } }
        tarea = Task {
            let r: Fin
            do {
                r = .bien(try await Task.detached { try await accion(progreso) }.valorCancelable())
            } catch is CancellationError {
                r = .cancelado
            } catch is FaltaModelo {
                r = .faltaModelo
            } catch {
                r = .mal(error.localizedDescription)
            }
            corriendo = false
            Programas.app.ocupado = false
            terminar(r)
        }
    }

    /// Para lo que tiene que hacerse sobre el documento que está en pantalla.
    func correrAqui(_ accion: () throws -> Resultado) {
        guard !corriendo else { return }
        do { terminar(.bien(try accion())) } catch { terminar(.mal(error.localizedDescription)) }
    }

    func cancelar() { tarea?.cancel() }
}

extension Task where Failure == Error {
    /// Espera el resultado y pasa la cancelación a la tarea que hace el trabajo.
    func valorCancelable() async throws -> Success {
        try await withTaskCancellationHandler { try await value } onCancel: { cancel() }
    }
}

@MainActor @Observable
final class Modelo {
    var seccion: Seccion? = .funcion(.unir) {
        didSet { if seccion != oldValue { trabajo.olvidar() } }
    }
    var archivos: [URL] = [] {
        didSet { elegidos.formIntersection(archivos) }
    }
    /// Los que están escogidos en la lista. El primero es el que se ve en la página.
    var elegidos: Set<URL> = []
    /// Mientras se buscan los archivos de una carpeta, que puede tener muchos.
    private(set) var leyendo = false
    var opciones = Opciones()
    let trabajo = Trabajo()
    var flujos: [Flujograma] { didSet { guardarFlujos() } }
    var avisoFlujos: String?

    /// Dónde se guardan los resultados. Sin escoger una carpeta, van junto al original.
    var destino: URL? {
        didSet { UserDefaults.standard.set(destino?.path, forKey: "destino") }
    }

    private static let rutaFlujos = URL.applicationSupportDirectory.appendingPathComponent("Entrehojas/flujos.json")

    init() {
        destino = UserDefaults.standard.string(forKey: "destino").map { URL(fileURLWithPath: $0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        flujos = (try? Data(contentsOf: Self.rutaFlujos)).flatMap { try? Flujograma.leer($0) } ?? []
    }

    private func guardarFlujos() {
        do {
            try FileManager.default.createDirectory(at: Self.rutaFlujos.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(flujos).write(to: Self.rutaFlujos, options: .atomic)
            avisoFlujos = nil
        } catch {
            avisoFlujos = tr("Los flujos no se pudieron guardar. \(error.localizedDescription)")
        }
    }

    var entradas: [String] {
        if case .funcion(let f) = seccion { return f.entradas }
        return ["pdf"]
    }

    /// Los archivos que le sirven a la función abierta.
    var utiles: [URL] { archivos.filter { entradas.contains($0.pathExtension.lowercased()) } }

    /// El archivo que se ve en la página.
    var alaVista: URL? { utiles.first(where: elegidos.contains) ?? utiles.first }

    func agregar(_ urls: [URL]) {
        trabajo.olvidar()
        let carpetas = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        sumar(urls.filter { !carpetas.contains($0) })
        guard !carpetas.isEmpty else { return }
        let tipos = entradas
        leyendo = true
        Task {
            sumar(await Task.detached { carpetas.flatMap { Archivos.dentro(de: $0, tipos) } }.value)
            leyendo = false
        }
    }

    private func sumar(_ urls: [URL]) {
        var ya = Set(archivos)
        archivos += urls.filter { ya.insert($0).inserted }
    }

    /// Guarda lo que llega de la cámara del iPhone, que es un PDF si se escaneó o una imagen si se tomó una foto.
    func recibir(_ proveedores: [NSItemProvider]) async {
        let carpeta = destino ?? .downloadsDirectory
        var nuevos: [URL] = []
        for p in proveedores {
            guard let tipo = [UTType.pdf, .image].first(where: { p.hasItemConformingToTypeIdentifier($0.identifier) }) else { continue }
            let r: Result<URL, Error> = await withCheckedContinuation { c in
                _ = p.loadFileRepresentation(forTypeIdentifier: tipo.identifier) { u, e in
                    // El archivo que entrega el sistema se borra al salir de aquí, así que se copia de una vez.
                    c.resume(returning: Result {
                        guard let u else { throw e ?? ErrorPDF("No llegó ningún archivo.") }
                        let salida = Archivos.salida(para: carpeta.appendingPathComponent(tr("Escaneado")), sufijo: "", extension: tipo == .pdf ? "pdf" : u.pathExtension, en: carpeta)
                        try FileManager.default.copyItem(at: u, to: salida)
                        return salida
                    })
                }
            }
            switch r {
            case .success(let u): nuevos.append(u)
            case .failure(let e): return trabajo.terminar(.mal(tr("No se pudo recibir lo escaneado. \(e.localizedDescription)")))
            }
        }
        guard !nuevos.isEmpty else { return }
        if nuevos.contains(where: { !entradas.contains($0.pathExtension.lowercased()) }) {
            seccion = .funcion(nuevos.allSatisfy { $0.pathExtension == "pdf" } ? .ocr : .imagenesAPdf)
        }
        archivos += nuevos
        trabajo.terminar(.bien(Resultado(archivos: nuevos)))
    }

    func escogerArchivos(varios: Bool = true) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = varios
        p.canChooseDirectories = varios
        p.allowedContentTypes = entradas.compactMap { UTType(filenameExtension: $0) }
        p.prompt = tr("Agregar")
        if p.runModal() == .OK { agregar(p.urls) }
    }

    func correr(_ f: Funcion) {
        if let e = Programas.app.falta(f) { return trabajo.terminar(.falta(f, e)) }
        let (urls, o, d) = (utiles, opciones, destino)
        trabajo.correr {
            if f == .resumir {
                // Abre Ollama si estaba cerrado, y puede que no tenga ningún modelo.
                let m = if let m = o.modelo { m } else { await Resumir.sugerido() }
                guard try await Resumir.preparar(m).listo else { throw FaltaModelo() }
            }
            return try await Ejecutor.correr(f, urls, o, en: d, $0)
        }
    }
}
