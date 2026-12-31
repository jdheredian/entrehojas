import CryptoKit
import Foundation

/// Baja y quita los programas que la app usa y que no pueden venir adentro. Solo lo hace cuando la persona lo pide, y no envía ningún archivo.
/// Cada programa queda completo en su propia carpeta, sin tocar el resto del Mac, así que desinstalarlo es borrar esa carpeta.
public struct Instalador: Sendable {
    public static let app = Instalador(base: URL.applicationSupportDirectory.appendingPathComponent("Entrehojas/programas"))

    let base: URL

    public enum Paso: Sendable, Equatable { case bajando, comprobando, instalando, bajandoModelo }
    /// En qué va la instalación. Los bytes solo cuentan mientras se baja algo.
    public struct Avance: Sendable, Equatable {
        public let paso: Paso
        public var hecho: Int64
        public var total: Int64

        public init(paso: Paso, hecho: Int64 = 0, total: Int64 = 0) { (self.paso, self.hecho, self.total) = (paso, hecho, total) }
    }
    public typealias Avisar = @Sendable (Avance) -> Void

    /// Un archivo con su suma SHA-256, que se comprueba antes de abrirlo. Si no coincide con la de esta versión, no se usa.
    struct Archivo { let url: String, bytes: Int64, suma: String }

    struct Receta {
        let archivos: [Archivo]
        /// Lo que hay que tener libre, con lo que se baja y lo que ocupa después.
        let espacio: Int64
        /// Deja el programa listo en su carpeta con los archivos bajados, que vienen en el mismo orden.
        let armar: @Sendable (_ carpeta: URL, _ bajados: [URL], _ avisar: @escaping Avisar) async throws -> Void
    }

    // MARK: Dónde queda

    func carpeta(_ e: Externo) -> URL { base.appendingPathComponent(e.rawValue) }
    /// Esta marca se escribe al final. Sin ella la instalación quedó a medias y no se usa.
    private func marca(_ e: Externo) -> URL { carpeta(e).appendingPathComponent("listo") }
    public func esta(_ e: Externo) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: marca(e).path) && fm.isExecutableFile(atPath: carpeta(e).appendingPathComponent(e.dentro).path)
    }
    func programa(_ e: Externo) -> URL? { esta(e) ? carpeta(e).appendingPathComponent(e.dentro) : nil }

    /// Cuánto ocupa en el disco, con sus modelos.
    public func peso(_ e: Externo) -> Int64 { Self.peso(carpeta(e)) }

    static func peso(_ carpeta: URL) -> Int64 {
        let claves: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let todos = FileManager.default.enumerator(at: carpeta, includingPropertiesForKeys: Array(claves)) else { return 0 }
        return todos.reduce(0) { n, u in
            let v = try? (u as? URL)?.resourceValues(forKeys: claves)
            return n + (v?.isRegularFile == true ? Int64(v?.totalFileAllocatedSize ?? 0) : 0)
        }
    }

    // MARK: Instalar y quitar

    public func instalar(_ e: Externo, _ avisar: @escaping Avisar) async throws { try await instalar(e, .de(e), avisar) }

    func instalar(_ e: Externo, _ receta: Receta, _ avisar: @escaping Avisar) async throws {
        let fm = FileManager.default, c = carpeta(e)
        // Lo que haya quedado de un intento anterior no sirve.
        try quitar(e)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        if let libre = try? base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, libre < receta.espacio {
            throw ErrorPDF("Faltan \(ByteCountFormatter.string(fromByteCount: receta.espacio - libre, countStyle: .file)) libres en el disco para instalar \(e.nombre).")
        }
        try fm.createDirectory(at: c, withIntermediateDirectories: true)
        do {
            let total = receta.archivos.reduce(0) { $0 + $1.bytes }
            var bajados: [URL] = [], antes: Int64 = 0
            for (i, a) in receta.archivos.enumerated() {
                let llevaba = antes, aqui = c.appendingPathComponent("bajado-\(i)-\(URL(string: a.url)!.lastPathComponent)")
                avisar(Avance(paso: .bajando, hecho: llevaba, total: total))
                try await Bajada().bajar(URL(string: a.url)!, a: aqui) { avisar(Avance(paso: .bajando, hecho: llevaba + $0, total: total)) }
                avisar(Avance(paso: .comprobando))
                guard try Self.suma(aqui) == a.suma else {
                    throw ErrorPDF("\(aqui.lastPathComponent.split(separator: "-", maxSplits: 2).last ?? "") no llegó igual a como lo publicaron, así que no se instaló.")
                }
                bajados.append(aqui)
                antes += a.bytes
            }
            avisar(Avance(paso: .instalando))
            try await receta.armar(c, bajados, avisar)
            for u in bajados { try? fm.removeItem(at: u) }
            guard fm.isExecutableFile(atPath: c.appendingPathComponent(e.dentro).path) else { throw ErrorPDF("\(e.nombre) no quedó completo, así que no se instaló.") }
            // Antes de darlo por instalado se abre una vez.
            _ = try await Externo.correr(c.appendingPathComponent(e.dentro), ["--version"])
            try Data().write(to: marca(e))
        } catch {
            try? quitar(e)
            throw error
        }
    }

    /// Borra solo lo que instaló la app. Lo que la persona instaló por su cuenta no se toca.
    public func quitar(_ e: Externo) throws {
        let c = carpeta(e)
        guard FileManager.default.fileExists(atPath: c.path) else { return }
        // La marca se va primero. Si la app se cierra mientras borra, lo que queda no pasa por instalado y se termina de borrar al abrirla.
        try? FileManager.default.removeItem(at: marca(e))
        // Ollama sigue abierto después de usarse, así que primero se cierra lo que salió de esta carpeta. Si se canceló la
        // instalación de LibreOffice, también puede haber quedado su disco.
        for (programa, argumentos) in [("/usr/bin/pkill", ["-f", NSRegularExpression.escapedPattern(for: c.path + "/")]), ("/usr/bin/hdiutil", ["detach", c.appendingPathComponent("disco").path, "-force"])] {
            if programa.hasSuffix("hdiutil"), !FileManager.default.fileExists(atPath: argumentos[1]) { continue }
            let p = Process()
            (p.executableURL, p.arguments, p.standardOutput, p.standardError) = (URL(fileURLWithPath: programa), argumentos, FileHandle.nullDevice, FileHandle.nullDevice)
            try? p.run()
            p.waitUntilExit()
        }
        do { try FileManager.default.removeItem(at: c) } catch { throw ErrorPDF("No se pudo quitar \(e.nombre). \(error.localizedDescription)") }
    }

    /// La versión 0.1.5 dejaba LibreOffice con otro nombre. Se le cambia para que no haya que bajarlo otra vez.
    public func mudar() {
        let c = carpeta(.libreOffice)
        try? FileManager.default.moveItem(at: c.appendingPathComponent("LibreOffice.app"), to: c.appendingPathComponent("LibreOffice"))
    }

    /// Borra lo que quedó a medias si la app se cerró mientras instalaba.
    public func limpiar() {
        for e in Externo.allCases where !esta(e) { try? quitar(e) }
    }

    static func suma(_ url: URL) throws -> String {
        let f = try FileHandle(forReadingFrom: url)
        defer { try? f.close() }
        var h = SHA256()
        while let d = try autoreleasepool(invoking: { try f.read(upToCount: 4 << 20) }), !d.isEmpty { h.update(data: d) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Baja un archivo y dice cuánto va. Se cancela con la tarea.
private final class Bajada: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var salida: FileHandle!, avance: (@Sendable (Int64) -> Void)!, fin: CheckedContinuation<Void, Error>?, falla: Error?
    private var llega: Int64 = 0, ultimo = Date.distantPast

    func bajar(_ url: URL, a archivo: URL, _ avance: @escaping @Sendable (Int64) -> Void) async throws {
        // Se escribe de una vez en la carpeta del programa. Las descargas de macOS van a la carpeta temporal y al cancelarlas pueden quedar ahí.
        try Data().write(to: archivo)
        (salida, self.avance) = (try FileHandle(forWritingTo: archivo), avance)
        defer { try? salida.close() }
        // Sin caché ni cookies, para no dejar rastro en ninguna parte.
        let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil), t = s.dataTask(with: url)
        defer { s.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                fin = c
                t.resume()
            }
        } onCancel: { t.cancel() }
    }

    func urlSession(_: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse) async -> URLSession.ResponseDisposition {
        guard let h = r as? HTTPURLResponse, h.statusCode != 200 else { return .allow }
        falla = ErrorPDF("\(t.originalRequest?.url?.host() ?? "") respondió con el error \(h.statusCode). Prueba más tarde.")
        return .cancel
    }

    func urlSession(_: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        do { try salida.write(contentsOf: d) } catch {
            falla = falla ?? error
            return t.cancel()
        }
        llega += Int64(d.count)
        guard Date().timeIntervalSince(ultimo) > 0.2 else { return }
        ultimo = Date()
        avance(llega)
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if falla == nil, let e {
            let cancelada = (e as? URLError)?.code == .cancelled
            falla = cancelada ? CancellationError() : ErrorPDF("No se pudo bajar de \(task.originalRequest?.url?.host() ?? ""). \(e.localizedDescription)")
        }
        if let falla { fin?.resume(throwing: falla) } else { fin?.resume() }
        fin = nil
    }
}

// MARK: Cada programa

extension Externo {
    /// Dónde está el programa adentro de la carpeta en que lo deja la app.
    var dentro: String {
        switch self {
        case .ghostscript: "bin/gs"
        case .libreOffice: "LibreOffice/Contents/MacOS/soffice"
        case .docling: "bin/docling"
        case .ollama: "ollama"
        }
    }

    /// De quién se baja, para que la persona lo sepa antes de instalar.
    public var origen: String {
        switch self {
        case .ghostscript: "conda-forge"
        case .libreOffice: "The Document Foundation"
        case .docling: tr("GitHub, PyPI y Hugging Face")
        case .ollama: tr("GitHub y Ollama")
        }
    }

    /// Lo que se baja en total, con los modelos. Lo de Docling es la suma de sus librerías, Python y sus dos modelos.
    public var descarga: Int64 {
        let modelos: Int64 = switch self {
        case .docling: 318_000_000 + Instalador.Receta.modelosDeDocling
        case .ollama: Resumir.modeloSugerido.bytes
        default: 0
        }
        return Instalador.Receta.de(self).archivos.reduce(modelos) { $0 + $1.bytes }
    }
}

/// Las sumas y las versiones se cambian juntas, con cada versión de la app. scripts/programas.sh dice si hay una más nueva.
extension Instalador.Receta {
    private typealias A = Instalador.Archivo
    private static let mega: Int64 = 1_000_000

    static func de(_ e: Externo) -> Self {
        switch e {
        case .ghostscript: ghostscript
        case .libreOffice: libreOffice
        case .docling: docling
        case .ollama: ollama
        }
    }

    private static func orden(_ programa: String, _ argumentos: [String], _ entorno: [String: String] = [:]) async throws {
        _ = try await Externo.correr(URL(fileURLWithPath: programa), argumentos, entorno: entorno)
    }

    private static let libreOffice = Self(
        archivos: [A(url: "https://download.documentfoundation.org/libreoffice/stable/26.8.4/mac/aarch64/LibreOffice_26.8.4_MacOS_aarch64.dmg",
                     bytes: 301_958_954, suma: "1629464ee5531ffc20f22a9136ec0161931de99d79ca0013e5cab547117dcf5d")],
        espacio: 1300 * mega
    ) { c, bajados, _ in
        let disco = c.appendingPathComponent("disco"), app = c.appendingPathComponent("LibreOffice")
        try FileManager.default.createDirectory(at: disco, withIntermediateDirectories: true)
        try await orden("/usr/bin/hdiutil", ["attach", bajados[0].path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", disco.path])
        // Con el nombre terminado en .app, macOS lo ofrece en "Abrir con" como si la persona lo hubiera instalado.
        try await orden("/usr/bin/ditto", [disco.appendingPathComponent("LibreOffice.app").path, app.path])
        try await orden("/usr/bin/hdiutil", ["detach", disco.path, "-force"])
        try? FileManager.default.removeItem(at: disco)
        // La firma tiene que ser la de The Document Foundation.
        try await orden("/usr/bin/codesign", ["--verify", "--strict", "-R=anchor apple generic and certificate leaf[subject.OU] = \"7P5S3ZLCN7\"", app.path])
    }

    private static let ghostscript = Self(
        archivos: [A(url: "https://github.com/mamba-org/micromamba-releases/releases/download/2.10.0-1/micromamba-osx-arm64",
                     bytes: 15_654_896, suma: "488515013ecdeb3756bb81439a58d612866abecd0b3f3bbbc69de5e31a04efff"),
                   A(url: "https://conda.anaconda.org/conda-forge/osx-arm64/ghostscript-10.08.0-h61c1aad_0.conda",
                     bytes: 60_199_716, suma: "2ca00e06d29b124d859c7690d892a7a122b7e87f45d455e8d6a85cf4f7916d1a"),
                   A(url: "https://conda.anaconda.org/conda-forge/osx-arm64/libcxx-22.1.8-h55c6f16_1.conda",
                     bytes: 573_006, suma: "03966d2a3b8e314421fc775af491b8c844ae0288532191cd89d0603f7a22381b")],
        espacio: 400 * mega
    ) { c, bajados, _ in
        // macOS no abre los paquetes de conda-forge. Micromamba los abre y después se borra con lo demás que se bajó.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bajados[0].path)
        let suelto = c.appendingPathComponent("suelto"), entorno = ["MAMBA_ROOT_PREFIX": suelto.path, "HOME": suelto.path]
        for (i, paquete) in bajados.dropFirst().enumerated() {
            let aqui = suelto.appendingPathComponent("\(i)")
            try FileManager.default.createDirectory(at: suelto, withIntermediateDirectories: true)
            try await orden(bajados[0].path, ["package", "extract", paquete.path, aqui.path], entorno)
            try await orden("/usr/bin/ditto", [aqui.path, c.path])
        }
        try FileManager.default.removeItem(at: suelto)
    }

    private static let ollama = Self(
        archivos: [A(url: "https://github.com/ollama/ollama/releases/download/v0.40.26/ollama-darwin.tgz",
                     bytes: 199_141_603, suma: "9398294c675959cbe0e01aa87682dc01efd36a38d307eaa7ce1ba4bae040ab3c")],
        espacio: 6500 * mega
    ) { c, bajados, _ in
        try await orden("/usr/bin/tar", ["-xzf", bajados[0].path, "-C", c.path])
    }

    static let modelosDeDocling: Int64 = 701_229_871

    private static let docling = Self(
        archivos: [A(url: "https://github.com/astral-sh/uv/releases/download/0.14.0/uv-aarch64-apple-darwin.tar.gz",
                     bytes: 14_761_448, suma: "9f29a3f22aff771cb5695eb5e3f77e359177e6d09ea0278b0aa3928ec6b63fb1")],
        espacio: 4000 * mega
    ) { c, bajados, avisar in
        // uv baja Python y las librerías de Docling, comprueba la suma de cada una y las deja en esta carpeta.
        let uv = c.appendingPathComponent("uv"), temporal = c.appendingPathComponent("temporal")
        try FileManager.default.createDirectory(at: uv, withIntermediateDirectories: true)
        try await orden("/usr/bin/tar", ["-xzf", bajados[0].path, "-C", uv.path, "--strip-components", "1"])
        try await orden(uv.appendingPathComponent("uv").path, ["tool", "install", "docling==2.159.2", "--with", "ocrmac==1.0.1", "--python", "3.12"], [
            "UV_TOOL_DIR": c.appendingPathComponent("librerias").path, "UV_TOOL_BIN_DIR": c.appendingPathComponent("bin").path,
            "UV_PYTHON_INSTALL_DIR": c.appendingPathComponent("python").path, "UV_PYTHON_PREFERENCE": "only-managed",
            "UV_PYTHON_INSTALL_BIN": "0", "UV_CACHE_DIR": temporal.path, "UV_NO_CONFIG": "1", "UV_EXCLUDE_NEWER": "2026-12-30T00:00:00Z",
        ])
        // Quien baja los modelos no dice cuánto va, así que se mira cuánto pesa la carpeta.
        let modelos = c.appendingPathComponent("modelos")
        avisar(.init(paso: .bajandoModelo, total: modelosDeDocling))
        let mirar = Task {
            while true {
                try await Task.sleep(for: .seconds(1))
                avisar(.init(paso: .bajandoModelo, hecho: Instalador.peso(modelos), total: modelosDeDocling))
            }
        }
        defer { mirar.cancel() }
        try await orden(c.appendingPathComponent("bin/docling-tools").path, ["models", "download", "-q", "-o", modelos.path, "layout", "tableformer"],
                        ["HF_HOME": temporal.path, "HF_HUB_DISABLE_TELEMETRY": "1"])
        for x in [temporal, uv] { try? FileManager.default.removeItem(at: x) }
    }
}
