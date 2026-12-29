import Foundation

/// Programas que la app usa si ya están instalados. No vienen adentro por su licencia o por su tamaño.
public enum Externo: String, CaseIterable, Sendable {
    case ghostscript, libreOffice, docling, ollama

    public var nombre: String {
        switch self {
        case .ghostscript: "Ghostscript"
        case .libreOffice: "LibreOffice"
        case .docling: "Docling"
        case .ollama: "Ollama"
        }
    }

    public var paraQue: String {
        switch self {
        case .ghostscript: tr("PDF a PDF/A")
        case .libreOffice: tr("Word, Excel y PowerPoint a PDF")
        case .docling: tr("PDF a Markdown")
        case .ollama: tr("Resumir, si no usas Apple Intelligence")
        }
    }

    public var comoInstalar: String {
        switch self {
        case .ghostscript: "brew install ghostscript"
        case .libreOffice: "brew install --cask libreoffice"
        case .docling: "pip install docling ocrmac"
        case .ollama: "brew install ollama"
        }
    }

    private var lugares: [String] {
        let casa = NSHomeDirectory(), carpetas = ["/opt/homebrew/bin", "/usr/local/bin", "\(casa)/.local/bin", "/opt/local/bin"]
        switch self {
        case .ghostscript: return carpetas.map { "\($0)/gs" }
        case .libreOffice: return ["/Applications", "\(casa)/Applications"].map { "\($0)/LibreOffice.app/Contents/MacOS/soffice" } + carpetas.map { "\($0)/soffice" }
        case .docling: return carpetas.map { "\($0)/docling" }
        case .ollama: return carpetas.map { "\($0)/ollama" }
        }
    }

    var clave: String { "ruta.\(rawValue)" }

    /// La ruta que la persona escogió en Ajustes, o la primera donde se encuentre el programa.
    public var ruta: URL? {
        ([UserDefaults.standard.string(forKey: clave)].compactMap { $0 } + lugares)
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    public func fijar(_ url: URL?) { UserDefaults.standard.set(url?.path, forKey: clave) }

    func exigir() throws -> URL {
        guard let ruta else {
            throw ErrorPDF("Para \(paraQue) hace falta \(nombre), que no está instalado. Se instala en la Terminal con: \(comoInstalar). Si ya lo tienes en otra carpeta, escógelo en Ajustes.")
        }
        return ruta
    }

    /// Corre el programa y espera a que termine. Si se cancela la tarea, lo detiene.
    static func correr(_ programa: URL, _ argumentos: [String], entorno: [String: String] = [:]) async throws -> String {
        let p = Process(), tubo = Pipe()
        p.executableURL = programa
        p.arguments = argumentos
        p.standardOutput = tubo
        p.standardError = tubo
        p.standardInput = FileHandle.nullDevice
        var e = ProcessInfo.processInfo.environment
        e["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        p.environment = e.merging(entorno) { _, nuevo in nuevo }
        let salida: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                DispatchQueue.global().async {
                    do {
                        try p.run()
                        let d = tubo.fileHandleForReading.readDataToEndOfFile()
                        p.waitUntilExit()
                        c.resume(returning: d)
                    } catch {
                        c.resume(throwing: ErrorPDF("No se pudo abrir \(programa.lastPathComponent). \(error.localizedDescription)"))
                    }
                }
            }
        } onCancel: {
            if p.isRunning { p.terminate() }
        }
        try Task.checkCancellation()
        let texto = String(decoding: salida, as: UTF8.self)
        guard p.terminationStatus == 0 else {
            throw ErrorPDF("\(programa.lastPathComponent) no pudo terminar. \(texto.split(separator: "\n").suffix(3).joined(separator: " "))")
        }
        return texto
    }

    /// Una carpeta de trabajo que se borra al terminar.
    static func conCarpeta<T>(_ trabajo: (URL) async throws -> T) async throws -> T {
        let c = FileManager.default.temporaryDirectory.appendingPathComponent("entrehojas-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: c) }
        return try await trabajo(c)
    }
}

enum ConExternos {
    static func pdfA(_ url: URL, _ o: Opciones, en carpeta: URL?) async throws -> Resultado {
        let gs = try Externo.ghostscript.exigir(), paginas = try Archivos.abrir(url).pageCount
        let perfil = "/System/Library/ColorSync/Profiles/sRGB Profile.icc", version = o.versionPdfA
        return try await Externo.conCarpeta { c in
            let entrada = c.appendingPathComponent("entrada.pdf"), sale = c.appendingPathComponent("sale.pdf"), def = c.appendingPathComponent("def.ps")
            let icc = c.appendingPathComponent("srgb.icc")
            let previo = try Archivos.abrirEstructura(url)
            previo.completarToUnicode()
            try previo.escribir().write(to: entrada)
            try FileManager.default.copyItem(atPath: perfil, toPath: icc.path)
            // PDF/A exige decir en qué espacio de color está el archivo e incluir su perfil.
            try """
            %!
            [/_objdef {icc_PDFA} /type /stream /OBJ pdfmark
            [{icc_PDFA} << /N 3 >> /PUT pdfmark
            [{icc_PDFA} (\(icc.path)) (r) file /PUT pdfmark
            [/_objdef {salida_PDFA} /type /dict /OBJ pdfmark
            [{salida_PDFA} << /Type /OutputIntent /S /GTS_PDFA1 /DestOutputProfile {icc_PDFA} /OutputConditionIdentifier (sRGB) >> /PUT pdfmark
            [{Catalog} << /OutputIntents [ {salida_PDFA} ] >> /PUT pdfmark
            """.write(to: def, atomically: true, encoding: .utf8)
            let registro = try await Externo.correr(gs, [
                "-dPDFA=\(version)", "-dBATCH", "-dNOPAUSE", "-dSAFER", "--permit-file-read=\(icc.path)", "-sDEVICE=pdfwrite", "-dPDFACompatibilityPolicy=1",
                "-sColorConversionStrategy=RGB", "-dAutoRotatePages=/None", "-sOutputFile=\(sale.path)", def.path, entrada.path,
            ])
            let doc = try Archivos.abrirEstructura(sale), raiz = doc.obtener(doc.raiz).diccionario ?? [:]
            guard doc.paginas().count == paginas, doc.resolver(raiz["OutputIntents"]).lista?.isEmpty == false,
                  case .flujo(let xmp) = doc.resolver(raiz["Metadata"]),
                  String(decoding: doc.descomprimir(xmp).datos, as: UTF8.self).contains("pdfaid") else {
                throw ErrorPDF("Ghostscript no pudo dejar \(url.lastPathComponent) como PDF/A. \(registro.split(separator: "\n").last ?? "")")
            }
            let salida = Archivos.salida(para: url, sufijo: Funcion.pdfAPdfA.sufijo, en: carpeta)
            try Archivos.guardar(try Archivos.leer(sale), en: salida)
            let quitado = registro.split(separator: "\n").filter { $0.contains("not permitted in PDF/A") || $0.contains("reverting to normal") }
            return Resultado(archivos: [salida], avisos: quitado.isEmpty ? [] : [tr("Ghostscript quitó elementos que PDF/A no permite. Revisa el resultado antes de borrar el original.")])
        }
    }

    static func office(_ url: URL, en carpeta: URL?) async throws -> Resultado {
        let soffice = try Externo.libreOffice.exigir()
        return try await Externo.conCarpeta { c in
            // Con un perfil propio funciona aunque LibreOffice esté abierto.
            let registro = try await Externo.correr(soffice, [
                "-env:UserInstallation=\(c.appendingPathComponent("perfil").absoluteString)", "--headless", "--convert-to", "pdf",
                "--outdir", c.path, url.path,
            ])
            let hecho = c.appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension("pdf")
            guard FileManager.default.fileExists(atPath: hecho.path) else {
                throw ErrorPDF("LibreOffice no pudo convertir \(url.lastPathComponent). \(registro.split(separator: "\n").last ?? "")")
            }
            let salida = Archivos.salida(para: url, sufijo: "", en: carpeta)
            try Archivos.guardar(try Archivos.leer(hecho), en: salida)
            return Resultado(archivos: [salida])
        }
    }

    static func markdown(_ url: URL, en carpeta: URL?) async throws -> Resultado {
        let docling = try Externo.docling.exigir()
        _ = try Archivos.abrir(url)
        return try await Externo.conCarpeta { c in
            // Sin la tabla de letras, Docling también pierde las tildes de los PDF hechos en macOS.
            let previo = try Archivos.abrirEstructura(url), entrada = c.appendingPathComponent("texto.pdf")
            previo.completarToUnicode()
            try previo.escribir().write(to: entrada)
            do {
                // Sin conexión: los modelos ya tienen que estar en el equipo.
                _ = try await Externo.correr(docling, [entrada.path, "--to", "md", "--image-export-mode", "referenced", "--output", c.path],
                                             entorno: ["HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1"])
            } catch let e as ErrorPDF where e.mensaje.contains("offline") || e.mensaje.contains("LocalEntryNotFound") {
                throw ErrorPDF("Docling no tiene sus modelos en el equipo. Se bajan una vez, en la Terminal, con: docling-tools models download")
            }
            guard let md = try FileManager.default.contentsOfDirectory(at: c, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "md" }) else {
                throw ErrorPDF("Docling no devolvió ningún texto de \(url.lastPathComponent).")
            }
            var texto = try String(contentsOf: md, encoding: .utf8)
            let salida = Archivos.salida(para: url, sufijo: "", extension: "md", en: carpeta)
            let imagenes = md.deletingPathExtension().lastPathComponent + "_artifacts"
            if FileManager.default.fileExists(atPath: c.appendingPathComponent(imagenes).path) {
                let destino = Archivos.libre(salida.deletingLastPathComponent(), tr("\(salida.deletingPathExtension().lastPathComponent) (imágenes)"), "")
                try FileManager.default.moveItem(at: c.appendingPathComponent(imagenes), to: destino)
                // Un paréntesis sin codificar corta el enlace de Markdown.
                let enlace = destino.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(.init(charactersIn: "()"))) ?? destino.lastPathComponent
                for forma in [c.appendingPathComponent(imagenes).path, imagenes] { texto = texto.replacingOccurrences(of: "](\(forma)", with: "](\(enlace)") }
            }
            try Archivos.guardar(Data(texto.utf8), en: salida)
            return Resultado(archivos: [salida])
        }
    }
}
