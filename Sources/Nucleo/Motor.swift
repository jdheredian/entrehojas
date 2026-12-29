import Compression
import CryptoKit
import Foundation
import JavaScriptCore

/// Corre el conversor de GenOffice dentro de la app, con el JavaScript que trae macOS. El conversor está en motor/
/// y se empaca en Recursos/Motor. No tiene cómo usar internet ni escribir archivos: solo lee las fuentes instaladas.
public final class Motor: @unchecked Sendable {
    enum Formato: String { case docx, xlsx, pptx }

    struct Pagina: Decodable {
        var page: Int
        var status: String
        var reason: String?
    }

    static let compartido = Motor(carpeta)
    static let carpeta: URL = {
        let dentro = Bundle.main.resourceURL?.appendingPathComponent("Motor")
        if let dentro, FileManager.default.fileExists(atPath: dentro.path) { return dentro }
        // En las pruebas no hay app armada y se usa la carpeta del proyecto.
        return URL(fileURLWithPath: #filePath).appendingPathComponent("../../../Recursos/Motor").standardizedFileURL
    }()
    public static var incluido: Bool {
        ["motor.js", "pdfium.wasm"].allSatisfy { FileManager.default.fileExists(atPath: carpeta.appendingPathComponent($0).path) }
    }

    private let origen: URL
    private let turno = NSLock()
    private var contexto: JSContext?
    private var falla: String?
    private var progreso: (Int, Int) -> Bool = { _, _ in true }
    private var idioma = Idioma.es

    init(_ origen: URL) { self.origen = origen }

    // MARK: Convertir

    func convertir(_ pdf: Data, a formato: Formato, _ idioma: Idioma = .es, _ p: Progreso) async throws -> (archivo: Data, paginas: [Pagina]) {
        let cancelado = Marca()
        return try await withTaskCancellationHandler {
            try await enHiloPropio {
                self.idioma = idioma
                self.progreso = { h, t in
                    p.informar(h, t)
                    return !cancelado.puesta
                }
                let c = try self.preparar("motor.js")
                let wasm: @convention(block) () -> JSValue? = { [origen = self.origen] in
                    (try? Data(contentsOf: origen.appendingPathComponent("pdfium.wasm"))).flatMap { Self.bytes($0, c)?.objectForKeyedSubscript("buffer") }
                }
                let args: [Any] = [formato.rawValue, Self.bytes(pdf, c)!, JSValue(object: wasm, in: c)!, idioma.rawValue]
                do {
                    let r = try self.esperar(c.objectForKeyedSubscript("convertir").call(withArguments: args), c)
                    guard let archivo = Self.datos(r.objectForKeyedSubscript("archivo")) else { throw ErrorPDF("El conversor no devolvió ningún archivo.") }
                    let paginas = r.objectForKeyedSubscript("paginas").toString() ?? "[]"
                    return (archivo, try JSONDecoder().decode([Pagina].self, from: Data(paginas.utf8)))
                } catch {
                    // Después de una falla la memoria del conversor puede quedar a medias, así que el siguiente empieza de cero.
                    self.contexto = nil
                    if cancelado.puesta { throw CancellationError() }
                    throw error
                }
            }
        } onCancel: { cancelado.puesta = true }
    }

    /// Corre un guion suelto y devuelve su resultado como texto. Sirve para probar el puente.
    func evaluar(_ archivo: URL, _ guion: String) async throws -> String {
        try await enHiloPropio {
            let c = try self.preparar(archivo.path)
            return try self.esperar(c.evaluateScript(guion), c).toString() ?? ""
        }
    }

    private final class Marca: @unchecked Sendable {
        private let llave = NSLock()
        private var valor = false
        var puesta: Bool {
            get { llave.withLock { valor } }
            set { llave.withLock { valor = newValue } }
        }
    }

    /// El conversor usa mucha recursión y no cabe en la pila de un hilo corriente. Solo hay un trabajo a la vez.
    private func enHiloPropio<T>(_ f: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            let h = Thread {
                self.turno.lock()
                defer { self.turno.unlock() }
                let r = autoreleasepool { Result { try f() } }
                c.resume(with: r)
            }
            h.stackSize = 64 << 20
            h.qualityOfService = .userInitiated
            h.start()
        }
    }

    // MARK: JavaScript

    private func preparar(_ guion: String) throws -> JSContext {
        if let contexto { return contexto }
        let url = guion.hasPrefix("/") ? URL(fileURLWithPath: guion) : origen.appendingPathComponent(guion)
        guard let c = JSContext(), let texto = try? String(contentsOf: url, encoding: .utf8) else { throw ErrorPDF("Falta el conversor en la app. Vuelve a instalarla.") }
        c.exceptionHandler = { [unowned self] _, e in
            falla = e.map { "\($0)" }
            #if DEBUG
            if let pila = e?.objectForKeyedSubscript("stack")?.toString() { falla? += "\n" + pila }
            #endif
        }
        ponerNativo(c)
        falla = nil
        c.evaluateScript(texto, withSourceURL: url)
        if let falla { throw ErrorPDF("El conversor no abrió. \(falla)") }
        contexto = c
        return c
    }

    /// Atiende los temporizadores hasta que la promesa termine.
    private func esperar(_ v: JSValue?, _ c: JSContext) throws -> JSValue {
        if let falla { self.falla = nil; throw ErrorPDF(texto: falla) }
        guard let v, v.hasProperty("then") else { return v ?? JSValue(undefinedIn: c) }
        var listo: JSValue?, error: String?
        let bien: @convention(block) (JSValue) -> Void = { listo = $0 }
        let mal: @convention(block) (JSValue) -> Void = { e in
            error = e.objectForKeyedSubscript("code").flatMap { $0.isString ? $0.toString() : nil } ?? "\(e)"
            #if DEBUG
            if let pila = e.objectForKeyedSubscript("stack")?.toString() { error? += "\n" + pila }
            #endif
        }
        v.invokeMethod("then", withArguments: [JSValue(object: bien, in: c)!, JSValue(object: mal, in: c)!])
        while listo == nil, error == nil {
            guard c.objectForKeyedSubscript("siguienteTurno").call(withArguments: []).toBool() else { break }
            if let falla { self.falla = nil; error = falla }
        }
        if let error { throw ErrorPDF(texto: Self.explicar(error)) }
        guard let listo else { throw ErrorPDF("El conversor se detuvo sin terminar.") }
        return listo
    }

    private static func explicar(_ e: String) -> String {
        switch e.split(separator: "\n").first.map(String.init) ?? e {
        case "password-required": tr("El PDF tiene contraseña. Usa primero Quitar contraseña.")
        case "corrupt": tr("El PDF está dañado. Usa primero Reparar.")
        case "unsupported": tr("El PDF usa una protección que el conversor no entiende.")
        default: tr("El conversor falló. \(e)")
        }
    }

    // MARK: Lo que Swift le presta al motor

    private static func bytes(_ d: Data, _ c: JSContext) -> JSValue? {
        let n = d.count, p = UnsafeMutableRawPointer.allocate(byteCount: max(1, n), alignment: 16)
        d.copyBytes(to: p.assumingMemoryBound(to: UInt8.self), count: n)
        guard let b = JSObjectMakeArrayBufferWithBytesNoCopy(c.jsGlobalContextRef, p, n, { p, _ in p?.deallocate() }, nil, nil),
              let a = JSObjectMakeTypedArrayWithArrayBuffer(c.jsGlobalContextRef, kJSTypedArrayTypeUint8Array, b, nil) else { return nil }
        return JSValue(jsValueRef: a, in: c)
    }

    private static func datos(_ v: JSValue?) -> Data? {
        guard let v, v.isObject, let c = v.context?.jsGlobalContextRef, JSValueGetTypedArrayType(c, v.jsValueRef, nil) == kJSTypedArrayTypeUint8Array,
              let o = JSValueToObject(c, v.jsValueRef, nil) else { return nil }
        let n = JSObjectGetTypedArrayByteLength(c, o, nil)
        guard n > 0 else { return Data() }
        guard let p = JSObjectGetTypedArrayBytesPtr(c, o, nil) else { return nil }
        return Data(bytes: p + JSObjectGetTypedArrayByteOffset(c, o, nil), count: n)
    }

    private func ponerNativo(_ c: JSContext) {
        let n = JSValue(newObjectIn: c)!
        func poner(_ nombre: String, _ f: Any) { n.setObject(f, forKeyedSubscript: nombre as NSString) }
        let codificar: (Data) -> JSValue? = { [unowned c] in Self.bytes($0, c) }

        let texto: @convention(block) (JSValue, String) -> String = { v, cod in
            let d = Self.datos(v) ?? Data()
            return cod == "utf-16le" ? String(data: d, encoding: .utf16LittleEndian) ?? "" : String(decoding: d, as: UTF8.self)
        }
        let aBytes: @convention(block) (String, String) -> JSValue? = { s, cod in codificar(cod == "utf-16le" ? s.data(using: .utf16LittleEndian)! : Data(s.utf8)) }
        let aBase64: @convention(block) (JSValue) -> String = { (Self.datos($0) ?? Data()).base64EncodedString() }
        let deBase64: @convention(block) (String) -> JSValue? = { s in
            var s = s.filter { !$0.isWhitespace && $0 != "=" }.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            s += String(repeating: "=", count: (4 - s.count % 4) % 4)
            return codificar(Data(base64Encoded: s) ?? Data())
        }
        let zlib: @convention(block) (String, JSValue, Int) -> JSValue? = { [unowned c] como, v, maximo in
            guard let d = Self.datos(v) else { return nil }
            let r: Data? = switch como {
            case "comprimir": Filtros.desinflar(d, nivel: 6)
            case "inflar": Filtros.inflar(d)
            case "inflarCrudo": Filtros.inflarCrudo(d)
            case "gzip": Filtros.inflarGzip(d)
            default: Self.brotli(d)
            }
            guard let r, maximo < 0 || r.count <= maximo else { return JSValue(nullIn: c) }
            return codificar(r)
        }
        let sha: @convention(block) (JSValue) -> String = { SHA256.hash(data: Self.datos($0) ?? Data()).map { String(format: "%02x", $0) }.joined() }
        let azar: @convention(block) (Int) -> JSValue? = { n in codificar(Data((0..<n).map { _ in UInt8.random(in: 0...255) })) }
        let uuid: @convention(block) () -> String = { UUID().uuidString.lowercased() }
        let reloj: @convention(block) () -> Double = { ProcessInfo.processInfo.systemUptime * 1000 }
        let casa: @convention(block) () -> String = { NSHomeDirectory() }
        let aviso: @convention(block) (String) -> Void = { s in
            #if DEBUG
            FileHandle.standardError.write(Data("motor: \(s)\n".utf8))
            #endif
        }

        let estado: @convention(block) (String) -> Any? = { r in
            guard let a = try? FileManager.default.attributesOfItem(atPath: (r as NSString).resolvingSymlinksInPath) else { return NSNull() }
            return ["size": a[.size] ?? 0, "mtimeMs": ((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000, "carpeta": a[.type] as? FileAttributeType == .typeDirectory]
        }
        let listar: @convention(block) (String) -> Any? = { r in
            guard let l = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: r), includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return NSNull() }
            return l.map { u in
                let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return ["name": u.lastPathComponent, "carpeta": v?.isDirectory ?? false, "enlace": v?.isSymbolicLink ?? false] as [String: Any]
            }
        }
        let leer: @convention(block) (String, Int, Int) -> JSValue? = { [unowned c] r, desde, largo in
            // El motor solo tiene motivo para leer fuentes.
            guard ["ttf", "otf", "ttc", "otc"].contains((r as NSString).pathExtension.lowercased()), let f = FileHandle(forReadingAtPath: r) else { return JSValue(nullIn: c) }
            defer { try? f.close() }
            guard (try? f.seek(toOffset: UInt64(max(0, desde)))) != nil else { return JSValue(nullIn: c) }
            let d = largo < 0 ? try? f.readToEnd() : try? f.read(upToCount: largo)
            return codificar(d ?? Data())
        }

        let avance: @convention(block) (Int, Int) -> Bool = { [unowned self] h, t in progreso(h, t) }
        let ocr: @convention(block) (JSValue) -> Any? = { [unowned self] v in
            guard let d = Self.datos(v), let img = Imagenes.abrir(d), let r = try? Ocr.leer(img, idioma) else { return NSNull() }
            return ["paperShare": Ocr.papel(img), "lines": r.map { l in
                ["text": l.texto, "confidence": l.confianza, "box": ["x0": l.caja.minX, "y0": l.caja.minY, "x1": l.caja.maxX, "y1": l.caja.maxY]] as [String: Any]
            }] as [String: Any]
        }

        for (k, f) in [("texto", texto), ("bytes", aBytes), ("aBase64", aBase64), ("deBase64", deBase64), ("zlib", zlib), ("sha256", sha), ("azar", azar),
                       ("uuid", uuid), ("reloj", reloj), ("casa", casa), ("aviso", aviso), ("estado", estado), ("listar", listar), ("leer", leer),
                       ("progreso", avance), ("ocr", ocr)] as [(String, Any)] { poner(k, f) }
        c.setObject(n, forKeyedSubscript: "nativo" as NSString)
    }

    private static func brotli(_ d: Data) -> Data? {
        var i = d.startIndex, r = Data()
        let filtro = try? InputFilter(.decompress, using: .brotli) { n -> Data? in
            guard i < d.endIndex else { return nil }
            defer { i = min(d.endIndex, i + n) }
            return d[i..<min(d.endIndex, i + n)]
        }
        while let t = try? filtro?.readData(ofLength: 1 << 16), !t.isEmpty { r += t }
        return r.isEmpty ? nil : r
    }
}
