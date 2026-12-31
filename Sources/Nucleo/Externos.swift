import Foundation

/// Programas que la app usa si están instalados, por ella o por la persona. No vienen adentro por su licencia o por su tamaño.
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

    /// La ruta que la persona escogió en Ajustes, el que instaló la app o el primero que se encuentre en el equipo.
    public var ruta: URL? {
        #if DEBUG
        // Para ver cómo queda la app sin ninguno instalado, o solo con los que instaló ella.
        if ProcessInfo.processInfo.environment["SINPROGRAMAS"] != nil { return nil }
        if ProcessInfo.processInfo.environment["SOLOAPP"] != nil { return Instalador.app.programa(self) }
        #endif
        return ([UserDefaults.standard.string(forKey: clave), Instalador.app.programa(self)?.path].compactMap { $0 } + lugares)
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Si el programa que se usa es el que instaló la app.
    public var esDeLaApp: Bool { ruta != nil && ruta == Instalador.app.programa(self) }

    public func fijar(_ url: URL?) { UserDefaults.standard.set(url?.path, forKey: clave) }

    func exigir() throws -> URL {
        guard let ruta else {
            throw ErrorPDF("Para \(paraQue) hace falta \(nombre), que no está instalado. Se instala en Ajustes. Si ya lo tienes en otra carpeta, escógelo ahí mismo.")
        }
        return ruta
    }

    /// Abre un programa que se queda corriendo y se cierra con la app, también si la app se cae o se cierra a la fuerza.
    /// Quien lo abre es un intérprete de comandos que espera a que se corte el tubo que lo une con la app, y entonces lo cierra.
    static func mientrasViva(_ programa: URL, _ argumentos: [String], entorno: [String: String] = [:]) throws -> FileHandle {
        let p = Process(), tubo = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "\"$0\" \"$@\" & read -r x; kill $!", programa.path] + argumentos
        p.environment = ProcessInfo.processInfo.environment.merging(entorno) { $1 }
        (p.standardInput, p.standardOutput, p.standardError) = (tubo, FileHandle.nullDevice, FileHandle.nullDevice)
        try p.run()
        return tubo.fileHandleForWriting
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
        let cancelado = Motor.Marca()
        let salida: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                DispatchQueue.global().async {
                    // La cancelación puede llegar antes de abrir el programa o mientras se abre.
                    if cancelado.puesta { return c.resume(throwing: CancellationError()) }
                    do {
                        try p.run()
                        if cancelado.puesta { p.terminate() }
                        let d = tubo.fileHandleForReading.readDataToEndOfFile()
                        p.waitUntilExit()
                        c.resume(returning: d)
                    } catch {
                        c.resume(throwing: ErrorPDF("No se pudo abrir \(programa.lastPathComponent). \(error.localizedDescription)"))
                    }
                }
            }
        } onCancel: {
            cancelado.puesta = true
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

    static func office(_ url: URL, _ o: Opciones, en carpeta: URL?) async throws -> Resultado {
        let soffice = try Externo.libreOffice.exigir(), nombre = url.lastPathComponent, datos = try Archivos.leer(url)
        // LibreOffice convierte un archivo sin contenido en una página en blanco.
        guard !datos.isEmpty else { throw ErrorPDF("\(nombre) está vacío.") }
        return try await Externo.conCarpeta { c in
            let letras = c.appendingPathComponent("letras.conf"), hecho = c.appendingPathComponent("sale.pdf"), nota = c.appendingPathComponent("nota.txt")
            try Self.letras.write(to: letras, atomically: true, encoding: .utf8)
            // Con un perfil propio funciona aunque LibreOffice esté abierto.
            let perfil = c.appendingPathComponent("perfil")
            try MacroOffice.preparar(perfil, entra: url, sale: hecho, nota: nota, csv: url.pathExtension.lowercased() == "csv" ? formaCsv(datos) : nil, ajustar: o.ajustarAncho)
            _ = try await Externo.correr(soffice, ["-env:UserInstallation=\(perfil.absoluteString)", "--headless", MacroOffice.orden], entorno: ["FONTCONFIG_FILE": letras.path])
            let notas = (try? String(contentsOf: nota, encoding: .utf8)) ?? ""
            guard !notas.contains("no abre") else { throw ErrorPDF("LibreOffice no pudo abrir \(nombre). Puede estar dañado o tener contraseña.") }
            guard FileManager.default.fileExists(atPath: hecho.path) else { throw ErrorPDF("LibreOffice no pudo convertir \(nombre).") }
            let salida = Archivos.salida(para: url, sufijo: "", en: carpeta)
            try Archivos.guardar(try Archivos.leer(hecho), en: salida)
            return Resultado(archivos: [salida], avisos: notas.contains("cambios") ? [tr("El PDF muestra los cambios sin aceptar, también lo borrado. Para quitarlos, acéptalos o recházalos en \(nombre) y convierte otra vez.")] : [])
        }
    }

    /// Sin ventana, LibreOffice solo ve las letras que trae adentro. Aquí se le dice dónde están las del Mac y las de
    /// Office, para que el texto ocupe lo mismo que en Word. Si una no está, usa Helvetica Neue. La letra Symbol se deja por
    /// fuera porque con ella las viñetas salen como cuadros vacíos, y LibreOffice trae una propia para esos signos.
    private static var letras: String {
        let casa = NSHomeDirectory(), office = ["Word", "Excel", "PowerPoint"].map { "/Applications/Microsoft \($0).app/Contents/Resources/DFonts" }
        let deOffice = office.first { FileManager.default.fileExists(atPath: $0) }
        let carpetas = ["/System/Library/Fonts", "/Library/Fonts", "\(casa)/Library/Fonts"] + [deOffice].compactMap { $0 }
        let guardadas = URL.cachesDirectory.appendingPathComponent("Entrehojas/letras").path
        func xml(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        return """
        <?xml version="1.0"?>
        <!DOCTYPE fontconfig SYSTEM "fonts.dtd">
        <fontconfig>
        \(carpetas.map { "<dir>\(xml($0))</dir>" }.joined(separator: "\n"))
        <cachedir>\(xml(guardadas))</cachedir>
        <selectfont><rejectfont><glob>*/Symbol.ttf</glob><glob>*/symbol.ttf</glob></rejectfont></selectfont>
        <match><edit name="family" mode="append_last"><string>Helvetica Neue</string></edit></match>
        </fontconfig>
        """
    }

    /// Cómo leer un CSV: con qué signo separa, en qué codificación está y todas las columnas como texto, para que 450.000
    /// no se vuelva 450 según el idioma del Mac.
    static func formaCsv(_ datos: Data) -> String {
        let f = Tabla.formaCsv(datos)
        // Los números son los que usa LibreOffice: 76 es UTF-8, 65535 es UTF-16 y 1 es la codificación de Windows.
        let codigo = f.codificacion == .utf16 ? 65535 : f.codificacion == .utf8 ? 76 : 1
        return "\(f.signo),34,\(codigo),1," + (1...f.columnas).map { "\($0)/2" }.joined(separator: "/")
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
                // El que instala la app tiene los modelos en su carpeta y lee los escaneados con el OCR de macOS.
                let propios = Externo.docling.esDeLaApp ? ["--artifacts-path", Instalador.app.carpeta(.docling).appendingPathComponent("modelos").path, "--ocr-engine", "ocrmac"] : []
                _ = try await Externo.correr(docling, [entrada.path, "--to", "md", "--image-export-mode", "referenced", "--output", c.path] + propios,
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
            // Docling crea la carpeta aunque el PDF no tenga imágenes.
            if (try? FileManager.default.contentsOfDirectory(atPath: c.appendingPathComponent(imagenes).path))?.isEmpty == false {
                let destino = Archivos.libre(salida.deletingLastPathComponent(), tr("\(salida.deletingPathExtension().lastPathComponent) (imágenes)"), "")
                try FileManager.default.moveItem(at: c.appendingPathComponent(imagenes), to: destino)
                // Un paréntesis sin codificar corta el enlace de Markdown.
                // La tilde va en un solo signo, porque macOS la separa de la letra y otros sistemas no encuentran la carpeta.
                let nombre = destino.lastPathComponent.precomposedStringWithCanonicalMapping
                let enlace = nombre.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(.init(charactersIn: "()"))) ?? nombre
                for forma in [c.appendingPathComponent(imagenes).path, imagenes] { texto = texto.replacingOccurrences(of: "](\(forma)", with: "](\(enlace)") }
            }
            try Archivos.guardar(Data(texto.utf8), en: salida)
            return Resultado(archivos: [salida])
        }
    }
}
