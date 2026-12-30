import Foundation

/// Todo lo que la app sabe hacer.
public enum Funcion: String, CaseIterable, Codable, Identifiable, Sendable {
    case unir, dividir, organizar, girar, quitarPaginas, recortar
    case editarTexto, numerar, marcaDeAgua, formularios, comparar
    case imagenesAPdf, officeAPdf, htmlAPdf
    case pdfAWord, pdfAExcel, pdfAPowerPoint, pdfAImagenes, pdfAMarkdown, pdfAPdfA
    case comprimir, reparar, ocr
    case proteger, cambiarClave, desbloquear, firmar, censurar
    case traducir, resumir

    public var id: String { rawValue }

    public var nombre: String {
        switch self {
        case .unir: tr("Unir PDF")
        case .dividir: tr("Dividir PDF")
        case .organizar: tr("Organizar páginas")
        case .girar: tr("Girar páginas")
        case .quitarPaginas: tr("Quitar páginas")
        case .recortar: tr("Recortar márgenes")
        case .editarTexto: tr("Editar PDF")
        case .numerar: tr("Numerar páginas")
        case .marcaDeAgua: tr("Poner marca de agua")
        case .formularios: tr("Llenar y crear formularios")
        case .comparar: tr("Comparar dos PDF")
        case .imagenesAPdf: tr("Imágenes a PDF")
        case .officeAPdf: tr("Word, Excel y PowerPoint a PDF")
        case .htmlAPdf: tr("HTML a PDF")
        case .pdfAWord: tr("PDF a Word")
        case .pdfAExcel: tr("PDF a Excel")
        case .pdfAPowerPoint: tr("PDF a PowerPoint")
        case .pdfAImagenes: tr("PDF a imágenes")
        case .pdfAMarkdown: tr("PDF a Markdown")
        case .pdfAPdfA: tr("PDF a PDF/A")
        case .comprimir: tr("Comprimir")
        case .reparar: tr("Reparar")
        case .ocr: tr("Reconocer texto (OCR)")
        case .proteger: tr("Poner contraseña")
        case .cambiarClave: tr("Cambiar contraseña")
        case .desbloquear: tr("Quitar contraseña")
        case .firmar: tr("Firmar")
        case .censurar: tr("Censurar")
        case .traducir: tr("Traducir")
        case .resumir: tr("Resumir")
        }
    }

    /// Lo que se agrega al nombre del archivo de salida.
    var sufijo: String {
        switch self {
        case .unir: tr("unido")
        case .dividir: tr("parte")
        case .organizar: tr("organizado")
        case .girar: tr("girado")
        case .quitarPaginas: tr("con menos páginas")
        case .recortar: tr("recortado")
        case .editarTexto: tr("editado")
        case .numerar: tr("numerado")
        case .marcaDeAgua: tr("con marca")
        case .formularios: tr("formulario")
        case .comparar: tr("comparación")
        case .comprimir: tr("comprimido")
        case .reparar: tr("reparado")
        case .ocr: tr("con texto")
        case .proteger: tr("con contraseña")
        case .cambiarClave: tr("contraseña nueva")
        case .desbloquear: tr("sin contraseña")
        case .firmar: tr("firmado")
        case .censurar: tr("censurado")
        case .traducir: tr("traducido")
        case .resumir: tr("resumen")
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

    /// Las que toman todos los archivos y devuelven uno solo.
    public var junta: Bool { [.unir, .imagenesAPdf].contains(self) }

    /// El programa que necesita y que no viene con la app.
    public var programa: Externo? {
        switch self {
        case .officeAPdf: .libreOffice
        case .pdfAMarkdown: .docling
        case .pdfAPdfA: .ghostscript
        default: nil
        }
    }

    /// Si se puede ver cómo queda antes de guardarlo: sola, porque es rápido, o cuando la persona lo pide.
    public enum Previa: Sendable { case sola, alPedir, ninguna }
    public var previa: Previa {
        switch self {
        case .unir, .dividir, .girar, .quitarPaginas, .recortar, .numerar, .marcaDeAgua, .imagenesAPdf, .htmlAPdf, .comprimir, .reparar, .cambiarClave, .desbloquear: .sola
        case .pdfAWord, .pdfAExcel, .pdfAPowerPoint, .pdfAImagenes, .pdfAMarkdown, .pdfAPdfA, .officeAPdf, .traducir: .alPedir
        default: .ninguna
        }
    }

    /// Las que reciben un PDF, devuelven un PDF y no necesitan que alguien marque algo en la página.
    public static let encadenables: [Funcion] = [
        .unir, .girar, .quitarPaginas, .recortar, .numerar, .marcaDeAgua, .comprimir, .reparar, .ocr, .pdfAPdfA, .proteger, .desbloquear,
    ]
}

/// La contraseña de otro grupo de archivos y la que la reemplaza. Si la nueva queda vacía, se usa la del primer grupo.
public struct OtraClave: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public var actual = ""
    public var nueva = ""

    public init() {}
}

/// Lo que se puede escoger en cada función. Cada una usa solo lo suyo.
public struct Opciones: Codable, Equatable, Sendable {
    public enum Division: String, Codable, CaseIterable, Sendable { case cadaTantas, rangos, texto, indice, blancas }
    public enum Cuales: String, Codable, CaseIterable, Sendable { case todas, primera, ultima, blancas, escritas }
    public enum Lugar: String, Codable, CaseIterable, Sendable {
        case arribaIzquierda, arribaCentro, arribaDerecha, abajoIzquierda, abajoCentro, abajoDerecha
    }
    public enum FormatoNumero: String, Codable, CaseIterable, Sendable { case solo, deTotal, pagina, paginaDeTotal }
    public enum Compresion: String, Codable, CaseIterable, Sendable { case baja, media, alta }
    public enum FormatoImagen: String, Codable, CaseIterable, Sendable { case jpg, png }
    public enum TamanoHoja: String, Codable, CaseIterable, Sendable { case comoImagen, carta, a4 }

    /// Al unir, un PDF por cada carpeta de donde vienen los archivos. No se usa en los flujos.
    public var unirPorCarpeta = false

    public var division = Division.cadaTantas
    public var cadaTantas = 1
    public var rangos = ""
    public var textoDivision = ""

    /// Las páginas que se giran o se quitan. Las escritas van en `paginas`, como "1-3, 5".
    public var girarCuales = Cuales.todas
    public var quitarCuales = Cuales.escritas
    public var paginas = ""
    public var giroPaginas = 90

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
    /// Una hoja de cálculo más ancha que la página se reduce hasta que quepa.
    public var ajustarAncho = true
    public var ocrEnTodas = false
    /// El idioma del documento. Decide qué cifra es "1.322" cuando el documento no alcanza para saberlo, y qué letras busca el OCR.
    public var idiomaDocumento = Idioma.deLaApp
    public var versionPdfA = 2

    /// Las contraseñas no se guardan en ningún archivo.
    public var clave = ""
    public var claveNueva = ""
    /// Las de otros grupos de archivos. En cada archivo se prueban todas, así que no hay que decir cuál es de cuál.
    public var otrasClaves: [OtraClave] = []
    /// El Excel o CSV con la contraseña de cada archivo. Tampoco se guarda.
    public var listaClaves: URL?
    public var permitirImprimir = true
    public var permitirCopiar = true

    public var idiomaDesde = "en"
    public var idiomaHasta = "es"

    /// Quién escribe el resumen. Sin escoger, el de Apple si está activo y si no Ollama.
    public var modelo: Resumir.Modelo?
    public var idiomaResumen = Idioma.deLaApp

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case division, cadaTantas, rangos, textoDivision, girarCuales, quitarCuales, paginas, giroPaginas, margenArriba, margenAbajo, margenIzquierda, margenDerecha
        case lugar, formatoNumero, primerNumero, desdePagina, tamanoNumero
        case textoMarca, imagenMarca, opacidad, giroMarca, tamanoMarca, mosaico, marcaDebajo
        case compresion, formatoImagen, puntosPorPulgada, soloImagenesDentro, hoja, margenHoja, ocrEnTodas, idiomaDocumento, versionPdfA
        case permitirImprimir, permitirCopiar, idiomaDesde, idiomaHasta, modelo, idiomaResumen
    }
}

/// Un archivo de la lista que no se pudo procesar y por qué.
public struct Falla: Equatable, Sendable {
    public let archivo: URL
    public let mensaje: String
}

public struct Resultado: Sendable {
    public var archivos: [URL]
    /// Lo que la persona debe saber del resultado, como una página que no se pudo procesar igual que las demás.
    public var avisos: [String] = []
    public var texto: String?
    public var fallas: [Falla] = []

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
