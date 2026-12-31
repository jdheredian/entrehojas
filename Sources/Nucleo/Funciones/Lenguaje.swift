import CoreText
import Foundation
import FoundationModels
import PDFKit
import Synchronization
import Translation

public enum Traducir {
    /// Un párrafo de una página, con sus renglones.
    struct Parrafo {
        var renglones: [Renglon]
        var caja: CGRect { renglones.reduce(CGRect.null) { $0.union($1.caja) } }
        var texto: String {
            renglones.map(\.texto).reduce("") { a, b in
                // Una palabra partida al final del renglón se vuelve a unir.
                if a.hasSuffix("-"), a.dropLast().last?.isLetter == true, b.first?.isLowercase == true { return a.dropLast() + b }
                return a.isEmpty ? b : a + " " + b
            }
        }
    }

    static func parrafos(_ rs: [Renglon]) -> [Parrafo] {
        var r: [Parrafo] = []
        for x in rs {
            if let i = r.lastIndex(where: { p in
                let u = p.renglones.last!, dy = u.base.y - x.base.y
                return abs(x.angulo) < 0.01 && abs(u.angulo) < 0.01 && abs(u.tamano - x.tamano) < 0.6 && u.negrita == x.negrita
                    && dy > 0.5 * x.tamano && dy < 1.7 * x.tamano && min(p.caja.maxX, x.caja.maxX) - max(p.caja.minX, x.caja.minX) > 0.3 * min(p.caja.width, x.caja.width)
                    && abs(p.caja.minX - x.caja.minX) < 3 * x.tamano
            }) {
                r[i].renglones.append(x)
            } else {
                r.append(Parrafo(renglones: [x]))
            }
        }
        return r
    }

    /// Los idiomas que el sistema traduce y si ya están en el equipo.
    public static func estado(de: String, a: String) async -> LanguageAvailability.Status {
        await LanguageAvailability().status(from: .init(identifier: de), to: .init(identifier: a))
    }

    static func traducir(_ url: URL, _ o: Opciones, en carpeta: URL?, _ progreso: Progreso) async throws -> Resultado {
        switch await estado(de: o.idiomaDesde, a: o.idiomaHasta) {
        case .installed: break
        case .supported:
            throw ErrorPDF("macOS todavía no tiene estos idiomas en el equipo. Se bajan una sola vez en Ajustes del Sistema, General, Idioma y región, Idiomas de traducción.")
        default: throw ErrorPDF("macOS no traduce entre esos dos idiomas.")
        }
        let sesion = TranslationSession(installedSource: .init(identifier: o.idiomaDesde), target: .init(identifier: o.idiomaHasta))
        return try await traducir(url, en: carpeta, progreso) { textos in
            let r = try await sesion.translations(from: textos.enumerated().map { .init(sourceText: $1, clientIdentifier: String($0)) })
            var salida = textos
            for x in r { if let i = x.clientIdentifier.flatMap(Int.init) { salida[i] = x.targetText } }
            return salida
        }
    }

    /// Cambia cada párrafo por su traducción, en el mismo sitio y con la misma letra.
    static func traducir(_ url: URL, en carpeta: URL?, _ progreso: Progreso, con traductor: ([String]) async throws -> [String]) async throws -> Resultado {
        let vista = try Archivos.abrir(url), doc = try Archivos.abrirEstructura(url), paginas = doc.paginas()
        var grupos: [[(Parrafo, String)]] = [], apretadas: Set<Int> = [], saltadas: [Int] = [], hay = false
        for (i, p) in paginas.enumerated() {
            try progreso.paso(i, de: paginas.count)
            let todos = parrafos(LectorDeRenglones(doc).leer(p, vista.page(at: i)!)).filter { $0.texto.contains(where: \.isLetter) }
            let nuevos = todos.isEmpty ? [] : try await traductor(todos.map(\.texto))
            let b = Borrador(doc, zonas: todos.flatMap { $0.renglones.map(\.caja) }, soloTexto: true)
            hay = hay || !todos.isEmpty
            if b.recorrerPagina(p).isEmpty || b.dudoso {
                saltadas.append(i + 1)
                grupos.append([])
                continue
            }
            let limpio = Borrador(doc, zonas: b.zonas, soloTexto: true)
            limpio.limpiar(p)
            grupos.append(Array(zip(todos, nuevos)))
        }
        guard hay else { throw ErrorPDF("\(url.lastPathComponent) no tiene texto. Si es un escaneado, usa primero Reconocer texto.") }
        try doc.superponer(en: paginas) { ctx, _, i in
            ctx.concatenate(doc.deVistaAPagina(paginas[i]).inverted())
            for (p, nuevo) in grupos[i] {
                let r = p.renglones[0], caja = p.caja, giro = abs(r.angulo) > 0.01
                // Una línea sola puede crecer un poco a la derecha. Un párrafo se queda en su ancho.
                let ancho = giro ? hypot(caja.width, caja.height) : caja.width * (p.renglones.count == 1 ? 1.15 : 1.02)
                var tam = r.tamano, marco: CTFrame
                repeat {
                    let salto = p.renglones.count > 1 ? (p.renglones[0].base.y - p.renglones[1].base.y) * tam / r.tamano : tam * 1.2
                    var alto = salto
                    let estilo = withUnsafePointer(to: &alto) { q in
                        CTParagraphStyleCreate([
                            CTParagraphStyleSetting(spec: .minimumLineHeight, valueSize: MemoryLayout<Double>.size, value: q),
                            CTParagraphStyleSetting(spec: .maximumLineHeight, valueSize: MemoryLayout<Double>.size, value: q),
                        ], 2)
                    }
                    let s = NSAttributedString(string: nuevo, attributes: [
                        .init(kCTFontAttributeName as String): r.fuente(tam), .init(kCTForegroundColorAttributeName as String): r.cgColor,
                        .init(kCTParagraphStyleAttributeName as String): estilo,
                    ])
                    let f = CTFramesetterCreateWithAttributedString(s), cabe = Double(p.renglones.count) * (p.renglones.count > 1 ? p.renglones[0].base.y - p.renglones[1].base.y : r.tamano * 1.25) + 0.5
                    marco = CTFramesetterCreateFrame(f, CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: ancho, height: cabe), transform: nil), nil)
                    if CTFrameGetVisibleStringRange(marco).length >= s.length { break }
                    tam *= 0.95
                } while tam > r.tamano * 0.5
                if tam < r.tamano * 0.75 { apretadas.insert(i + 1) }
                // El primer renglón queda en la misma base que tenía.
                var origen = CGPoint.zero
                CTFrameGetLineOrigins(marco, CFRange(location: 0, length: 1), &origen)
                ctx.saveGState()
                ctx.translateBy(x: r.base.x, y: r.base.y)
                ctx.rotate(by: r.angulo)
                ctx.translateBy(x: p.caja.minX < r.base.x && !giro ? p.caja.minX - r.base.x : 0, y: -origen.y)
                CTFrameDraw(marco, ctx)
                ctx.restoreGState()
            }
        }
        let salida = Archivos.salida(para: url, sufijo: Funcion.traducir.sufijo, en: carpeta)
        try Archivos.guardar(doc.escribir(), en: salida)
        var avisos = [tr("Es una traducción automática. Revisa las cifras y los nombres antes de usarla.")]
        if !apretadas.isEmpty { avisos.append(tr("Páginas que quedaron con letra más pequeña, porque la traducción es más larga: \(apretadas.sorted().map(String.init).joined(separator: ", ")).")) }
        if !saltadas.isEmpty { avisos.append(tr("Páginas sin traducir, porque no tienen texto que se pueda cambiar: \(saltadas.map(String.init).joined(separator: ", ")).")) }
        return Resultado(archivos: [salida], avisos: avisos)
    }
}

public enum Resumir {
    public enum Modelo: String, Codable, CaseIterable, Sendable { case apple, ollama }

    /// Cómo está cada modelo en este equipo, y qué hacer para usarlo.
    public enum Estado: Equatable, Sendable {
        case listo(String)
        case appleApagado, appleBajando, sinApple
        case ollamaSinInstalar, ollamaCerrado, ollamaSinModelos

        public var listo: Bool { if case .listo = self { true } else { false } }

        /// Si se puede resumir con él. A Ollama puede faltarle abrirlo, y eso lo hace la app.
        public var sirve: Bool { listo || self == .ollamaCerrado }

        public var texto: String {
            switch self {
            case .listo(let nombre): tr("Listo para usar: \(nombre).")
            case .appleApagado: tr("Está apagado. Al activarlo, macOS baja su modelo una vez y después resume sin internet.")
            case .appleBajando: tr("macOS todavía está bajando el modelo. Vuelve a intentar en unos minutos.")
            case .sinApple: tr("Este Mac no tiene Apple Intelligence. Pide macOS 26 y un chip M1 o posterior.")
            case .ollamaSinInstalar: tr("No está instalado.")
            case .ollamaCerrado: tr("Está cerrado. La app lo abre al resumir y lo cierra al salir.")
            case .ollamaSinModelos: tr("Está abierto, pero sin modelos.")
            }
        }
    }

    public static func estado(_ m: Modelo) async -> Estado {
        switch m {
        case .apple:
            switch SystemLanguageModel.default.availability {
            case .available: return .listo("Apple Intelligence")
            case .unavailable(.appleIntelligenceNotEnabled): return .appleApagado
            case .unavailable(.modelNotReady): return .appleBajando
            default: return .sinApple
            }
        case .ollama:
            guard let hay = await modelosDeOllama() else { return Externo.ollama.ruta == nil ? .ollamaSinInstalar : .ollamaCerrado }
            return hay.first.map { .listo("Ollama, \($0)") } ?? .ollamaSinModelos
        }
    }

    /// El que se usa si la persona no ha escogido.
    public static func sugerido() async -> Modelo {
        if await estado(.apple).listo { return .apple }
        return await estado(.ollama).sirve ? .ollama : .apple
    }

    /// Deja el modelo listo para resumir, abriendo Ollama si está cerrado, y dice cómo quedó.
    public static func preparar(_ m: Modelo) async throws -> Estado {
        let como = await estado(m)
        guard como == .ollamaCerrado else { return como }
        try await abrirOllama()
        return await estado(m)
    }

    /// El tubo que mantiene abierto el Ollama que abrió la app.
    private static let abierto = Mutex<FileHandle?>(nil)

    /// Abre Ollama en este equipo, si está cerrado, y espera a que responda. Se cierra solo al salir de la app.
    public static func abrirOllama() async throws {
        if await modelosDeOllama() != nil { return }
        guard let programa = Externo.ollama.ruta else { throw ErrorPDF(texto: Estado.ollamaSinInstalar.texto) }
        // Solo atiende a este equipo.
        var entorno = ["OLLAMA_HOST": "127.0.0.1:\(puerto)", "OLLAMA_NO_CLOUD": "1"]
        // El que instala la app guarda sus modelos en la misma carpeta, para que al desinstalarlo se vaya todo.
        if Externo.ollama.esDeLaApp { entorno["HOME"] = Instalador.app.carpeta(.ollama).path }
        let tubo: FileHandle
        do { tubo = try Externo.mientrasViva(programa, ["serve"], entorno: entorno) } catch { throw ErrorPDF("No se pudo abrir Ollama. \(error.localizedDescription)") }
        // Si había otro sin responder, se cierra.
        abierto.withLock { antes in
            try? antes?.close()
            antes = tubo
        }
        for _ in 0..<40 {
            if await modelosDeOllama() != nil { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        try? tubo.close()
        throw ErrorPDF("Ollama no respondió.")
    }

    private static let puerto: String = {
        #if DEBUG
        // Para probar el que instala la app sin cerrar el que ya esté abierto.
        if let p = ProcessInfo.processInfo.environment["PUERTO"] { return p }
        #endif
        return "11434"
    }()
    private static let servidor = URL(string: "http://127.0.0.1:\(puerto)")!

    /// Con la sesión común, macOS guardaba en la caché de la app una copia de lo que se le manda a Ollama y de lo que responde.
    private static let sesion = URLSession(configuration: .ephemeral)

    /// Borra las copias que dejaron las versiones hasta la 0.1.4, porque tienen el texto de los documentos.
    public static func borrarCopias(en caches: URL = .cachesDirectory) {
        for app in ["com.jdheredian.entrehojas", "com.jdheredian.app-pdf"] {
            for n in ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData"] {
                try? FileManager.default.removeItem(at: caches.appendingPathComponent(app).appendingPathComponent(n))
            }
        }
    }

    /// El modelo que se ofrece a quien no tiene ninguno.
    public static let modeloSugerido = (nombre: "qwen2.5:7b", bytes: Int64(4_700_000_000))

    /// Baja el modelo sugerido con Ollama, y lo abre si está cerrado.
    public static func bajarModelo(_ avisar: Instalador.Avisar) async throws {
        struct Linea: Decodable { let status: String?, error: String?, total: Int64?, completed: Int64?, digest: String? }
        try await abrirOllama()
        var r = URLRequest(url: servidor.appendingPathComponent("api/pull"))
        r.httpMethod = "POST"
        r.timeoutInterval = 600
        r.httpBody = try JSONEncoder().encode(["model": modeloSugerido.nombre])
        avisar(.init(paso: .bajandoModelo, total: modeloSugerido.bytes))
        var partes: [String: Int64] = [:], ultimo = Date.distantPast, bien = false
        for try await s in try await sesion.bytes(for: r).0.lines {
            guard let l = try? JSONDecoder().decode(Linea.self, from: Data(s.utf8)) else { continue }
            if let e = l.error { throw ErrorPDF("Ollama no pudo bajar el modelo. \(e)") }
            if l.status == "success" { bien = true }
            guard let d = l.digest, let n = l.completed else { continue }
            partes[d] = n
            if Date().timeIntervalSince(ultimo) > 0.2 {
                ultimo = Date()
                avisar(.init(paso: .bajandoModelo, hecho: partes.values.reduce(0, +), total: modeloSugerido.bytes))
            }
        }
        guard bien else { throw ErrorPDF("La descarga del modelo se cortó. Vuelve a intentarlo y sigue desde donde iba.") }
    }

    /// Los modelos que Ollama tiene en el equipo, o nil si está cerrado.
    private static func modelosDeOllama() async -> [String]? {
        struct Lista: Decodable { struct M: Decodable { let name: String }; let models: [M] }
        var pedido = URLRequest(url: servidor.appendingPathComponent("api/tags"))
        pedido.timeoutInterval = 2
        guard let (d, _) = try? await sesion.data(for: pedido), let l = try? JSONDecoder().decode(Lista.self, from: d) else { return nil }
        // Los modelos ":cloud" de Ollama corren en sus servidores, así que no se usan. Los de "embed" no escriben.
        return l.models.map(\.name).filter { !$0.contains("cloud") && !$0.contains("embed") }
    }

    /// Lo que se le pide al modelo, en el idioma en que va el resumen.
    struct Pedidos {
        let sistema, parte, completo, texto: String

        init(_ i: Idioma) {
            if i == .es {
                sistema = "Resumes documentos en español. Usa solo lo que dice el texto, sin agregar datos. Copia las cifras y los nombres tal como aparecen. Escribe frases completas, sin introducción ni despedida."
                parte = "Resume en español esta parte del documento en un párrafo de máximo 90 palabras, con sus cifras principales."
                completo = "Resume el documento en español. Primero escribe un párrafo que diga de qué trata y cuál es su conclusión. Después escribe entre tres y siete viñetas con los puntos principales y sus cifras."
                texto = "Texto:"
            } else {
                sistema = "You summarize documents in English. Use only what the text says and add nothing. Copy figures and names exactly as they appear. Write full sentences, with no introduction or closing."
                parte = "Summarize this part of the document in English, in one paragraph of at most 90 words, with its main figures."
                completo = "Summarize the document in English. First write a paragraph that says what it is about and what it concludes. Then write three to seven bullet points with the main points and their figures."
                texto = "Text:"
            }
        }
    }

    private static func preguntar(_ texto: String, _ pedido: String, _ p: Pedidos, _ ollama: String?) async throws -> String {
        let todo = "\(pedido)\n\n\(p.texto)\n\(texto)"
        guard let ollama else { return try await LanguageModelSession(instructions: p.sistema).respond(to: todo).content }
        struct Pedido: Encodable { let model, system, prompt: String; let stream = false; let options = ["temperature": 0.2, "num_ctx": 8192] }
        struct Respuesta: Decodable { let response: String }
        var r = URLRequest(url: servidor.appendingPathComponent("api/generate"))
        r.httpMethod = "POST"
        r.timeoutInterval = 600
        r.httpBody = try JSONEncoder().encode(Pedido(model: ollama, system: p.sistema, prompt: todo))
        return try JSONDecoder().decode(Respuesta.self, from: try await sesion.data(for: r).0).response
    }

    static func partes(_ s: String, de largo: Int) -> [String] {
        var r: [String] = [], actual = ""
        for parrafo in s.components(separatedBy: "\n") {
            var resto = Substring(parrafo)
            while !resto.isEmpty || parrafo.isEmpty {
                let cabe = largo - actual.count
                if resto.count <= cabe {
                    actual += resto + "\n"
                    break
                }
                if actual.count > largo / 2 {
                    r.append(actual)
                    actual = ""
                    continue
                }
                actual += resto.prefix(cabe)
                resto = resto.dropFirst(cabe)
                r.append(actual)
                actual = ""
            }
        }
        if !actual.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { r.append(actual) }
        return r
    }

    static func resumir(_ url: URL, _ o: Opciones, en carpeta: URL?, _ progreso: Progreso) async throws -> Resultado {
        let texto = try LectorDeTexto(url).leer(Archivos.abrir(url)).map(\.s).joined(separator: "\n")
        guard texto.filter(\.isLetter).count > 100 else {
            throw ErrorPDF("\(url.lastPathComponent) casi no tiene texto. Si es un escaneado, usa primero Reconocer texto.")
        }
        let elegido: Modelo
        if let m = o.modelo { elegido = m } else { elegido = await sugerido() }
        let como = try await preparar(elegido)
        guard case .listo(let nombre) = como else { throw ErrorPDF(texto: "\(elegido == .apple ? "Apple Intelligence" : "Ollama"). \(como.texto)") }
        let modelo = elegido == .ollama ? await modelosDeOllama()?.first : nil, p = Pedidos(o.idiomaResumen)
        // El modelo de Apple recibe unas 4.000 palabras cortas a la vez, así que un documento largo se resume por partes.
        var trozos = partes(texto, de: modelo == nil ? 7000 : 16000), resumen = "", hechos = 0, total = trozos.count + 1
        repeat {
            var notas: [String] = []
            for t in trozos {
                try progreso.paso(hechos, de: total)
                hechos += 1
                if trozos.count == 1 { break }
                notas.append(try await preguntar(t, p.parte, p, modelo))
            }
            if trozos.count == 1 {
                resumen = try await preguntar(trozos[0], p.completo, p, modelo)
            } else {
                trozos = partes(notas.joined(separator: "\n\n"), de: modelo == nil ? 7000 : 16000)
                total = hechos + trozos.count
            }
        } while resumen.isEmpty
        let salida = Archivos.salida(para: url, sufijo: Funcion.resumir.sufijo, extension: "txt", en: carpeta)
        try Archivos.guardar(Data(resumen.utf8), en: salida)
        return Resultado(archivos: [salida], avisos: [tr("Lo escribió un modelo en este equipo (\(nombre)). Revisa las cifras contra el PDF.")], texto: resumen)
    }
}
