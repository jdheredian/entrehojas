import CommonCrypto
import CryptoKit
import Foundation

/// Con qué se protege un PDF al guardarlo.
struct Proteccion {
    var clave: String
    /// La que se salta los límites.
    var claveDueno: String
    var permitirImprimir = true
    var permitirCopiar = true
}

/// El cifrado de un PDF con contraseña, como lo define la norma ISO 32000.
///
/// Abre todos los que usan contraseña, desde RC4 de 40 bits hasta AES de 256, y cifra con AES de 128, que es el que usa macOS.
/// PDFKit también lo hace, pero arma el archivo de nuevo y pierde los adjuntos y las etiquetas de accesibilidad.
struct Cifrado {
    private enum Metodo { case ninguno, rc4, aes128, aes256 }

    /// El diccionario Encrypt, que va en el archivo sin cifrar.
    let dic: [String: Obj]
    private let llave: Data
    private let enTextos: Metodo
    private let enFlujos: Metodo
    private let enMetadatos: Bool

    // MARK: Abrir

    /// Es nulo si la contraseña no abre el archivo o si el cifrado no usa contraseña.
    init?(_ dic: [String: Obj], id: Data, clave: String) {
        guard dic["Filter"]?.comoNombre == "Standard", let v = dic["V"]?.comoEntero, let r = dic["R"]?.comoEntero, let p = dic["P"]?.comoEntero,
              case .cadena(let o) = dic["O"], case .cadena(let u) = dic["U"], o.count >= 32, u.count >= 32 else { return nil }
        self.dic = dic
        enMetadatos = dic["EncryptMetadata"] != .booleano(false)
        func metodo(_ k: String) -> Metodo? {
            guard let filtro = dic[k]?.comoNombre, filtro != "Identity" else { return .ninguno }
            return switch dic["CF"]?.diccionario?[filtro]?.diccionario?["CFM"]?.comoNombre {
            case "V2": .rc4
            case "AESV2": .aes128
            case "AESV3": .aes256
            case "None", nil: .ninguno
            default: nil
            }
        }
        guard let textos = v < 4 ? .rc4 : metodo("StrF"), let flujos = v < 4 ? .rc4 : metodo("StmF") else { return nil }
        (enTextos, enFlujos) = (textos, flujos)

        if v >= 5 {
            // AES de 256: la contraseña abre una caja donde está la llave del documento.
            guard o.count >= 48, u.count >= 48, case .cadena(let oe) = dic["OE"], case .cadena(let ue) = dic["UE"] else { return nil }
            let (o, u) = (Data(o.prefix(48)), Data(u.prefix(48)))
            for s in [clave, ""] {
                let c = Data(s.precomposedStringWithCompatibilityMapping.utf8.prefix(127))
                for (x, caja, extra) in [(u, ue, Data()), (o, oe, u)] where Self.resumen(c, x[32..<40], extra, r) == x[0..<32] {
                    llave = Self.aes(kCCDecrypt, caja, Self.resumen(c, x[40..<48], extra, r), Data(count: 16), relleno: false)
                    return
                }
            }
            return nil
        }
        let largo = v == 1 ? 5 : v == 4 ? 16 : min(16, max(5, (dic["Length"]?.comoEntero ?? 40) / 8))
        let suya = Self.rellenar(clave)
        // La contraseña escrita puede ser la de abrir o la de propietario. Un PDF que solo tiene límites abre con la vacía.
        for c in [suya, Self.claveDeAbrir(dueno: suya, Data(o.prefix(32)), r, largo), Self.rellenar("")] {
            let k = Self.llave(c, Data(o.prefix(32)), p, id, r, largo, enMetadatos)
            if Self.marca(k, id, r).prefix(16) == u.prefix(16) {
                llave = k
                return
            }
        }
        return nil
    }

    // MARK: Crear

    init(_ x: Proteccion, id: Data) {
        let (suya, r) = (Self.rellenar(x.clave), 4)
        let o = Self.veinteVueltas(Self.resumenDueno(Self.rellenar(x.claveDueno), r, 16), suya, Array(0...19))
        // Cada permiso es un bit. Leer con un programa de accesibilidad siempre se permite.
        var p: UInt32 = 0xFFFF_F0C0 | 512
        if x.permitirImprimir { p |= 4 | 2048 }
        if x.permitirCopiar { p |= 16 }
        if x.permitirImprimir && x.permitirCopiar { p = 0xFFFF_FFFC }
        let permisos = Int(Int32(bitPattern: p))
        llave = Self.llave(suya, o, permisos, id, r, 16, true)
        (enTextos, enFlujos, enMetadatos) = (.aes128, .aes128, true)
        dic = [
            "Filter": .nombre("Standard"), "V": .entero(4), "R": .entero(4), "Length": .entero(128), "P": .entero(permisos),
            "O": .cadena(o), "U": .cadena(Self.marca(llave, id, r)), "StmF": .nombre("StdCF"), "StrF": .nombre("StdCF"),
            "CF": .dic(["StdCF": .dic(["CFM": .nombre("AESV2"), "AuthEvent": .nombre("DocOpen"), "Length": .entero(16)])]),
        ]
    }

    // MARK: Pasar los objetos

    /// El objeto sin cifrar.
    func quitar(_ o: Obj, _ numero: Int, _ generacion: Int) -> Obj {
        pasar(o, numero, generacion) { d, m, k in
            switch m {
            case .ninguno: d
            case .rc4: Self.rc4(d, k)
            // Los primeros 16 bytes son el punto de partida y lo demás es el contenido.
            case .aes128, .aes256: d.count < 32 ? Data() : Self.aes(kCCDecrypt, Data(d.dropFirst(16)), k, Data(d.prefix(16)))
            }
        }
    }

    /// El objeto cifrado.
    func poner(_ o: Obj, _ numero: Int) -> Obj {
        pasar(o, numero, 0) { d, _, k in
            let inicio = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
            return inicio + Self.aes(kCCEncrypt, d, k, inicio)
        }
    }

    private func pasar(_ o: Obj, _ numero: Int, _ generacion: Int, _ cambio: (Data, Metodo, Data) -> Data) -> Obj {
        // Cada objeto tiene su propia llave, que sale de su número. Con AES de 256 es la misma para todos.
        func propia(_ m: Metodo) -> Data {
            guard m == .rc4 || m == .aes128 else { return llave }
            let sitio = Data([numero, numero >> 8, numero >> 16, generacion, generacion >> 8].map { UInt8($0 & 255) })
            return Data(Insecure.MD5.hash(data: llave + sitio + (m == .aes128 ? Data("sAlT".utf8) : Data()))).prefix(min(16, llave.count + 5))
        }
        let (t, f) = (propia(enTextos), propia(enFlujos))
        func bajar(_ o: Obj) -> Obj {
            switch o {
            case .cadena(let d): .cadena(cambio(d, enTextos, t))
            case .arreglo(let a): .arreglo(a.map(bajar))
            case .dic(let d): .dic(d.mapValues(bajar))
            case .flujo(let x): .flujo(Flujo(dic: x.dic.mapValues(bajar), datos: sinCifrar(x) ? x.datos : cambio(x.datos, enFlujos, f)))
            default: o
            }
        }
        // La tabla de objetos nunca va cifrada.
        return o.comoFlujo?.dic["Type"]?.comoNombre == "XRef" ? o : bajar(o)
    }

    private func sinCifrar(_ x: Flujo) -> Bool {
        let filtros = x.dic["Filter"]?.lista ?? x.dic["Filter"].map { [$0] } ?? []
        return filtros.first == .nombre("Crypt") || (!enMetadatos && x.dic["Type"]?.comoNombre == "Metadata")
    }

    // MARK: Cuentas de la norma

    /// Lo que se agrega a una contraseña para que mida 32 bytes.
    private static let relleno: [UInt8] = [
        0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41, 0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08,
        0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80, 0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A,
    ]

    private static func rellenar(_ s: String) -> Data {
        Data(((s.data(using: .windowsCP1252) ?? Data(s.utf8)) + relleno).prefix(32))
    }

    private static func llave(_ clave: Data, _ o: Data, _ p: Int, _ id: Data, _ r: Int, _ largo: Int, _ metadatos: Bool) -> Data {
        let bits = UInt32(truncatingIfNeeded: p)
        var x = clave + o + Data([bits, bits >> 8, bits >> 16, bits >> 24].map { UInt8($0 & 255) }) + id
        if r >= 4, !metadatos { x += [255, 255, 255, 255] }
        var h = Data(Insecure.MD5.hash(data: x)).prefix(largo)
        if r >= 3 { for _ in 0..<50 { h = Data(Insecure.MD5.hash(data: h)).prefix(largo) } }
        return Data(h)
    }

    /// El valor U, con el que se comprueba que una llave es la del documento.
    private static func marca(_ llave: Data, _ id: Data, _ r: Int) -> Data {
        if r < 3 { return rc4(Data(relleno), llave) }
        return veinteVueltas(llave, Data(Insecure.MD5.hash(data: Data(relleno) + id)), Array(0...19)) + Data(count: 16)
    }

    private static func resumenDueno(_ dueno: Data, _ r: Int, _ largo: Int) -> Data {
        var h = Data(Insecure.MD5.hash(data: dueno))
        if r >= 3 { for _ in 0..<50 { h = Data(Insecure.MD5.hash(data: h.prefix(largo))) } }
        return Data(h.prefix(largo))
    }

    private static func claveDeAbrir(dueno: Data, _ o: Data, _ r: Int, _ largo: Int) -> Data {
        veinteVueltas(resumenDueno(dueno, r, largo), o, r < 3 ? [0] : Array((0...19).reversed()))
    }

    private static func veinteVueltas(_ llave: Data, _ d: Data, _ vueltas: [UInt8]) -> Data {
        vueltas.reduce(d) { x, i in rc4(x, Data(llave.map { $0 ^ i })) }
    }

    /// El resumen de una contraseña en los cifrados de 256 bits. La revisión 5 usa uno sencillo y la 6 repite el cálculo para que sea lento de adivinar.
    private static func resumen(_ clave: Data, _ sal: Data, _ extra: Data, _ r: Int) -> Data {
        var k = Data(SHA256.hash(data: clave + sal + extra)), vuelta = 0
        guard r >= 6 else { return k }
        while true {
            var x = Data()
            for _ in 0..<64 { x += clave + k + extra }
            let e = aes(kCCEncrypt, x, Data(k.prefix(16)), Data(k[16..<32]), relleno: false)
            switch e.prefix(16).reduce(0, { $0 + Int($1) }) % 3 {
            case 0: k = Data(SHA256.hash(data: e))
            case 1: k = Data(SHA384.hash(data: e))
            default: k = Data(SHA512.hash(data: e))
            }
            vuelta += 1
            if vuelta >= 64, Int(e.last!) <= vuelta - 32 { return Data(k.prefix(32)) }
        }
    }

    private static func rc4(_ d: Data, _ k: Data) -> Data { cifrar(kCCEncrypt, kCCAlgorithmRC4, 0, d, k, Data()) }

    private static func aes(_ que: Int, _ d: Data, _ k: Data, _ inicio: Data, relleno: Bool = true) -> Data {
        cifrar(que, kCCAlgorithmAES, relleno ? kCCOptionPKCS7Padding : 0, d, k, inicio)
    }

    private static func cifrar(_ que: Int, _ con: Int, _ opciones: Int, _ d: Data, _ k: Data, _ inicio: Data) -> Data {
        var s = [UInt8](repeating: 0, count: d.count + 16), n = 0
        let r = CCCrypt(CCOperation(que), CCAlgorithm(con), CCOptions(opciones), [UInt8](k), k.count, [UInt8](inicio), [UInt8](d), d.count, &s, s.count, &n)
        return r == kCCSuccess ? Data(s.prefix(n)) : Data()
    }
}
