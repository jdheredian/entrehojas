import CoreText
import Foundation
import FoundationModels
import PDFKit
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
        var avisos = ["Es una traducción automática. Revisa las cifras y los nombres antes de usarla."]
        if !apretadas.isEmpty { avisos.append("La traducción es más larga y quedó con letra más pequeña en la página \(apretadas.sorted().map(String.init).joined(separator: ", ")).") }
        if !saltadas.isEmpty { avisos.append("No se tradujo la página \(saltadas.map(String.init).joined(separator: ", ")), porque no tiene texto que se pueda cambiar.") }
        return Resultado(archivos: [salida], avisos: avisos)
    }
}

public enum Resumir {
    static let instrucciones = "Resumes documentos en español. Usa solo lo que dice el texto, sin agregar datos. Copia las cifras y los nombres tal como aparecen. Escribe frases completas, sin introducción ni despedida."

    /// Cuál modelo se puede usar en este equipo, o por qué ninguno.
    public static func motor() async -> (nombre: String?, motivo: String) {
        if case .available = SystemLanguageModel.default.availability { return ("Modelo de Apple", "") }
        if let m = await ollama() { return ("Ollama, \(m)", "") }
        let apple = switch SystemLanguageModel.default.availability {
        case .unavailable(.appleIntelligenceNotEnabled): "Apple Intelligence está apagado. Se activa en Ajustes del Sistema."
        case .unavailable(.modelNotReady): "macOS todavía está bajando el modelo de Apple."
        default: "Este Mac no tiene el modelo de Apple."
        }
        return (nil, "\(apple) La otra opción es Ollama, que tiene que estar abierto.")
    }

    private static let servidor = URL(string: "http://127.0.0.1:11434")!

    private static func ollama() async -> String? {
        struct Lista: Decodable { struct M: Decodable { let name: String }; let models: [M] }
        var pedido = URLRequest(url: servidor.appendingPathComponent("api/tags"))
        pedido.timeoutInterval = 2
        guard let (d, _) = try? await URLSession.shared.data(for: pedido), let l = try? JSONDecoder().decode(Lista.self, from: d) else { return nil }
        // Los modelos ":cloud" de Ollama corren en sus servidores, así que no se usan.
        return l.models.map(\.name).first { !$0.contains("cloud") }
    }

    private static func preguntar(_ texto: String, _ pedido: String, _ modelo: String?) async throws -> String {
        guard let modelo else {
            let s = LanguageModelSession(instructions: instrucciones)
            return try await s.respond(to: "\(pedido)\n\nTexto:\n\(texto)").content
        }
        struct Pedido: Encodable { let model, system, prompt: String; let stream = false; let options = ["temperature": 0.2, "num_ctx": 8192] }
        struct Respuesta: Decodable { let response: String }
        var r = URLRequest(url: servidor.appendingPathComponent("api/generate"))
        r.httpMethod = "POST"
        r.timeoutInterval = 600
        r.httpBody = try JSONEncoder().encode(Pedido(model: modelo, system: instrucciones, prompt: "\(pedido)\n\nTexto:\n\(texto)"))
        return try JSONDecoder().decode(Respuesta.self, from: try await URLSession.shared.data(for: r).0).response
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

    static func resumir(_ url: URL, en carpeta: URL?, _ progreso: Progreso) async throws -> Resultado {
        let doc = try Archivos.abrir(url), texto = doc.string ?? ""
        guard texto.filter(\.isLetter).count > 100 else {
            throw ErrorPDF("\(url.lastPathComponent) casi no tiene texto. Si es un escaneado, usa primero Reconocer texto.")
        }
        let (nombre, motivo) = await motor()
        guard let nombre else { throw ErrorPDF(motivo) }
        var modelo: String?
        if nombre.hasPrefix("Ollama") { modelo = await ollama() }
        // El modelo de Apple recibe unas 4.000 palabras cortas a la vez, así que un documento largo se resume por partes.
        var trozos = partes(texto, de: modelo == nil ? 7000 : 16000), resumen = "", hechos = 0, total = trozos.count + 1
        repeat {
            var notas: [String] = []
            for t in trozos {
                try progreso.paso(hechos, de: total)
                hechos += 1
                if trozos.count == 1 { break }
                notas.append(try await preguntar(t, "Resume esta parte del documento en un párrafo de máximo 90 palabras, con sus cifras principales.", modelo))
            }
            if trozos.count == 1 {
                resumen = try await preguntar(trozos[0], "Resume el documento. Primero escribe un párrafo que diga de qué trata y cuál es su conclusión. Después escribe entre tres y siete viñetas con los puntos principales y sus cifras.", modelo)
            } else {
                trozos = partes(notas.joined(separator: "\n\n"), de: modelo == nil ? 7000 : 16000)
                total = hechos + trozos.count
            }
        } while resumen.isEmpty
        let salida = Archivos.salida(para: url, sufijo: Funcion.resumir.sufijo, extension: "txt", en: carpeta)
        try Archivos.guardar(Data(resumen.utf8), en: salida)
        return Resultado(archivos: [salida], avisos: ["Lo escribió un modelo en este equipo (\(nombre)). Revisa las cifras contra el PDF."], texto: resumen)
    }
}
