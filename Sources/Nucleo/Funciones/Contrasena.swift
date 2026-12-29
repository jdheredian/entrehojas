import Foundation
import PDFKit

enum Contrasena {
    static func proteger(_ url: URL, _ o: Opciones, en carpeta: URL?) throws -> Resultado {
        guard !o.clave.isEmpty else { throw ErrorPDF("Escribe la contraseña.") }
        // El cifrado del sistema solo recibe estos caracteres.
        guard o.clave.allSatisfy({ $0.isASCII }), o.clave.count <= 32 else {
            throw ErrorPDF("La contraseña puede tener hasta 32 letras sin tilde ni eñe, números y signos.")
        }
        let doc = try Archivos.abrir(url)
        var permisos = PDFAccessPermissions.allowsContentAccessibility.rawValue
        if o.permitirImprimir {
            permisos |= PDFAccessPermissions.allowsLowQualityPrinting.rawValue | PDFAccessPermissions.allowsHighQualityPrinting.rawValue
        }
        if o.permitirCopiar { permisos |= PDFAccessPermissions.allowsContentCopying.rawValue }
        // Si todo está permitido basta una contraseña. Si no, la de propietario es otra, al azar,
        // porque quien abre con la de propietario se salta los límites.
        let libre = o.permitirImprimir && o.permitirCopiar
        let salida = Archivos.salida(para: url, sufijo: Funcion.proteger.sufijo, en: carpeta)
        try Archivos.guardar(doc, en: salida, opciones: [
            .userPasswordOption: o.clave,
            .ownerPasswordOption: libre ? o.clave : UUID().uuidString,
            .accessPermissionsOption: permisos,
        ])
        guard let prueba = PDFDocument(url: salida), prueba.isLocked, prueba.unlock(withPassword: o.clave) else {
            try? FileManager.default.removeItem(at: salida)
            throw ErrorPDF("El PDF no quedó protegido, así que no se guardó.")
        }
        return Resultado(archivos: [salida])
    }

    static func desbloquear(_ url: URL, _ o: Opciones, en carpeta: URL?) throws -> Resultado {
        guard let doc = PDFDocument(data: try Archivos.leer(url)) else { throw ErrorPDF("\(url.lastPathComponent) no se puede abrir.") }
        guard doc.isEncrypted else { throw ErrorPDF("\(url.lastPathComponent) no tiene contraseña.") }
        guard !doc.isLocked || doc.unlock(withPassword: o.clave) else { throw ErrorPDF("La contraseña de \(url.lastPathComponent) no es esa.") }
        // Las páginas pasan a un documento nuevo, que nace sin cifrar.
        let nuevo = try Paginas.armar([doc], (0..<doc.pageCount).map { PaginaPuesta(indice: $0) })
        nuevo.documentAttributes = doc.documentAttributes
        let salida = Archivos.salida(para: url, sufijo: Funcion.desbloquear.sufijo, en: carpeta)
        try Archivos.guardar(nuevo, en: salida)
        return Resultado(archivos: [salida])
    }
}
