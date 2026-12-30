import Foundation
import PDFKit

public enum Contrasena {
    /// Los archivos que no tienen una contraseña en la lista, para avisarlo antes de empezar.
    public static func sinClave(_ urls: [URL], en lista: URL) async throws -> [URL] {
        let claves = try await Self.lista(lista)
        return urls.filter { (try? buscar($0, en: claves)) == nil }
    }

    static func proteger(_ url: URL, _ o: Opciones, en carpeta: URL?) throws -> Resultado {
        guard !o.clave.isEmpty else { throw ErrorPDF("Escribe la contraseña.") }
        let paginas = try Archivos.abrir(url).pageCount
        return try guardar(try Archivos.abrirEstructura(url), url, paginas, clave: o.clave, o, .proteger, carpeta)
    }

    /// Las contraseñas de una lista, por el nombre del archivo. Es nil si el mismo nombre está con dos distintas.
    static func lista(_ url: URL) async throws -> [String: String?] {
        var r: [String: String?] = [:]
        for f in try await Tabla.leer(url) where f.count > 1 && !f[0].isEmpty && !f[1].isEmpty {
            let n = llave(f[0])
            if let antes = r[n], antes != f[1] { r[n] = .some(nil) } else { r[n] = f[1] }
        }
        guard !r.isEmpty else { throw ErrorPDF("\(url.lastPathComponent) tiene que traer el nombre de cada archivo en la primera columna y su contraseña en la segunda.") }
        return r
    }

    /// El nombre de un archivo sin la extensión ni la diferencia entre mayúsculas y minúsculas.
    private static func llave(_ nombre: String) -> String {
        let n = (nombre as NSString).lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
        return n.hasSuffix(".pdf") ? String(n.dropLast(4)) : n
    }

    static func buscar(_ url: URL, en lista: [String: String?]) throws -> String {
        guard let c = lista[llave(url.lastPathComponent)] else { throw ErrorPDF("\(url.lastPathComponent) no está en la lista de contraseñas.") }
        guard let c else { throw ErrorPDF("\(url.lastPathComponent) está en la lista con dos contraseñas distintas.") }
        return c
    }

    static func cambiar(_ url: URL, _ o: Opciones, en carpeta: URL?) throws -> Resultado {
        guard !o.claveNueva.isEmpty else { throw ErrorPDF("Escribe la contraseña nueva.") }
        let (doc, paginas, i) = try abrir(url, o), propia = i == 0 ? "" : o.otrasClaves[i - 1].nueva
        return try guardar(doc, url, paginas, clave: propia.isEmpty ? o.claveNueva : propia, o, .cambiarClave, carpeta)
    }

    static func desbloquear(_ url: URL, _ o: Opciones, en carpeta: URL?) throws -> Resultado {
        let (doc, paginas, _) = try abrir(url, o)
        return try guardar(doc, url, paginas, clave: nil, o, .desbloquear, carpeta)
    }

    /// Abre un PDF que tiene contraseña con la primera que sirva, y dice cuál fue. PDFKit las prueba y cuenta las páginas.
    private static func abrir(_ url: URL, _ o: Opciones) throws -> (DocPDF, Int, Int) {
        let claves = [o.clave] + o.otrasClaves.map(\.actual)
        let n = url.lastPathComponent, datos = try Archivos.leer(url)
        guard let doc = PDFDocument(data: datos) else { throw ErrorPDF("\(n) no se puede abrir.") }
        guard doc.isEncrypted else { throw ErrorPDF("\(n) no tiene contraseña.") }
        guard let i = doc.isLocked ? claves.firstIndex(where: { !$0.isEmpty && doc.unlock(withPassword: $0) }) : 0 else {
            throw claves.count == 1 ? ErrorPDF("La contraseña de \(n) no es esa.") : ErrorPDF("Ninguna de las contraseñas abre \(n).")
        }
        do {
            return (try DocPDF(datos, clave: claves[i]), doc.pageCount, i)
        } catch let e as ErrorPDF {
            throw ErrorPDF("\(n): \(e.mensaje)")
        }
    }

    /// Guarda la copia con la contraseña dada, o sin ninguna, y no la entrega si PDFKit no la abre igual.
    private static func guardar(_ doc: DocPDF, _ url: URL, _ paginas: Int, clave: String?, _ o: Opciones, _ f: Funcion, _ carpeta: URL?) throws -> Resultado {
        let proteccion = try clave.map { c in
            // Otros programas no leen igual una contraseña con tildes o más larga.
            guard c.allSatisfy(\.isASCII), c.count <= 32 else {
                throw ErrorPDF("La contraseña puede tener hasta 32 letras sin tilde ni eñe, números y signos.")
            }
            // Si todo está permitido basta una contraseña. Si no, la de propietario es otra, al azar,
            // porque quien abre con la de propietario se salta los límites.
            let libre = o.permitirImprimir && o.permitirCopiar
            return Proteccion(clave: c, claveDueno: libre ? c : UUID().uuidString, permitirImprimir: o.permitirImprimir, permitirCopiar: o.permitirCopiar)
        }
        let datos = doc.escribir(con: proteccion)
        guard let prueba = PDFDocument(data: datos), prueba.isLocked == (clave != nil), prueba.isEncrypted == (clave != nil),
              clave.map({ prueba.unlock(withPassword: $0) }) ?? true, prueba.pageCount == paginas else {
            throw ErrorPDF("La copia de \(url.lastPathComponent) no quedó bien, así que no se guardó.")
        }
        let salida = Archivos.salida(para: url, sufijo: f.sufijo, en: carpeta)
        try Archivos.guardar(datos, en: salida)
        return Resultado(archivos: [salida])
    }
}
