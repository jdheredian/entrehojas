import Foundation

/// Todo lo que la app sabe hacer.
public enum Funcion: String, CaseIterable, Codable, Identifiable, Sendable {
    case unir, dividir, organizar, recortar
    case editarTexto, numerar, marcaDeAgua, formularios, comparar
    case imagenesAPdf, officeAPdf, htmlAPdf
    case pdfAWord, pdfAExcel, pdfAPowerPoint, pdfAImagenes, pdfAMarkdown, pdfAPdfA
    case comprimir, reparar, ocr
    case proteger, desbloquear, firmar, censurar
    case traducir, resumir

    public var id: String { rawValue }

    public var nombre: String {
        switch self {
        case .unir: "Unir PDF"
        case .dividir: "Dividir PDF"
        case .organizar: "Ordenar, rotar, quitar y extraer páginas"
        case .recortar: "Recortar márgenes"
        case .editarTexto: "Editar texto"
        case .numerar: "Numerar páginas"
        case .marcaDeAgua: "Poner marca de agua"
        case .formularios: "Llenar y crear formularios"
        case .comparar: "Comparar dos PDF"
        case .imagenesAPdf: "Imágenes a PDF"
        case .officeAPdf: "Word, Excel y PowerPoint a PDF"
        case .htmlAPdf: "HTML a PDF"
        case .pdfAWord: "PDF a Word"
        case .pdfAExcel: "PDF a Excel"
        case .pdfAPowerPoint: "PDF a PowerPoint"
        case .pdfAImagenes: "PDF a imágenes"
        case .pdfAMarkdown: "PDF a Markdown"
        case .pdfAPdfA: "PDF a PDF/A"
        case .comprimir: "Comprimir"
        case .reparar: "Reparar"
        case .ocr: "Reconocer texto (OCR)"
        case .proteger: "Poner contraseña"
        case .desbloquear: "Quitar contraseña"
        case .firmar: "Firmar"
        case .censurar: "Censurar"
        case .traducir: "Traducir"
        case .resumir: "Resumir"
        }
    }

    /// Lo que se agrega al nombre del archivo de salida.
    var sufijo: String {
        switch self {
        case .unir: "unido"
        case .dividir: "parte"
        case .organizar: "organizado"
        case .recortar: "recortado"
        case .editarTexto: "editado"
        case .numerar: "numerado"
        case .marcaDeAgua: "con marca"
        case .formularios: "formulario"
        case .comparar: "comparación"
        case .comprimir: "comprimido"
        case .reparar: "reparado"
        case .ocr: "con texto"
        case .proteger: "con contraseña"
        case .desbloquear: "sin contraseña"
        case .firmar: "firmado"
        case .censurar: "censurado"
        case .traducir: "traducido"
        case .resumir: "resumen"
        case .pdfAPdfA: "PDF-A"
        default: ""
        }
    }

    /// Las extensiones que recibe.
    public var entradas: [String] {
        switch self {
        case .imagenesAPdf: ["jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "webp", "gif", "bmp"]
        case .officeAPdf: ["doc", "docx", "odt", "rtf", "xls", "xlsx", "ods", "csv", "ppt", "pptx", "odp"]
        case .htmlAPdf: ["html", "htm"]
        default: ["pdf"]
        }
    }

    /// Las que reciben un PDF, devuelven un PDF y no necesitan que alguien marque algo en la página.
    public static let encadenables: [Funcion] = [
        .unir, .recortar, .numerar, .marcaDeAgua, .comprimir, .reparar, .ocr, .pdfAPdfA, .proteger, .desbloquear,
    ]
}

/// Lo que se puede escoger en cada función. Cada una usa solo lo suyo.
public struct Opciones: Codable, Equatable, Sendable {
    public enum Division: String, Codable, CaseIterable, Sendable { case cadaTantas, rangos }
    public enum Lugar: String, Codable, CaseIterable, Sendable {
        case arribaIzquierda, arribaCentro, arribaDerecha, abajoIzquierda, abajoCentro, abajoDerecha
    }
    public enum FormatoNumero: String, Codable, CaseIterable, Sendable { case solo, deTotal, pagina, paginaDeTotal }
    public enum Compresion: String, Codable, CaseIterable, Sendable { case baja, media, alta }
    public enum FormatoImagen: String, Codable, CaseIterable, Sendable { case jpg, png }
    public enum TamanoHoja: String, Codable, CaseIterable, Sendable { case comoImagen, carta, a4 }

    public var division = Division.cadaTantas
    public var cadaTantas = 1
    public var rangos = ""

    public var margenArriba = 0.0, margenAbajo = 0.0, margenIzquierda = 0.0, margenDerecha = 0.0

    public var lugar = Lugar.abajoCentro
    public var formatoNumero = FormatoNumero.solo
    public var primerNumero = 1
    public var desdePagina = 1
    public var tamanoNumero = 10.0

    public var textoMarca = "BORRADOR"
    public var imagenMarca: URL?
    public var opacidad = 0.2
    public var giroMarca = 45.0
    public var tamanoMarca = 72.0
    public var mosaico = false
    public var marcaDebajo = false

    public var compresion = Compresion.media
    public var formatoImagen = FormatoImagen.jpg
    public var puntosPorPulgada = 150
    public var soloImagenesDentro = false
    public var hoja = TamanoHoja.comoImagen
    public var margenHoja = 0.0
    public var ocrEnTodas = false
    public var versionPdfA = 2

    /// Las contraseñas no se guardan en ningún archivo.
    public var clave = ""
    public var permitirImprimir = true
    public var permitirCopiar = true

    public var idiomaDesde = "en"
    public var idiomaHasta = "es"

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case division, cadaTantas, rangos, margenArriba, margenAbajo, margenIzquierda, margenDerecha
        case lugar, formatoNumero, primerNumero, desdePagina, tamanoNumero
        case textoMarca, imagenMarca, opacidad, giroMarca, tamanoMarca, mosaico, marcaDebajo
        case compresion, formatoImagen, puntosPorPulgada, soloImagenesDentro, hoja, margenHoja, ocrEnTodas, versionPdfA
        case permitirImprimir, permitirCopiar, idiomaDesde, idiomaHasta
    }
}

public struct Resultado: Sendable {
    public var archivos: [URL]
    /// Lo que la persona debe saber del resultado, como una página que no se pudo procesar igual que las demás.
    public var avisos: [String] = []
    public var texto: String?

    public init(archivos: [URL], avisos: [String] = [], texto: String? = nil) {
        self.archivos = archivos
        self.avisos = avisos
        self.texto = texto
    }
}

/// Informa cuánto va del trabajo. También es donde se atiende una cancelación.
public struct Progreso: Sendable {
    let informar: @Sendable (Int, Int) -> Void
    public init(_ informar: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) { self.informar = informar }

    func paso(_ hecho: Int, de total: Int) throws {
        try Task.checkCancellation()
        informar(hecho, total)
    }
}
