import Foundation

/// Lee los objetos de un PDF byte por byte. Sirve para el archivo y para el contenido de una página.
struct Lexico {
    enum Pieza {
        case objeto(Obj)
        case palabra(String)
        case cierreArreglo
        case cierreDic
        case fin
    }

    let b: [UInt8]
    var p: Int
    /// En el contenido de una página no hay referencias, así que "1 0 R" no se junta.
    var conReferencias = true

    init(_ b: [UInt8], en p: Int = 0, conReferencias: Bool = true) {
        self.b = b
        self.p = p
        self.conReferencias = conReferencias
    }

    static func esBlanco(_ c: UInt8) -> Bool { c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0 }
    static func esDelimitador(_ c: UInt8) -> Bool {
        switch c {
        case 40, 41, 60, 62, 91, 93, 123, 125, 47, 37: return true
        default: return false
        }
    }
    static func esDigito(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }

    mutating func saltarBlancos() {
        while p < b.count {
            if Lexico.esBlanco(b[p]) {
                p += 1
            } else if b[p] == 37 {
                while p < b.count, b[p] != 10, b[p] != 13 { p += 1 }
            } else {
                return
            }
        }
    }

    func empieza(con s: StaticString, en q: Int? = nil) -> Bool {
        let q = q ?? p
        let n = s.utf8CodeUnitCount
        guard q >= 0, q + n <= b.count else { return false }
        for i in 0..<n where b[q + i] != s.utf8Start[i] { return false }
        return true
    }

    mutating func leerEntero() -> Int? {
        saltarBlancos()
        var n = 0, q = p, cifras = 0
        while q < b.count, Lexico.esDigito(b[q]), cifras < 18 {
            n = n * 10 + Int(b[q] - 48)
            q += 1
            cifras += 1
        }
        guard cifras > 0 else { return nil }
        p = q
        return n
    }

    mutating func objeto(_ nivel: Int = 0) -> Obj {
        if case .objeto(let o) = siguiente(nivel) { return o }
        return .nulo
    }

    mutating func siguiente(_ nivel: Int = 0) -> Pieza {
        saltarBlancos()
        guard p < b.count else { return .fin }
        let c = b[p]
        switch c {
        case 47:
            return .objeto(.nombre(leerNombre()))
        case 40:
            return .objeto(.cadena(leerCadena()))
        case 60:
            if p + 1 < b.count, b[p + 1] == 60 {
                p += 2
                return .objeto(.dic(leerDic(nivel)))
            }
            return .objeto(.cadena(leerHex()))
        case 62:
            if p + 1 < b.count, b[p + 1] == 62 {
                p += 2
                return .cierreDic
            }
            p += 1
            return siguiente(nivel)
        case 91:
            p += 1
            var a: [Obj] = []
            guard nivel < 200 else { return .fin }
            while true {
                switch siguiente(nivel + 1) {
                case .objeto(let o): a.append(o)
                case .cierreArreglo, .fin: return .objeto(.arreglo(a))
                case .palabra(let s):
                    // Un arreglo sin cerrar no se puede tragar el resto del archivo.
                    if s == "endobj" || s == "endstream" { return .objeto(.arreglo(a)) }
                case .cierreDic: return .objeto(.arreglo(a))
                }
            }
        case 93:
            p += 1
            return .cierreArreglo
        case 41, 123, 125:
            p += 1
            return .palabra(String(UnicodeScalar(c)))
        case 43, 45, 46, 48...57:
            return leerNumero()
        default:
            let ini = p
            while p < b.count, !Lexico.esBlanco(b[p]), !Lexico.esDelimitador(b[p]) { p += 1 }
            let s = String(decoding: b[ini..<p], as: UTF8.self)
            switch s {
            case "true": return .objeto(.booleano(true))
            case "false": return .objeto(.booleano(false))
            case "null": return .objeto(.nulo)
            default: return .palabra(s)
            }
        }
    }

    private mutating func leerNumero() -> Pieza {
        let ini = p
        var signo = 1.0, entera = 0.0, decimal = 0.0, escala = 1.0
        var real = false, cifras = 0
        while p < b.count, b[p] == 43 || b[p] == 45 {
            if b[p] == 45 { signo = -1 }
            p += 1
        }
        while p < b.count {
            let c = b[p]
            if Lexico.esDigito(c) {
                cifras += 1
                if real {
                    escala /= 10
                    decimal += Double(c - 48) * escala
                } else {
                    entera = entera * 10 + Double(c - 48)
                }
            } else if c == 46, !real {
                real = true
            } else if c == 45, cifras > 0 {
                // "12-34" aparece en archivos mal escritos; lo que sigue al guion se ignora.
                while p < b.count, !Lexico.esBlanco(b[p]), !Lexico.esDelimitador(b[p]) { p += 1 }
                break
            } else {
                break
            }
            p += 1
        }
        if cifras == 0, !real {
            if p == ini { p += 1 }
            return .objeto(.entero(0))
        }
        if real { return .objeto(.real(signo * (entera + decimal))) }
        guard entera < 9e17 else { return .objeto(.real(signo * entera)) }
        let n = Int(signo * entera)
        if conReferencias, signo > 0 {
            let guardado = p
            if p < b.count, Lexico.esBlanco(b[p]), leerEntero() != nil {
                saltarBlancos()
                if p < b.count, b[p] == 82,
                   p + 1 >= b.count || Lexico.esBlanco(b[p + 1]) || Lexico.esDelimitador(b[p + 1]) {
                    p += 1
                    return .objeto(.ref(n))
                }
            }
            p = guardado
        }
        return .objeto(.entero(n))
    }

    private mutating func leerNombre() -> String {
        p += 1
        var s = String.UnicodeScalarView()
        while p < b.count, !Lexico.esBlanco(b[p]), !Lexico.esDelimitador(b[p]) {
            if b[p] == 35, p + 2 < b.count, let a = Lexico.hex(b[p + 1]), let c = Lexico.hex(b[p + 2]) {
                s.append(UnicodeScalar(a << 4 | c))
                p += 3
            } else {
                s.append(UnicodeScalar(b[p]))
                p += 1
            }
        }
        return String(s)
    }

    static func hex(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 65...70: return c - 55
        case 97...102: return c - 87
        default: return nil
        }
    }

    private mutating func leerHex() -> Data {
        p += 1
        var d = Data(), alto: UInt8?
        while p < b.count, b[p] != 62 {
            if let h = Lexico.hex(b[p]) {
                if let a = alto {
                    d.append(a << 4 | h)
                    alto = nil
                } else {
                    alto = h
                }
            }
            p += 1
        }
        if let a = alto { d.append(a << 4) }
        p += 1
        return d
    }

    private mutating func leerCadena() -> Data {
        p += 1
        var d = Data(), nivel = 1
        while p < b.count {
            let c = b[p]
            p += 1
            switch c {
            case 40:
                nivel += 1
                d.append(c)
            case 41:
                nivel -= 1
                if nivel == 0 { return d }
                d.append(c)
            case 92:
                guard p < b.count else { return d }
                let e = b[p]
                p += 1
                switch e {
                case UInt8(ascii: "n"): d.append(10)
                case UInt8(ascii: "r"): d.append(13)
                case UInt8(ascii: "t"): d.append(9)
                case UInt8(ascii: "b"): d.append(8)
                case UInt8(ascii: "f"): d.append(12)
                case 13: if p < b.count, b[p] == 10 { p += 1 }
                case 10: break
                case 48...55:
                    var v = Int(e - 48), k = 0
                    while k < 2, p < b.count, b[p] >= 48, b[p] <= 55 {
                        v = v * 8 + Int(b[p] - 48)
                        p += 1
                        k += 1
                    }
                    d.append(UInt8(v & 0xFF))
                default: d.append(e)
                }
            case 13:
                d.append(10)
                if p < b.count, b[p] == 10 { p += 1 }
            default: d.append(c)
            }
        }
        return d
    }

    private mutating func leerDic(_ nivel: Int) -> [String: Obj] {
        var d: [String: Obj] = [:]
        guard nivel < 200 else { return d }
        while true {
            switch siguiente(nivel + 1) {
            case .objeto(.nombre(let k)):
                let antes = p
                switch siguiente(nivel + 1) {
                case .objeto(let v): d[k] = v
                case .cierreDic, .fin: return d
                case .palabra(let s):
                    if s == "endobj" || s == "stream" {
                        p = antes
                        return d
                    }
                case .cierreArreglo: break
                }
            case .objeto, .cierreArreglo: continue
            case .palabra(let s):
                if s == "endobj" || s == "stream" {
                    p -= s.utf8.count
                    return d
                }
            case .cierreDic, .fin: return d
            }
        }
    }
}
