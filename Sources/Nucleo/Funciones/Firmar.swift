import CoreText
import Foundation
import PDFKit
import Security

/// Lo que se ve de una firma: un trazo hecho a mano, una imagen o un nombre escrito.
public enum Rubrica: Sendable {
    /// Cada trazo va de 0 a 1 en un cuadro con el origen abajo a la izquierda.
    case trazos([[CGPoint]], proporcion: Double)
    case imagen(URL)
    case nombre(String)
}

public enum Firmar {
    public struct Certificado {
        let identidad: SecIdentity
        let cadena: [SecCertificate]
        public let titular: String
    }

    /// Lee un certificado .p12 o .pfx. Queda solo en memoria, no en el llavero.
    public static func certificado(_ url: URL, clave: String) throws -> Certificado {
        var salida: CFArray?
        let r = SecPKCS12Import(try Archivos.leer(url) as CFData, [
            kSecImportExportPassphrase as String: clave, kSecImportToMemoryOnly as String: true,
        ] as CFDictionary, &salida)
        guard r != errSecAuthFailed, r != errSecPkcs12VerifyFailure else { throw ErrorPDF("La contraseña del certificado no es esa.") }
        guard r == errSecSuccess, let d = (salida as? [[String: Any]])?.first(where: { $0[kSecImportItemIdentity as String] != nil }) else {
            throw ErrorPDF("\(url.lastPathComponent) no tiene un certificado con el que se pueda firmar.")
        }
        let identidad = d[kSecImportItemIdentity as String] as! SecIdentity
        var cert: SecCertificate?
        SecIdentityCopyCertificate(identidad, &cert)
        return Certificado(identidad: identidad, cadena: d[kSecImportItemCertChain as String] as? [SecCertificate] ?? [],
                           titular: cert.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? "")
    }

    /// Firma en una zona de una página. Con certificado, además queda una firma digital que se puede verificar.
    public static func firmar(_ url: URL, pagina: Int, zona: CGRect, _ rubrica: Rubrica, certificado: Certificado?, en carpeta: URL?) throws -> Resultado {
        let datos = try Archivos.leer(url), salida = Archivos.salida(para: url, sufijo: Funcion.firmar.sufijo, en: carpeta)
        var doc = try Archivos.abrirEstructura(url)
        guard pagina < doc.paginas().count else { throw ErrorPDF("Escoge la página donde va la firma.") }
        let yaFirmado = doc.numeros.contains { doc.obtener($0).diccionario?["ByteRange"] != nil }
        guard let certificado else {
            guard !yaFirmado else {
                throw ErrorPDF("Este PDF ya tiene una firma digital y agregarle un trazo la dañaría. Fírmalo con tu certificado, que se agrega sin tocar la anterior.")
            }
            try trazar(doc, pagina, zona, rubrica)
            try Archivos.guardar(doc.escribir(), en: salida)
            return Resultado(archivos: [salida])
        }
        // Un PDF ya firmado se deja intacto y la firma nueva se agrega al final.
        if !yaFirmado { doc = try DocPDF(doc.escribir(compacto: false)) } else { doc = try DocPDF(datos) }
        let firmado = try firmaDigital(doc, pagina, zona, rubrica, certificado)
        guard PDFDocument(data: firmado) != nil else { throw ErrorPDF("La firma no quedó bien, así que no se guardó nada.") }
        try Archivos.guardar(firmado, en: salida)
        return Resultado(archivos: [salida], avisos: [tr("Firmado con el certificado de \(certificado.titular). Si el PDF se cambia después, la firma deja de ser válida.")])
    }

    /// El PDF con el trazo puesto, sin guardarlo ni usar el certificado. Sirve para ver cómo queda.
    public static func muestra(_ url: URL, pagina: Int, zona: CGRect, _ rubrica: Rubrica) throws -> Data {
        let doc = try Archivos.abrirEstructura(url)
        try trazar(doc, pagina, zona, rubrica)
        return doc.escribir()
    }

    private static func trazar(_ doc: DocPDF, _ pagina: Int, _ zona: CGRect, _ rubrica: Rubrica) throws {
        let p = doc.paginas()[pagina]
        try doc.superponer(en: [p]) { ctx, _, _ in
            try dibujar(rubrica, en: zona.applying(doc.deVistaAPagina(p).inverted()), ctx)
        }
    }

    private static func dibujar(_ rubrica: Rubrica, en r: CGRect, _ ctx: CGContext) throws {
        func encajar(_ ancho: Double, _ alto: Double) -> CGRect {
            let e = min(r.width / ancho, r.height / alto)
            return CGRect(x: r.midX - ancho * e / 2, y: r.midY - alto * e / 2, width: ancho * e, height: alto * e)
        }
        switch rubrica {
        case .trazos(let trazos, let proporcion):
            let c = encajar(proporcion, 1)
            ctx.setStrokeColor(CGColor(srgbRed: 0.05, green: 0.1, blue: 0.3, alpha: 1))
            ctx.setLineWidth(max(0.8, c.height / 40))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for t in trazos where !t.isEmpty {
                ctx.addPath(Figura.camino(t.map { CGPoint(x: c.minX + $0.x * c.width, y: c.minY + $0.y * c.height) }))
                ctx.strokePath()
            }
        case .imagen(let url):
            guard let f = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(f, 0, nil) else {
                throw ErrorPDF("No se pudo leer la imagen \(url.lastPathComponent).")
            }
            ctx.draw(img, in: encajar(Double(img.width), Double(img.height)))
        case .nombre(let s):
            let f = CTFontCreateWithName("SnellRoundhand" as CFString, 40, nil)
            let l = Marcas.linea(s, f, CGColor(srgbRed: 0.05, green: 0.1, blue: 0.3, alpha: 1))
            let ancho = max(1, CTLineGetTypographicBounds(l, nil, nil, nil)), c = encajar(ancho, 50)
            ctx.saveGState()
            ctx.translateBy(x: c.minX, y: c.minY + c.height * 0.3)
            ctx.scaleBy(x: c.width / ancho, y: c.height / 50)
            ctx.textPosition = .zero
            CTLineDraw(l, ctx)
            ctx.restoreGState()
        }
    }

    // MARK: Firma digital

    private static func firmaDigital(_ doc: DocPDF, _ pagina: Int, _ zona: CGRect, _ rubrica: Rubrica, _ cert: Certificado) throws -> Data {
        let p = doc.paginas()[pagina], giro = doc.caja(p).giro
        // La apariencia se dibuja derecha y se gira con la página.
        let t = giro % 180 == 0 ? zona.size : CGSize(width: zona.height, height: zona.width)
        let hoja = NSMutableData()
        var caja = CGRect(origin: .zero, size: t)
        let ctx = CGContext(consumer: CGDataConsumer(data: hoja)!, mediaBox: &caja, nil)!
        ctx.beginPage(mediaBox: &caja)
        let conTexto = t.height > 30
        try dibujar(rubrica, en: CGRect(x: 0, y: conTexto ? 12 : 0, width: t.width, height: t.height - (conTexto ? 12 : 0)), ctx)
        let ahora = Date()
        if conTexto {
            let fecha = ahora.formatted(.dateTime.day().month(.twoDigits).year().hour().minute().locale(Locale(identifier: Idioma.deLaApp == .es ? "es_CO" : "en_US")))
            var tam = 6.5
            func hacer() -> CTLine { Marcas.linea(tr("Firmado por \(cert.titular), \(fecha)"), CTFontCreateWithName("Helvetica" as CFString, tam, nil), CGColor(gray: 0.25, alpha: 1)) }
            while tam > 3, CTLineGetTypographicBounds(hacer(), nil, nil, nil) > t.width { tam -= 0.5 }
            ctx.textPosition = CGPoint(x: 0, y: 3)
            CTLineDraw(hacer(), ctx)
        }
        ctx.endPage()
        ctx.closePDF()
        let capa = try DocPDF(hoja as Data), dibujo = capa.paginas()[0]
        var mapa: [Int: Int] = [:]
        let apariencia = doc.agregar(DocPDF.flujoComprimido([
            "Type": .nombre("XObject"), "Subtype": .nombre("Form"), "BBox": .rect(caja),
            "Matrix": .matriz(CGAffineTransform(rotationAngle: Double(giro) * .pi / 180)),
            "Resources": doc.importar(capa.obtener(dibujo).diccionario?["Resources"] ?? .dic([:]), de: capa, mapa: &mapa),
        ], capa.contenido(dibujo)))

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "'D:'yyyyMMddHHmmss'Z'"
        let espacio = 16384, hueco = 9_999_999_999
        let firma = doc.agregar(.dic([
            "Type": .nombre("Sig"), "Filter": .nombre("Adobe.PPKLite"), "SubFilter": .nombre("adbe.pkcs7.detached"),
            "ByteRange": .arreglo([.entero(0), .entero(hueco), .entero(hueco), .entero(hueco)]),
            "Contents": .cadena(Data(count: espacio)), "M": .texto(f.string(from: ahora)), "Name": .texto(cert.titular),
        ]))
        let campo = doc.agregar(.dic([
            "Type": .nombre("Annot"), "Subtype": .nombre("Widget"), "FT": .nombre("Sig"), "T": .texto("Firma \(firma)"), "V": .ref(firma),
            "Rect": .rect(zona), "F": .entero(132), "P": .ref(p), "AP": .dic(["N": .ref(apariencia)]),
        ]))
        let notas = doc.resolver(doc.obtener(p).diccionario?["Annots"]).lista ?? []
        doc.editarDic(p) { $0["Annots"] = .arreglo(notas + [.ref(campo)]) }
        let form = doc.obtener(doc.raiz).diccionario?["AcroForm"]
        var acro = doc.resolver(form).diccionario ?? [:]
        acro["Fields"] = .arreglo((doc.resolver(acro["Fields"]).lista ?? []) + [.ref(campo)])
        acro["SigFlags"] = .entero(3)
        if let n = form?.referencia { doc.cambiar(n, .dic(acro)) } else { doc.editarDic(doc.raiz) { $0["AcroForm"] = .dic(acro) } }

        var datos = doc.escribirIncremental()
        // La firma cubre todo el archivo menos el espacio donde va ella misma.
        guard let marca = datos.range(of: Data("<\(String(repeating: "0", count: espacio * 2))>".utf8), options: .backwards),
              let rango = datos.range(of: Data("[0 \(hueco) \(hueco) \(hueco)]".utf8), options: .backwards) else { throw ErrorPDF("No se pudo preparar la firma.") }
        var numeros = "[0 \(marca.lowerBound) \(marca.upperBound) \(datos.count - marca.upperBound)]"
        numeros += String(repeating: " ", count: rango.count - numeros.utf8.count)
        datos.replaceSubrange(rango, with: Data(numeros.utf8))
        let cms = try sellar(datos[..<marca.lowerBound] + datos[marca.upperBound...], cert)
        guard cms.count <= espacio else { throw ErrorPDF("El certificado es demasiado grande para este PDF.") }
        let hex = cms.map { String(format: "%02X", $0) }.joined()
        datos.replaceSubrange(marca.lowerBound + 1..<marca.lowerBound + 1 + hex.utf8.count, with: Data(hex.utf8))
        return datos
    }

    private static func sellar(_ datos: Data, _ cert: Certificado) throws -> Data {
        var e: CMSEncoder?, salida: CFData?
        func revisar(_ r: OSStatus) throws {
            guard r == errSecSuccess else {
                throw ErrorPDF("No se pudo firmar con el certificado: \(SecCopyErrorMessageString(r, nil) as String? ?? String(r)).")
            }
        }
        try revisar(CMSEncoderCreate(&e))
        guard let e else { throw ErrorPDF("No se pudo firmar.") }
        try revisar(CMSEncoderSetSignerAlgorithm(e, kCMSEncoderDigestAlgorithmSHA256))
        try revisar(CMSEncoderAddSigners(e, cert.identidad))
        try revisar(CMSEncoderSetHasDetachedContent(e, true))
        try revisar(CMSEncoderSetCertificateChainMode(e, .signerOnly))
        if cert.cadena.count > 1 { try revisar(CMSEncoderAddSupportingCerts(e, Array(cert.cadena.dropFirst()) as CFArray)) }
        try datos.withUnsafeBytes { try revisar(CMSEncoderUpdateContent(e, $0.baseAddress!, $0.count)) }
        try revisar(CMSEncoderCopyEncodedContent(e, &salida))
        guard let salida else { throw ErrorPDF("No se pudo firmar.") }
        return salida as Data
    }
}
