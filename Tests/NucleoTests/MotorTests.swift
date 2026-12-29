import Foundation
@testable import Nucleo
import Testing

/// El puente entre Swift y el conversor, sin el conversor.
@Suite struct PuenteTests {
    private func js(_ guion: String) async throws -> String {
        let motor = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../motor").standardizedFileURL
        return try await Motor(motor).evaluar(motor.appendingPathComponent("base.js"), guion)
    }

    @Test func textosYBytes() async throws {
        #expect(try await js("new TextDecoder().decode(new TextEncoder().encode('Ñandú 😀 $450.000'))") == "Ñandú 😀 $450.000")
        #expect(try await js("atob(btoa('hola')) + Buffer.from('café').toString('base64') + Buffer.from('Y2Fmw6k=', 'base64').toString('utf8')") == "holaY2Fmw6k=café")
        #expect(try await js("Buffer.from([0x61, 0, 0xf1, 0]).toString('utf16le') + Buffer.from([0xf1]).toString('latin1')") == "aññ")
        #expect(try await js("const b = Buffer.alloc(8); b.writeUInt32BE(0xdeadbeef, 2); [b.readUInt16BE(2), b.readInt16BE(4), b.subarray(2, 4).readUInt16LE(0), b.subarray(2) instanceof Buffer].join()") == "57005,-16657,44510,true")
    }

    @Test func comprimirYResumen() async throws {
        #expect(try await js("const t = Buffer.from('abc'.repeat(5000)), z = nodo.zlib.deflateSync(t); [z.length < 200, nodo.zlib.inflateSync(z).equals(t), nodo.zlib.inflateRawSync(z.subarray(2)).equals(t)].join()") == "true,true,true")
        // "hola hola" comprimido con brotli.
        #expect(try await js("nodo.zlib.brotliDecompressSync(Buffer.from('CwSAaG9sYSBob2xhAw==', 'base64')).toString('utf8')") == "hola hola")
        #expect(try await js("nodo.crypto.createHash('sha256').update('abc').digest('hex').slice(0, 16)") == "ba7816bf8f01cfea")
    }

    @Test func archivosDeFuentes() async throws {
        #expect(try await js("""
        const r = '/System/Library/Fonts/Helvetica.ttc', d = nodo.fs.openSync(r), b = Buffer.alloc(4)
        nodo.fs.readSync(d, b, 0, 4, 0)
        ;[b.toString('latin1'), nodo.fs.statSync(r).isFile(), nodo.fs.readdirSync('/System/Library/Fonts', { withFileTypes: true }).some((e) => e.name === 'Helvetica.ttc' && e.isFile())].join()
        """) == "ttcf,true,true")
        // Solo puede leer fuentes.
        #expect(try await js("try { nodo.fs.readFileSync('/etc/hosts'); 'leyó' } catch (e) { e.code }") == "ENOENT")
    }

    @Test func promesasTurnosYErrores() async throws {
        #expect(try await js("new Promise((r) => setTimeout(() => setImmediate(() => r('listo')), 50))") == "listo")
        await #expect(throws: ErrorPDF.self) { _ = try await js("Promise.reject(new Error('no salió'))") }
        await #expect(throws: ErrorPDF.self) { _ = try await js("new Promise(() => {})") }
        await #expect(throws: ErrorPDF.self) { _ = try await js("noExiste()") }
    }
}

@Suite struct AOfficeTests {
    @Test func avisosPorPagina() {
        func p(_ n: Int, _ e: String) -> Motor.Pagina { .init(page: n, status: e) }
        #expect(AOffice.avisos([p(1, "ok"), p(2, "ok")], .docx).isEmpty)
        #expect(AOffice.avisos([p(1, "ok"), p(2, "ocr"), p(3, "degraded"), p(4, "degraded"), p(5, "degraded")], .docx) == [
            "Páginas escaneadas con texto que hay que revisar contra el original: 2.",
            "Páginas que quedaron como imagen porque su diseño no se podía reconstruir bien: 3, 4, 5.",
        ])
        #expect(AOffice.avisos([p(1, "scanned"), p(2, "scanned")], .xlsx) == ["Páginas que no se pudieron pasar a celdas porque no se reconoció su texto: 1, 2."])
    }
}
