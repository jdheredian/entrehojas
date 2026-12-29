import Foundation

/// Un texto en el idioma de la app. En el código van en español, y la traducción está en Recursos/en.lproj.
public func tr(_ clave: String.LocalizationValue) -> String { String(localized: clave) }

/// Los idiomas de la app, que también son los de sus documentos.
public enum Idioma: String, Codable, CaseIterable, Sendable {
    case es, en

    /// El que está usando la app. En las pruebas no hay app armada y queda en español.
    public static var deLaApp: Idioma {
        guard Bundle.main.localizations.contains("es") else { return .es }
        return Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true ? .en : .es
    }

    /// Se escribe igual en los dos idiomas, para que cualquiera encuentre el suyo.
    public var nombre: String { self == .es ? "Español" : "English" }

    /// En qué orden prueba Vision los idiomas al leer una imagen.
    var paraLeer: [String] { self == .es ? ["es-ES", "en-US"] : ["en-US", "es-ES"] }
}
