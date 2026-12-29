import Foundation
import PDFKit

/// Una página en el orden nuevo: de qué archivo sale, cuál es y cuánto se gira.
public struct PaginaPuesta: Sendable, Hashable, Identifiable {
    public let id = UUID()
    public var archivo: Int
    public var indice: Int
    public var giro: Int

    public init(archivo: Int = 0, indice: Int, giro: Int = 0) {
        self.archivo = archivo
        self.indice = indice
        self.giro = giro
    }
}

public enum Paginas {
    /// Arma un PDF con las páginas dadas, en ese orden. Sirve para unir, quitar, extraer, ordenar y rotar.
    static func armar(_ docs: [PDFDocument], _ orden: [PaginaPuesta]) throws -> PDFDocument {
        guard !orden.isEmpty else { throw ErrorPDF("El PDF quedaría sin páginas.") }
        let nuevo = PDFDocument()
        for (i, p) in orden.enumerated() {
            guard let pagina = docs[p.archivo].page(at: p.indice)?.copy() as? PDFPage else { throw ErrorPDF("Falta la página \(p.indice + 1).") }
            pagina.rotation = (pagina.rotation + p.giro + 360) % 360
            nuevo.insert(pagina, at: i)
        }
        return nuevo
    }

    static func unir(_ urls: [URL], en carpeta: URL?, _ progreso: Progreso) throws -> Resultado {
        guard urls.count > 1 else { throw ErrorPDF("Agrega al menos dos PDF para unirlos.") }
        var docs: [PDFDocument] = [], orden: [PaginaPuesta] = []
        for (i, url) in urls.enumerated() {
            try progreso.paso(i, de: urls.count)
            docs.append(try Archivos.abrir(url))
            orden += (0..<docs[i].pageCount).map { PaginaPuesta(archivo: i, indice: $0) }
        }
        let salida = Archivos.salida(para: urls[0], sufijo: Funcion.unir.sufijo, en: carpeta)
        try Archivos.guardar(try armar(docs, orden), en: salida)
        return Resultado(archivos: [salida])
    }

    static func dividir(_ url: URL, _ o: Opciones, en carpeta: URL?, _ progreso: Progreso) throws -> Resultado {
        let doc = try Archivos.abrir(url), n = doc.pageCount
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
            try Archivos.guardar(try armar([doc], g.map { PaginaPuesta(indice: $0) }), en: salida)
            archivos.append(salida)
        }
        return Resultado(archivos: archivos)
    }

    /// Guarda el PDF con el orden, los giros y las páginas que se dejaron en la ventana.
    public static func organizar(_ url: URL, _ orden: [PaginaPuesta], sufijo: String = "organizado", en carpeta: URL?) throws -> Resultado {
        let salida = Archivos.salida(para: url, sufijo: sufijo, en: carpeta)
        try Archivos.guardar(try armar([try Archivos.abrir(url)], orden), en: salida)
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
