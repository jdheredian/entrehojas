import Foundation
import PDFKit

/// Una página en el orden nuevo: cuál es y cuánto se gira.
public struct PaginaPuesta: Sendable, Hashable, Identifiable {
    public let id = UUID()
    public var indice: Int
    public var giro: Int

    public init(indice: Int, giro: Int = 0) {
        self.indice = indice
        self.giro = giro
    }
}

public enum Paginas {
    /// Lee el PDF para sacarle páginas. PDFKit confirma que son las mismas que se ven en la ventana.
    private static func fuente(_ url: URL) throws -> (PDFDocument, Fuente) {
        let vista = try Archivos.abrir(url)
        // Un PDF que solo tiene restricciones se abre sin escribir una contraseña.
        let doc = vista.isEncrypted ? try DocPDF(try Archivos.leer(url), clave: "") : try Archivos.abrirEstructura(url), f = Fuente(doc)
        guard f.paginas.count == vista.pageCount else { throw ErrorPDF("\(url.lastPathComponent) está dañado. Prueba primero con Reparar.") }
        return (vista, f)
    }

    /// Guarda el PDF armado si abre con todas sus páginas.
    private static func guardar(_ doc: DocPDF, en salida: URL) throws {
        let datos = doc.escribir()
        guard PDFDocument(data: datos)?.pageCount == doc.paginas().count else { throw ErrorPDF("No se pudo armar el PDF de salida.") }
        try Archivos.guardar(datos, en: salida)
    }

    static func unir(_ urls: [URL], en carpeta: URL?, _ progreso: Progreso) throws -> Resultado {
        guard urls.count > 1 else { throw ErrorPDF("Agrega al menos dos PDF para unirlos.") }
        let nuevo = DocPDF()
        for (i, url) in urls.enumerated() {
            try progreso.paso(i, de: urls.count)
            try autoreleasepool {
                let f = try fuente(url).1
                nuevo.sumar(f, f.paginas.indices.map { PaginaPuesta(indice: $0) }, adjuntos: true, ficha: false)
            }
        }
        let salida = Archivos.salida(para: urls[0], sufijo: Funcion.unir.sufijo, en: carpeta)
        try guardar(nuevo, en: salida)
        return Resultado(archivos: [salida])
    }

    static func dividir(_ url: URL, _ o: Opciones, en carpeta: URL?, _ progreso: Progreso) throws -> Resultado {
        let (doc, f) = try fuente(url), n = doc.pageCount
        let partes: [PorContenido.Parte]
        switch o.division {
        case .cadaTantas:
            let paso = max(1, o.cadaTantas)
            partes = stride(from: 0, to: n, by: paso).map { .init(paginas: Array($0..<min($0 + paso, n))) }
        case .rangos:
            partes = try Archivos.rangos(o.rangos, total: n).map { .init(paginas: $0) }
            guard !partes.isEmpty else { throw ErrorPDF("Escribe qué páginas van en cada archivo, por ejemplo 1-3, 4-10.") }
        case .texto:
            let buscado = o.textoDivision.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !buscado.isEmpty else { throw ErrorPDF("Escribe el texto con el que empieza cada archivo.") }
            partes = PorContenido.porTexto(buscado, (0..<n).map { doc.page(at: $0)?.string ?? "" })
            guard partes.count > 1 || partes[0].nombre != nil else {
                throw ErrorPDF("\"\(buscado)\" no divide a \(url.lastPathComponent), porque no aparece o solo está en la primera página. Si es un escaneado, usa primero Reconocer texto.")
            }
        case .indice:
            partes = PorContenido.porIndice(doc)
            guard partes.count > 1 else { throw ErrorPDF("\(url.lastPathComponent) no trae un índice con capítulos. Prueba a dividirlo donde aparece un texto, por ejemplo Capítulo.") }
        case .blancas:
            var blancas: Set<Int> = []
            for i in 0..<n {
                try progreso.paso(i, de: n)
                if autoreleasepool(invoking: { PorContenido.esBlanca(doc.page(at: i)!) }) { blancas.insert(i) }
            }
            partes = PorContenido.porBlancas(n, blancas)
            guard !blancas.isEmpty, !partes.isEmpty else { throw ErrorPDF("\(url.lastPathComponent) no tiene páginas en blanco que separen sus partes.") }
        }
        // Los archivos quedan juntos en una carpeta nueva para no llenar la de origen.
        let base = url.deletingPathExtension().lastPathComponent
        let dentro = Archivos.libre(carpeta ?? url.deletingLastPathComponent(), tr("\(base) (dividido)"), "")
        try FileManager.default.createDirectory(at: dentro, withIntermediateDirectories: true)
        var archivos: [URL] = []
        for (i, parte) in partes.enumerated() {
            try progreso.paso(i, de: partes.count)
            let g = parte.paginas
            let nombre = parte.nombre.map { "\(base) \(PorContenido.paraArchivo($0))" }
                ?? (g.count == 1 ? tr("\(base) pág. \(g[0] + 1)") : tr("\(base) págs. \(g[0] + 1)-\(g.last! + 1)"))
            let salida = Archivos.libre(dentro, nombre, "pdf")
            try autoreleasepool {
                let nuevo = DocPDF()
                nuevo.sumar(f, g.map { PaginaPuesta(indice: $0) }, adjuntos: false, ficha: true)
                try guardar(nuevo, en: salida)
            }
            archivos.append(salida)
        }
        return Resultado(archivos: archivos)
    }

    /// Guarda el PDF con el orden, los giros y las páginas que se dejaron en la ventana.
    public static func organizar(_ url: URL, _ orden: [PaginaPuesta], en carpeta: URL?) throws -> Resultado {
        try sacar(url, orden, Funcion.organizar.sufijo, adjuntos: true, carpeta)
    }

    /// Guarda aparte las páginas escogidas. Los adjuntos se quedan en el original, porque son de todo el documento.
    public static func extraer(_ url: URL, _ orden: [PaginaPuesta], en carpeta: URL?) throws -> Resultado {
        try sacar(url, orden, tr("extraído"), adjuntos: false, carpeta)
    }

    private static func sacar(_ url: URL, _ orden: [PaginaPuesta], _ sufijo: String, adjuntos: Bool, _ carpeta: URL?) throws -> Resultado {
        guard !orden.isEmpty else { throw ErrorPDF("El PDF quedaría sin páginas.") }
        let nuevo = DocPDF(), salida = Archivos.salida(para: url, sufijo: sufijo, en: carpeta)
        nuevo.sumar(try fuente(url).1, orden, adjuntos: adjuntos, ficha: true)
        try guardar(nuevo, en: salida)
        return Resultado(archivos: [salida])
    }

    /// Deja visible solo lo marcado en una página. En las demás se recorta la misma parte, según su tamaño.
    public static func recortar(_ url: URL, marca: CGRect, en pagina: Int, soloEsa: Bool, carpeta: URL?) throws -> Resultado {
        let doc = try Archivos.abrirEstructura(url), paginas = doc.paginas()
        guard pagina < paginas.count else { throw ErrorPDF("Falta la página \(pagina + 1).") }
        let t = doc.tamanoVisible(paginas[pagina]), v = marca.applying(doc.deVistaAPagina(paginas[pagina]).inverted())
        return try recortar(url, en: carpeta, soloEsa ? [pagina] : nil) { x in
            CGRect(x: v.minX / t.width * x.width, y: v.minY / t.height * x.height, width: v.width / t.width * x.width, height: v.height / t.height * x.height)
        }
    }

    static func recortar(_ url: URL, _ o: Opciones, en carpeta: URL?) throws -> Resultado {
        let mm = 72 / 25.4
        return try recortar(url, en: carpeta, nil) { t in
            CGRect(x: o.margenIzquierda * mm, y: o.margenAbajo * mm,
                   width: t.width - (o.margenIzquierda + o.margenDerecha) * mm, height: t.height - (o.margenArriba + o.margenAbajo) * mm)
        }
    }

    private static func recortar(_ url: URL, en carpeta: URL?, _ paginas: Set<Int>?, _ zona: (CGSize) -> CGRect) throws -> Resultado {
        let doc = try Archivos.abrirEstructura(url)
        for (i, p) in doc.paginas().enumerated() where paginas?.contains(i) ?? true {
            let r = zona(doc.tamanoVisible(p))
            guard r.width > 10, r.height > 10 else { throw ErrorPDF("Los márgenes son más grandes que la página \(i + 1).") }
            doc.editarDic(p) { $0["CropBox"] = .rect(r.applying(doc.deVistaAPagina(p))) }
        }
        let salida = Archivos.salida(para: url, sufijo: Funcion.recortar.sufijo, en: carpeta)
        try Archivos.guardar(doc.escribir(), en: salida)
        return Resultado(archivos: [salida], avisos: [tr("Lo recortado deja de verse, pero sigue dentro del archivo. Para borrar información usa Censurar.")])
    }
}
