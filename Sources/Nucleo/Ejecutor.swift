import Foundation
import PDFKit

/// Un paso de un flujo de trabajo: la función y lo que se escogió en ella.
public struct Paso: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var funcion: Funcion
    public var opciones: Opciones

    public init(_ funcion: Funcion, _ opciones: Opciones = Opciones()) {
        self.funcion = funcion
        self.opciones = opciones
    }
}

public struct Flujograma: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var nombre: String
    public var pasos: [Paso]

    public init(nombre: String, pasos: [Paso]) {
        self.nombre = nombre
        self.pasos = pasos
    }

    /// Lee los flujos guardados. Si una versión nueva de la app trae opciones que antes no existían, quedan con su valor inicial.
    public static func leer(_ datos: Data) throws -> [Flujograma] {
        let iniciales = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Opciones())) as? [String: Any] ?? [:]
        var flujos = try JSONSerialization.jsonObject(with: datos) as? [[String: Any]] ?? []
        for i in flujos.indices {
            flujos[i]["pasos"] = (flujos[i]["pasos"] as? [[String: Any]] ?? []).map { p in
                var p = p
                p["opciones"] = iniciales.merging(p["opciones"] as? [String: Any] ?? [:]) { $1 }
                return p
            }
        }
        return try JSONDecoder().decode([Flujograma].self, from: JSONSerialization.data(withJSONObject: flujos))
    }
}

public enum Ejecutor {
    /// Corre una función sobre uno o varios archivos. Si uno falla, sigue con los demás y lo informa.
    public static func correr(_ f: Funcion, _ urls: [URL], _ o: Opciones, en carpeta: URL?, _ progreso: Progreso = Progreso()) async throws -> Resultado {
        guard !urls.isEmpty else { throw ErrorPDF("Agrega al menos un archivo.") }
        if f == .unir, o.unirPorCarpeta {
            return try await cadaGrupo(porCarpeta(urls), progreso) { try Paginas.unirCarpeta($0, en: carpeta, $1) }
        }
        if f == .proteger, let lista = o.listaClaves {
            let claves = try await Contrasena.lista(lista)
            return try await cadaGrupo(urls.map { [$0] }, progreso) { g, _ in
                var o = o
                o.clave = try Contrasena.buscar(g[0], en: claves)
                return try Contrasena.proteger(g[0], o, en: carpeta)
            }
        }
        return try await cadaGrupo(f.junta ? [urls] : urls.map { [$0] }, progreso) { try await uno(f, $0, o, carpeta, $1) }
    }

    /// Los archivos de cada carpeta, en el orden de la lista.
    public static func porCarpeta(_ urls: [URL]) -> [[URL]] {
        var orden: [URL] = [], grupos: [URL: [URL]] = [:]
        for u in urls {
            let c = u.deletingLastPathComponent().standardizedFileURL
            if grupos[c] == nil { orden.append(c) }
            grupos[c, default: []].append(u)
        }
        return orden.map { grupos[$0]! }
    }

    /// Censura en cada archivo sus propias zonas. Los que la persona no ha revisado no se tocan, y el resultado lo dice.
    public static func censurar(_ archivos: [(url: URL, zonas: [Int: [CGRect]])], sinRevisar: [URL] = [], en carpeta: URL?, _ progreso: Progreso = Progreso()) async throws -> Resultado {
        let zonas = Dictionary(archivos.map { ($0.url, $0.zonas) }) { $1 }
        var r = try await cadaGrupo(archivos.map { [$0.url] }, progreso) { g, _ in try Censurar.aplicar(g[0], zonas[g[0]]!, en: carpeta) }
        if !sinRevisar.isEmpty {
            r.fallas += sinRevisar.map { Falla(archivo: $0, mensaje: tr("Falta revisarlo.")) }
            r.avisos.insert(sinRevisar.count == 1 ? tr("Quedó 1 archivo sin censurar porque falta revisarlo.") : tr("Quedaron \(sinRevisar.count) archivos sin censurar porque falta revisarlos."), at: 0)
        }
        return r
    }

    /// Firma varios archivos en el sitio que se marcó en una página de `url`, según el tamaño de cada página.
    public static func firmar(_ urls: [URL], zona: CGRect, en pagina: Int, de url: URL, enLaUltima: Bool, _ rubrica: Rubrica, certificado: Firmar.Certificado?, carpeta: URL?, _ progreso: Progreso = Progreso()) async throws -> Resultado {
        let parte = try Paginas.parte(zona, en: pagina, de: url)
        return try await cadaGrupo(urls.map { [$0] }, progreso) { g, _ in
            let doc = try Archivos.abrirEstructura(g[0]), paginas = doc.paginas(), i = enLaUltima ? paginas.count - 1 : pagina
            guard paginas.indices.contains(i) else { throw ErrorPDF("\(g[0].lastPathComponent) no tiene la página \(i + 1).") }
            let t = doc.tamanoVisible(paginas[i])
            let donde = CGRect(x: parte.minX * t.width, y: parte.minY * t.height, width: parte.width * t.width, height: parte.height * t.height).applying(doc.deVistaAPagina(paginas[i]))
            return try Firmar.firmar(g[0], pagina: i, zona: donde, rubrica, certificado: certificado, en: carpeta)
        }
    }

    /// Deja visible solo lo marcado en una página de `url`. En las demás páginas, y en los demás archivos, se recorta la misma parte según su tamaño.
    public static func recortar(_ urls: [URL], marca: CGRect, en pagina: Int, de url: URL, soloEsa: Bool, carpeta: URL?, _ progreso: Progreso = Progreso()) async throws -> Resultado {
        let parte = try Paginas.parte(marca, en: pagina, de: url)
        return try await cadaGrupo(urls.map { [$0] }, progreso) { g, _ in try Paginas.recortar(g[0], parte, solo: soloEsa ? pagina : nil, en: carpeta) }
    }

    /// Hace lo mismo con cada grupo de archivos y reúne los resultados. Lo que falla en un grupo no detiene a los demás.
    private static func cadaGrupo(_ grupos: [[URL]], _ progreso: Progreso, _ accion: ([URL], Progreso) async throws -> Resultado) async throws -> Resultado {
        if grupos.count == 1 { return try await accion(grupos[0], progreso) }
        var r = Resultado(archivos: []), motivos: [String] = []
        for (i, g) in grupos.enumerated() {
            try progreso.paso(i, de: grupos.count)
            do {
                let x = try await accion(g, Progreso())
                r.archivos += x.archivos
                r.avisos += x.avisos.filter { !r.avisos.contains($0) }
            } catch let e as CancellationError {
                throw e
            } catch {
                r.fallas.append(Falla(archivo: g[0], mensaje: error.localizedDescription))
                if !motivos.contains(error.localizedDescription) { motivos.append(error.localizedDescription) }
            }
        }
        guard !r.archivos.isEmpty else { throw ErrorPDF(texto: motivos.joined(separator: "\n")) }
        let (n, porQue) = (r.fallas.count, motivos.joined(separator: " "))
        if n > 0 { r.avisos.insert(n == 1 ? tr("No se procesó 1 de \(grupos.count) archivos. \(porQue)") : tr("No se procesaron \(n) de \(grupos.count) archivos. \(porQue)"), at: 0) }
        return r
    }

    private static func uno(_ f: Funcion, _ urls: [URL], _ o: Opciones, _ c: URL?, _ p: Progreso) async throws -> Resultado {
        let url = urls[0]
        switch f {
        case .unir: return try Paginas.unir(urls, en: c, p)
        case .dividir: return try Paginas.dividir(url, o, en: c, p)
        case .girar: return try Paginas.girar(url, o, en: c, p)
        case .quitarPaginas: return try Paginas.quitar(url, o, en: c, p)
        case .recortar: return try Paginas.recortar(url, o, en: c)
        case .numerar: return try Marcas.numerar(url, o, en: c)
        case .marcaDeAgua: return try Marcas.marcaDeAgua(url, o, en: c)
        case .proteger: return try Contrasena.proteger(url, o, en: c)
        case .cambiarClave: return try Contrasena.cambiar(url, o, en: c)
        case .desbloquear: return try Contrasena.desbloquear(url, o, en: c)
        case .imagenesAPdf: return try Imagenes.aPdf(urls, o, en: c, p)
        case .pdfAImagenes: return try Imagenes.dePdf(url, o, en: c, p)
        case .htmlAPdf: return try await Html.convertir(url, o, en: c)
        case .officeAPdf: return try await ConExternos.office(url, o, en: c)
        case .pdfAPdfA: return try await ConExternos.pdfA(url, o, en: c)
        case .pdfAMarkdown: return try await ConExternos.markdown(url, en: c)
        case .comprimir: return try Comprimir.comprimir(url, o, en: c, p)
        case .reparar: return try Reparar.reparar(url, en: c)
        case .ocr: return try Ocr.reconocer(url, o, en: c, p)
        case .traducir: return try await Traducir.traducir(url, o, en: c, p)
        case .resumir: return try await Resumir.resumir(url, o, en: c, p)
        case .pdfAWord, .pdfAExcel, .pdfAPowerPoint: return try await AOffice.convertir(url, f, o.idiomaDocumento, en: c, p)
        case .organizar, .editarTexto, .formularios, .comparar, .firmar, .censurar: throw ErrorPDF("\(f.nombre) se hace desde su propia ventana.")
        }
    }

    /// Corre un flujo completo. Cada archivo pasa por todos los pasos, salvo que uno los junte: ahí van todos a la vez.
    public static func correr(_ flujo: Flujograma, _ urls: [URL], clave: String = "", en carpeta: URL?, _ progreso: Progreso = Progreso()) async throws -> Resultado {
        guard !flujo.pasos.isEmpty else { throw ErrorPDF("El flujo no tiene pasos.") }
        guard !urls.isEmpty else { throw ErrorPDF("Agrega al menos un archivo.") }
        let juntos = flujo.pasos.contains { $0.funcion.junta }
        return try await cadaGrupo(juntos ? [urls] : urls.map { [$0] }, progreso) { try await pasar(flujo, $0, clave, carpeta, $1) }
    }

    /// Los resultados intermedios van en una carpeta temporal que se borra.
    private static func pasar(_ flujo: Flujograma, _ urls: [URL], _ clave: String, _ carpeta: URL?, _ progreso: Progreso) async throws -> Resultado {
        try await Externo.conCarpeta { c in
            var actuales = urls, avisos: [String] = []
            for (i, paso) in flujo.pasos.enumerated() {
                try progreso.paso(i, de: flujo.pasos.count)
                // Un flujo que recibe un solo archivo se salta el paso de unir.
                if paso.funcion == .unir, actuales.count == 1 { continue }
                let dentro = c.appendingPathComponent("\(i)")
                try FileManager.default.createDirectory(at: dentro, withIntermediateDirectories: true)
                var o = paso.opciones
                o.clave = clave
                do {
                    let r = try await correr(paso.funcion, actuales, o, en: dentro)
                    // Si a la unión le faltara un archivo, el resultado saldría incompleto.
                    guard r.fallas.isEmpty else { throw ErrorPDF(texto: r.avisos[0]) }
                    actuales = r.archivos
                    avisos += r.avisos
                } catch let e as ErrorPDF {
                    throw ErrorPDF("El paso \(i + 1), \(paso.funcion.nombre), no terminó. \(e.mensaje)")
                }
            }
            let nombre = flujo.nombre.replacingOccurrences(of: "/", with: "-")
            let salidas = try actuales.enumerated().map { i, u in
                let s = Archivos.salida(para: actuales.count == urls.count ? urls[i] : urls[0], sufijo: nombre, en: carpeta)
                try Archivos.guardar(try Archivos.leer(u), en: s)
                return s
            }
            return Resultado(archivos: salidas, avisos: avisos)
        }
    }
}
