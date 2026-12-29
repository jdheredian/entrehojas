import Foundation
import NaturalLanguage
import PDFKit

/// Los datos de una persona que la app sabe buscar en un texto.
public enum DatoPersonal: String, CaseIterable, Sendable {
    case nombres, correos, telefonos, documentos, cuentas, direcciones

    public var nombre: String {
        switch self {
        case .nombres: tr("Nombres")
        case .correos: tr("Correos")
        case .telefonos: tr("Teléfonos")
        case .documentos: tr("Cédulas y NIT")
        case .cuentas: tr("Tarjetas y cuentas")
        case .direcciones: tr("Direcciones")
        }
    }
}

/// Un dato encontrado y todos los sitios donde aparece.
public struct Hallazgo: Identifiable, Sendable {
    public struct Lugar: Hashable, Sendable {
        public var pagina: Int
        public var rect: CGRect
    }
    public var clase: DatoPersonal
    public var texto: String
    public var lugares: [Lugar]
    public var id: String { "\(clase.rawValue) \(texto)" }
}

public enum DatosPersonales {
    /// Busca los datos en todo el documento. Todo se hace en el equipo. No encuentra el texto de un escaneado sin reconocer.
    public static func buscar(_ url: URL, _ clases: Set<DatoPersonal>) throws -> [Hallazgo] {
        let doc = try Archivos.abrir(url)
        var orden: [String] = [], hallados: [String: Hallazgo] = [:]
        func agregar(_ clase: DatoPersonal, _ texto: String, _ lugares: [Hallazgo.Lugar]) {
            let clave = "\(clase.rawValue) \(texto.lowercased())"
            if hallados[clave] == nil {
                orden.append(clave)
                hallados[clave] = Hallazgo(clase: clase, texto: texto, lugares: [])
            }
            for l in lugares where !hallados[clave]!.lugares.contains(where: { $0.pagina == l.pagina && $0.rect.insetBy(dx: 1, dy: 1).intersects(l.rect) }) {
                hallados[clave]!.lugares.append(l)
            }
        }
        let textos = (0..<doc.pageCount).map { doc.page(at: $0)?.string ?? "" }
        func lugares(_ i: Int, _ rango: NSRange) -> [Hallazgo.Lugar] {
            guard let p = doc.page(at: i) else { return [] }
            return (p.selection(for: rango)?.selectionsByLine() ?? []).map { .init(pagina: i, rect: $0.bounds(for: p)) }.filter { $0.rect.width > 0 }
        }
        for (i, texto) in textos.enumerated() {
            for (clase, rango) in detectar(texto, clases) {
                let s = (texto as NSString).substring(with: rango)
                agregar(clase, s.split(whereSeparator: \.isWhitespace).joined(separator: " "), lugares(i, rango))
            }
        }
        // Un dato que se reconoció una vez se busca en todo el documento, porque en otra página puede estar donde no se reconoce solo.
        let llanos = textos.map(llano)
        for clave in orden {
            let h = hallados[clave]!, palabras = llano(h.texto).split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            let patron = try! NSRegularExpression(pattern: #"(?<![\p{L}\d])"# + palabras.joined(separator: #"\s+"#) + #"(?![\p{L}\d])"#)
            for (i, s) in llanos.enumerated() {
                for m in patron.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)) { agregar(h.clase, h.texto, lugares(i, m.range)) }
            }
        }
        return orden.compactMap { hallados[$0] }.filter { !$0.lugares.isEmpty }.map { h in
            var h = h
            h.lugares.sort { ($0.pagina, -$0.rect.maxY, $0.rect.minX) < ($1.pagina, -$1.rect.maxY, $1.rect.minX) }
            return h
        }
    }

    /// El texto sin tildes ni mayúsculas, con el mismo largo para que los lugares coincidan.
    private static func llano(_ s: String) -> String {
        let r = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return r.utf16.count == s.utf16.count ? r : s
    }

    // MARK: En un texto

    private static let correo = #"[\p{L}\d._%+-]+@[\p{L}\d-]+(\.[\p{L}\d-]+)+"#
    /// El número que sigue al nombre de un documento, como "C.C. 52.123.456" o "Passport No. AB123456".
    private static let conNombre = #"(?i)(?<![\p{L}\d])(?:c\.?\s?c\.?|c[ée]dula|nit|t\.\s?i\.?|c\.\s?e\.?|pasaporte|passport|rut|dni|nie|curp|rfc|cpf|cnpj|ssn|ein|social security|tax id|documento de identidad|identificaci[óo]n|identidad)(?![\p{L}\d])[^\d\n]{0,32}?([A-Z]{0,4}\d[\dA-Z]*(?:[.\-  ]?\d[\dA-Z]*)*)"#
    private static let conForma = #"(?<![\d.$-])(?:\d{3}\.\d{3}\.\d{3}-\d|\d{9}-\d|1\.\d{3}\.\d{3}\.\d{3}|\d{3}-\d{2}-\d{4}|\d{8}-?[A-HJ-NP-TV-Z])(?![\d\p{L}-]|\.\d)"#
    private static let cuenta = #"(?i)(?<!\p{L})(?:cuenta|account|iban|acct)(?!\p{L})[^\d\n]{0,40}?([A-Z]{0,2}\d[\dA-Z]*(?:[.\- ]?\d[\dA-Z]*)+)"#
    private static let iban = #"(?<![\p{L}\d])[A-Z]{2}\d{2}(?: ?[A-Z\d]{4}){3,7}(?: ?[A-Z\d]{1,3})?(?![\p{L}\d])"#
    private static let tarjeta = #"(?<![\d.])\d(?:[ -]?\d){12,18}(?![\d.]\d)"#
    private static let telefono = #"(?<![\d.$-])(?:\+\d{1,3}[ .-]?)?(?:3\d{2}[ .-]?\d{3}[ .-]?\d{4}|\(?60\d\)?[ .-]?\d{3}[ .-]?\d{4}|\(\d{3}\) ?\d{3}[ .-]\d{4}|\d{3}[ .-]\d{3}[ .-]\d{4})(?![\d-]|\.\d)"#
    private static let direccion = #"(?i)(?<!\p{L})(?:calle|carrera|avenida|diagonal|transversal|circular|autopista|cll|cra|kra|kr|cl|av|dg|tv)\.?\s+\d+\s?[A-Z]{0,2}(?:\s+(?:bis|sur|norte|este|oeste))*\s*(?:#|no\.?|n[°º]\.?|n[úu]mero|-)\s*\d+\s?[A-Z]{0,2}(?:\s*-\s*\d+)?(?:\s+(?:sur|norte|este|oeste))?(?:,?\s+(?:apto|apartamento|oficina|of|torre|piso|casa|interior|int)\.?\s*\d+[A-Z]?)*"#
    /// Un nombre después de un trato o de su rótulo, que el modelo de macOS a veces no reconoce.
    private static let conTrato = #"(?<!\p{L})(?:[Ss]eñora?|[Ss]r(?:a|\.a)?\.?|[Dd]ra?\.|[Dd]oñ?a|[Mm]rs?\.?|[Mm]s\.?|[Nn]ombres?(?: y apellidos| completo)?|[Nn]ame|[Pp]aciente|[Ee]mpleado|[Ee]mployee|[Tt]itular)\s*:?[ \t]+((?:\p{Lu}[\p{L}'-]+[ \t]+(?:de[ \t]+|la[ \t]+|del[ \t]+)*){0,4}\p{Lu}[\p{L}'-]+)"#

    /// Los datos de cada clase en un texto, con su lugar. Un mismo pedazo queda en una sola clase.
    static func detectar(_ texto: String, _ clases: Set<DatoPersonal>) -> [(clase: DatoPersonal, rango: NSRange)] {
        var r: [(clase: DatoPersonal, rango: NSRange)] = []
        let ns = texto as NSString, todo = NSRange(location: 0, length: ns.length)
        func poner(_ clase: DatoPersonal, _ rango: NSRange) {
            // Se quitan los signos que quedaron al final, como el punto de la frase.
            var x = rango
            while x.length > 0, ".,;:- \n".contains(ns.substring(with: NSRange(location: x.location + x.length - 1, length: 1))) { x.length -= 1 }
            guard x.length > 0, !r.contains(where: { NSIntersectionRange($0.rango, x).length > 0 }) else { return }
            r.append((clase, x))
        }
        func porPatron(_ patron: String, _ clase: DatoPersonal, grupo: Int = 0, si vale: (String) -> Bool = { _ in true }) {
            for m in try! NSRegularExpression(pattern: patron).matches(in: texto, range: todo) where vale(ns.substring(with: m.range(at: grupo))) { poner(clase, m.range(at: grupo)) }
        }
        func cifras(_ s: String) -> Int { s.filter(\.isNumber).count }

        // El orden importa: lo que se reconoce con más seguridad va primero. Se buscan todas las clases para que
        // un número de cédula no aparezca como teléfono cuando la persona solo pidió teléfonos.
        porPatron(correo, .correos)
        porPatron(iban, .cuentas)
        porPatron(tarjeta, .cuentas, si: esTarjeta)
        porPatron(conNombre, .documentos, grupo: 1) { cifras($0) >= 5 }
        porPatron(cuenta, .cuentas, grupo: 1) { cifras($0) >= 6 }
        porPatron(conForma, .documentos)
        porPatron(direccion, .direcciones)
        porPatron(telefono, .telefonos)
        let tipos: NSTextCheckingResult.CheckingType = [.phoneNumber, .address]
        for m in try! NSDataDetector(types: tipos.rawValue).matches(in: texto, range: todo) {
            if m.resultType == .address {
                // macOS también llama dirección a una ciudad sola.
                if m.addressComponents?[.street] != nil { poner(.direcciones, m.range) }
            } else {
                let s = ns.substring(with: m.range)
                // Con una raya larga es un rango, como 5150–5250.
                if (7...15).contains(cifras(s)), !s.contains("–") { poner(.telefonos, m.range) }
            }
        }
        if clases.contains(.nombres) { nombres(texto).forEach { poner(.nombres, $0) } }
        return r.filter { clases.contains($0.clase) }.sorted { $0.rango.location < $1.rango.location }
    }

    /// El último dígito de una tarjeta se calcula con los demás, así que un número cualquiera casi nunca lo cumple.
    static func esTarjeta(_ s: String) -> Bool {
        let d = s.compactMap(\.wholeNumberValue)
        guard (13...19).contains(d.count), Set(d).count > 1 else { return false }
        return d.reversed().enumerated().reduce(0) { t, x in
            let doble = x.element * 2
            return t + (x.offset % 2 == 0 ? x.element : doble > 9 ? doble - 9 : doble)
        } % 10 == 0
    }

    private static func nombres(_ texto: String) -> [NSRange] {
        // El modelo se guía por las mayúsculas iniciales, así que un renglón todo en mayúsculas se le pasa con solo las iniciales.
        let renglones = texto.components(separatedBy: "\n").map { s in
            let c = s == s.uppercased() ? s.capitalized : s
            return c.utf16.count == s.utf16.count ? c : s
        }
        let leido = renglones.joined(separator: "\n"), todo = leido.startIndex..<leido.endIndex
        let idioma = NLLanguageRecognizer()
        idioma.languageConstraints = [.spanish, .english, .portuguese, .french, .italian, .german]
        idioma.processString(leido)
        let g = NLTagger(tagSchemes: [.nameType])
        g.string = leido
        if let i = idioma.dominantLanguage { g.setLanguage(i, range: todo) }
        var completos: [NSRange] = [], sueltos: [NSRange] = []
        g.enumerateTags(in: todo, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { clase, r in
            // El modelo a veces incluye palabras comunes de la frase, que van en minúscula.
            let menores: Set<Substring> = ["de", "del", "la", "las", "los", "y", "e", "da", "do", "dos", "van", "von", "der", "di"]
            if clase == .personalName, leido[r].split(whereSeparator: \.isWhitespace).allSatisfy({ $0.first!.isUppercase || menores.contains($0) }) {
                if leido[r].contains(where: \.isWhitespace) { completos.append(NSRange(r, in: leido)) } else { sueltos.append(NSRange(r, in: leido)) }
            }
            return true
        }
        for m in try! NSRegularExpression(pattern: conTrato).matches(in: leido, range: NSRange(todo, in: leido)) { completos.append(m.range(at: 1)) }
        // Sin el trato, "Sra. Ana Pérez" también se encuentra donde dice solo "Ana Pérez".
        let trato = try! NSRegularExpression(pattern: #"^(?:señora?|sra?|dra?|doñ?a|don|mrs?|ms)\.?\s+"#, options: .caseInsensitive)
        completos = completos.map { r in
            guard let m = trato.firstMatch(in: leido, range: r) else { return r }
            return NSRange(location: r.location + m.range.length, length: r.length - m.range.length)
        }
        // Una palabra sola solo cuenta si hace parte de un nombre completo, porque el modelo confunde cargos con nombres.
        let ns = leido as NSString, partes = Set(completos.flatMap { ns.substring(with: $0).split(whereSeparator: \.isWhitespace).map(String.init) })
        return completos.sorted { $0.length > $1.length } + sueltos.filter { partes.contains(ns.substring(with: $0)) }
    }
}
