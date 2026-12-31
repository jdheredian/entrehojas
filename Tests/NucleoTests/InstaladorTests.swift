import Foundation
import Testing
@testable import Nucleo

/// Instala un programa de mentira desde un archivo del disco, para no bajar nada.
@Suite struct InstaladorTests {
    private final class Pasos: @unchecked Sendable {
        private let candado = NSLock()
        private var vistos: [Instalador.Avance] = []
        func sumar(_ a: Instalador.Avance) { candado.withLock { vistos.append(a) } }
        var todos: [Instalador.Avance] { candado.withLock { vistos } }
    }

    private func receta(_ u: URL, suma: String? = nil, espacio: Int64 = 1, armar: (@Sendable (URL, [URL], Instalador.Avisar) async throws -> Void)? = nil) throws -> Instalador.Receta {
        let bytes = Int64(try Data(contentsOf: u).count)
        return .init(archivos: [.init(url: u.absoluteString, bytes: bytes, suma: try suma ?? Instalador.suma(u))], espacio: espacio, armar: armar ?? { c, bajados, _ in
            let gs = c.appendingPathComponent("bin/gs")
            try FileManager.default.createDirectory(at: gs.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: bajados[0], to: gs)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gs.path)
        })
    }

    /// Así se abre Ollama. Se cierra al cortar el tubo, que es lo que pasa cuando la app termina, aunque se cierre a la fuerza.
    @Test func loQueAbreLaAppSeCierraConElla() async throws {
        let t = try Taller(), anota = t.carpeta.appendingPathComponent("numero (1).txt")
        let u = try t.escribir("programa \"raro\".sh", Data("#!/bin/sh\necho $$ $1 $PRUEBA > \"$2\"\nexec sleep 60\n".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path)
        let tubo = try Externo.mientrasViva(u, ["serve", anota.path], entorno: ["PRUEBA": "sí"])
        func esperar(_ pasa: () -> Bool) async throws -> Bool {
            for _ in 0..<100 where !pasa() { try await Task.sleep(for: .milliseconds(50)) }
            return pasa()
        }
        let texto = { (try? String(contentsOf: anota, encoding: .utf8)) ?? "" }
        #expect(try await esperar { texto().hasSuffix("serve sí\n") })
        let pid = try #require(Int32(texto().prefix { $0.isNumber }))
        try await Task.sleep(for: .milliseconds(300))
        #expect(kill(pid, 0) == 0, "Tiene que seguir abierto mientras la app lo esté")
        try tubo.close()
        #expect(try await esperar { kill(pid, 0) != 0 }, "Tiene que cerrarse con la app")
    }

    @Test func instalarYQuitar() async throws {
        let t = try Taller(), fm = FileManager.default, i = Instalador(base: t.carpeta.appendingPathComponent("Programas de (prueba)"))
        // El programa queda corriendo si no recibe --version, como Ollama.
        let u = try t.escribir("programa.sh", Data("#!/bin/sh\nif [ \"$1\" = --version ]; then echo 1.0; else sleep 60; fi\n".utf8)), pasos = Pasos()
        #expect(!i.esta(.ghostscript) && i.programa(.ghostscript) == nil && i.peso(.ghostscript) == 0)
        try await i.instalar(.ghostscript, try receta(u)) { pasos.sumar($0) }
        let gs = try #require(i.programa(.ghostscript))
        #expect(i.esta(.ghostscript) && fm.isExecutableFile(atPath: gs.path) && i.peso(.ghostscript) > 0)
        #expect(pasos.todos.map(\.paso).filter { $0 != .bajando } == [.comprobando, .instalando] && pasos.todos[0].total > 0)
        // Lo que se bajó se borra al terminar.
        #expect(try fm.contentsOfDirectory(atPath: i.carpeta(.ghostscript).path).sorted() == ["bin", "listo"])

        // Quitarlo lo cierra y no toca lo que hay al lado.
        let vecino = i.base.appendingPathComponent("vecino.txt"), p = Process()
        try Data("sigue".utf8).write(to: vecino)
        (p.executableURL, p.arguments) = (URL(fileURLWithPath: "/bin/sh"), [gs.path])
        try p.run()
        try await Task.sleep(for: .milliseconds(300))
        #expect(p.isRunning)
        i.limpiar()
        #expect(i.esta(.ghostscript) && p.isRunning)
        try i.quitar(.ghostscript)
        p.waitUntilExit()
        #expect(p.terminationReason == .uncaughtSignal && !fm.fileExists(atPath: i.carpeta(.ghostscript).path) && fm.fileExists(atPath: vecino.path))
        // Quitar algo que no está no es un error.
        try i.quitar(.ghostscript)

        // Si se interrumpe a la mitad, lo que quedó no pasa por instalado y se borra al volver a abrir la app.
        try await i.instalar(.ghostscript, try receta(u)) { _ in }
        try fm.setAttributes([.immutable: true], ofItemAtPath: gs.path)
        #expect(throws: ErrorPDF.self) { try i.quitar(.ghostscript) }
        #expect(!i.esta(.ghostscript) && fm.fileExists(atPath: gs.path))
        try fm.setAttributes([.immutable: false], ofItemAtPath: gs.path)
        i.limpiar()
        #expect(!fm.fileExists(atPath: i.carpeta(.ghostscript).path))
        // Tampoco sirve una carpeta con la marca y sin el programa.
        try await i.instalar(.ghostscript, try receta(u)) { _ in }
        try fm.removeItem(at: gs)
        #expect(!i.esta(.ghostscript))
        i.limpiar()
        #expect(!fm.fileExists(atPath: i.carpeta(.ghostscript).path))
    }

    @Test func instalacionesQueFallan() async throws {
        let t = try Taller(), fm = FileManager.default, i = Instalador(base: t.carpeta.appendingPathComponent("programas"))
        let u = try t.escribir("programa.sh", Data("#!/bin/sh\necho 1.0\n".utf8)), otra = String(repeating: "0", count: 64)
        await #expect(throws: ErrorPDF("programa.sh no llegó igual a como lo publicaron, así que no se instaló.")) { try await i.instalar(.ghostscript, try receta(u, suma: otra)) { _ in } }
        await #expect(throws: ErrorPDF("Ghostscript no quedó completo, así que no se instaló.")) { try await i.instalar(.ghostscript, try receta(u) { _, _, _ in }) { _ in } }
        await #expect(throws: ErrorPDF.self) { try await i.instalar(.ghostscript, try receta(u, espacio: .max / 2)) { _ in } }
        // Un programa que no abre no se da por instalado.
        let malo = try t.escribir("malo.sh", Data("#!/bin/sh\nexit 3\n".utf8))
        await #expect(throws: ErrorPDF.self) { try await i.instalar(.ghostscript, try receta(malo)) { _ in } }
        let falta = Instalador.Receta(archivos: [.init(url: t.carpeta.appendingPathComponent("nada").absoluteString, bytes: 1, suma: otra)], espacio: 1) { _, _, _ in }
        await #expect(throws: ErrorPDF.self) { try await i.instalar(.ghostscript, falta) { _ in } }
        #expect(!fm.fileExists(atPath: i.carpeta(.ghostscript).path))

        // Al cancelar se detiene lo que esté corriendo y no queda nada.
        let lenta = try receta(u) { c, _, _ in _ = try await Externo.correr(URL(fileURLWithPath: "/bin/sleep"), ["60"]) }
        let tarea = Task { try await i.instalar(.ghostscript, lenta) { _ in } }, inicio = Date()
        try await Task.sleep(for: .milliseconds(500))
        tarea.cancel()
        await #expect(throws: CancellationError.self) { try await tarea.value }
        #expect(Date().timeIntervalSince(inicio) < 10 && !fm.fileExists(atPath: i.carpeta(.ghostscript).path))

        // Mientras se baja, todo está en la carpeta del programa, y al cancelar tampoco queda nada en la temporal.
        func sueltas() throws -> Set<String> { Set(try fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path).filter { $0.hasPrefix("CFNetworkDownload") }) }
        func servir(_ estado: String, _ puerto: Int) async throws -> (Process, Instalador.Receta) {
            let p = Process(), responde = "printf 'HTTP/1.1 \(estado)\\r\\nContent-Length: 90000000\\r\\n\\r\\n'; head -c 3000000 /dev/zero; sleep 10"
            (p.executableURL, p.arguments) = (URL(fileURLWithPath: "/bin/sh"), ["-c", "(\(responde)) | /usr/bin/nc -l 127.0.0.1 \(puerto) > /dev/null"])
            try p.run()
            try await Task.sleep(for: .milliseconds(500))
            return (p, .init(archivos: [.init(url: "http://127.0.0.1:\(puerto)/grande.zip", bytes: 90_000_000, suma: otra)], espacio: 1) { _, _, _ in })
        }
        let puerto = Int.random(in: 20000...60000), antes = try sueltas(), (servidor, grande) = try await servir("200 OK", puerto)
        defer { servidor.terminate() }
        let baja = Task { try await i.instalar(.ghostscript, grande) { _ in } }
        try await Task.sleep(for: .seconds(1))
        #expect(i.peso(.ghostscript) > 1_000_000)
        #expect(try sueltas() == antes)
        baja.cancel()
        await #expect(throws: CancellationError.self) { try await baja.value }
        #expect(try !fm.fileExists(atPath: i.carpeta(.ghostscript).path) && sueltas() == antes)
        let (caido, conError) = try await servir("503 Service Unavailable", puerto + 1)
        defer { caido.terminate() }
        await #expect(throws: ErrorPDF("127.0.0.1 respondió con el error 503. Prueba más tarde.")) { try await i.instalar(.ghostscript, conError) { _ in } }

        // Si la app se cerró a media instalación, lo que quedó se borra al abrirla.
        try fm.createDirectory(at: i.carpeta(.docling), withIntermediateDirectories: true)
        i.limpiar()
        #expect(!fm.fileExists(atPath: i.carpeta(.docling).path))
    }

    /// Quien instaló LibreOffice con la 0.1.5 lo conserva, con el nombre nuevo.
    @Test func laInstalacionAnteriorDeLibreOfficeSirve() throws {
        let t = try Taller(), fm = FileManager.default, i = Instalador(base: t.carpeta.appendingPathComponent("programas"))
        let c = i.carpeta(.libreOffice), viejo = c.appendingPathComponent("LibreOffice.app/Contents/MacOS/soffice")
        try fm.createDirectory(at: viejo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: viejo)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: viejo.path)
        try Data().write(to: c.appendingPathComponent("listo"))
        #expect(!i.esta(.libreOffice))
        i.mudar()
        i.limpiar()
        #expect(i.programa(.libreOffice)?.path.hasSuffix("libreOffice/LibreOffice/Contents/MacOS/soffice") == true)
        // Si ya tiene el nombre nuevo, no pasa nada.
        i.mudar()
        #expect(try i.esta(.libreOffice) && fm.contentsOfDirectory(atPath: c.path).sorted() == ["LibreOffice", "listo"])
    }

    /// Las direcciones y las sumas tienen la forma correcta. Que coincidan con lo publicado lo dice scripts/programas.sh.
    @Test func recetas() {
        for e in Externo.allCases {
            let r = Instalador.Receta.de(e)
            #expect(!r.archivos.isEmpty && r.espacio > r.archivos.reduce(0) { $0 + $1.bytes } && e.descarga > 0)
            #expect(r.archivos.allSatisfy { $0.url.hasPrefix("https://") && URL(string: $0.url) != nil && $0.suma.count == 64 && $0.suma.allSatisfy(\.isHexDigit) })
        }
    }
}
