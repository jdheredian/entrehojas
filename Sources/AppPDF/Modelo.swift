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

/// Un trabajo en curso y cómo terminó.
@MainActor @Observable
final class Trabajo {
    enum Fin {
        case bien(Resultado)
        case mal(String)
    }

    private(set) var corriendo = false
    private(set) var inicio = Date()
    private(set) var hecho = 0
    private(set) var total = 0
    var fin: Fin?
    private var tarea: Task<Void, Never>?

    func correr(_ accion: @escaping @Sendable (Progreso) async throws -> Resultado) {
        guard !corriendo else { return }
        corriendo = true
        inicio = Date()
        (hecho, total, fin) = (0, 0, nil)
        let progreso = Progreso { h, t in Task { @MainActor in (self.hecho, self.total) = (h, t) } }
        tarea = Task {
            let r: Fin
            do {
                r = .bien(try await Task.detached { try await accion(progreso) }.valorCancelable())
            } catch is CancellationError {
                r = .mal("Se canceló. No se guardó ningún archivo más.")
            } catch {
                r = .mal(error.localizedDescription)
            }
            fin = r
            corriendo = false
        }
    }

    /// Para lo que tiene que hacerse sobre el documento que está en pantalla.
    func correrAqui(_ accion: () throws -> Resultado) {
        guard !corriendo else { return }
        do { fin = .bien(try accion()) } catch { fin = .mal(error.localizedDescription) }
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
        didSet { if seccion != oldValue { trabajo.fin = nil } }
    }
    var archivos: [URL] = []
    var opciones = Opciones()
    let trabajo = Trabajo()
    var flujos: [Flujograma] { didSet { guardarFlujos() } }
    var avisoFlujos: String?

    /// Dónde se guardan los resultados. Sin escoger una carpeta, van junto al original.
    var destino: URL? {
        didSet { UserDefaults.standard.set(destino?.path, forKey: "destino") }
    }

    private static let rutaFlujos = URL.applicationSupportDirectory.appendingPathComponent("App PDF/flujos.json")

    init() {
        destino = UserDefaults.standard.string(forKey: "destino").map { URL(fileURLWithPath: $0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        flujos = (try? Data(contentsOf: Self.rutaFlujos)).flatMap { try? JSONDecoder().decode([Flujograma].self, from: $0) } ?? []
    }

    private func guardarFlujos() {
        do {
            try FileManager.default.createDirectory(at: Self.rutaFlujos.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(flujos).write(to: Self.rutaFlujos, options: .atomic)
            avisoFlujos = nil
        } catch {
            avisoFlujos = "Los flujos no se pudieron guardar. \(error.localizedDescription)"
        }
    }

    var entradas: [String] {
        if case .funcion(let f) = seccion { return f.entradas }
        return ["pdf"]
    }

    /// Los archivos que le sirven a la función abierta.
    var utiles: [URL] { archivos.filter { entradas.contains($0.pathExtension.lowercased()) } }

    func agregar(_ urls: [URL]) {
        trabajo.fin = nil
        for u in urls where !archivos.contains(u) {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                let dentro = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []
                archivos += dentro.filter { entradas.contains($0.pathExtension.lowercased()) && !archivos.contains($0) }
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            } else {
                archivos.append(u)
            }
        }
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
                        let salida = Archivos.salida(para: carpeta.appendingPathComponent("Escaneado"), sufijo: "", extension: tipo == .pdf ? "pdf" : u.pathExtension, en: carpeta)
                        try FileManager.default.copyItem(at: u, to: salida)
                        return salida
                    })
                }
            }
            switch r {
            case .success(let u): nuevos.append(u)
            case .failure(let e): return trabajo.fin = .mal("No se pudo recibir lo escaneado. \(e.localizedDescription)")
            }
        }
        guard !nuevos.isEmpty else { return }
        if nuevos.contains(where: { !entradas.contains($0.pathExtension.lowercased()) }) {
            seccion = .funcion(nuevos.allSatisfy { $0.pathExtension == "pdf" } ? .ocr : .imagenesAPdf)
        }
        archivos += nuevos
        trabajo.fin = .bien(Resultado(archivos: nuevos))
    }

    func escogerArchivos(varios: Bool = true) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = varios
        p.canChooseDirectories = varios
        p.allowedContentTypes = entradas.compactMap { UTType(filenameExtension: $0) }
        p.prompt = "Agregar"
        if p.runModal() == .OK { agregar(p.urls) }
    }

    func correr(_ f: Funcion) {
        let (urls, o, d) = (utiles, opciones, destino)
        trabajo.correr { try await Ejecutor.correr(f, urls, o, en: d, $0) }
    }
}
