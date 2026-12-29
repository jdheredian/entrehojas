import CoreGraphics
import Foundation

/// Un flujo de un PDF: su diccionario y sus bytes, tal como están guardados.
public struct Flujo: Equatable {
    public var dic: [String: Obj]
    public var datos: Data

    public init(dic: [String: Obj], datos: Data) {
        self.dic = dic
        self.datos = datos
    }
}

/// Los tipos de objeto que define el formato PDF.
public indirect enum Obj: Equatable {
    case nulo
    case booleano(Bool)
    case entero(Int)
    case real(Double)
    case cadena(Data)
    case nombre(String)
    case arreglo([Obj])
    case dic([String: Obj])
    case flujo(Flujo)
    case ref(Int)

    public var numero: Double? {
        switch self {
        case .entero(let n): return Double(n)
        case .real(let x): return x
        default: return nil
        }
    }

    public var comoEntero: Int? {
        switch self {
        case .entero(let n): return n
        case .real(let x) where x.isFinite && abs(x) < 1e15: return Int(x)
        default: return nil
        }
    }

    public var comoNombre: String? {
        if case .nombre(let n) = self { return n }
        return nil
    }

    public var lista: [Obj]? {
        if case .arreglo(let a) = self { return a }
        return nil
    }

    /// El diccionario, también cuando el objeto es un flujo.
    public var diccionario: [String: Obj]? {
        switch self {
        case .dic(let d): return d
        case .flujo(let f): return f.dic
        default: return nil
        }
    }

    public var comoFlujo: Flujo? {
        if case .flujo(let f) = self { return f }
        return nil
    }

    public var referencia: Int? {
        if case .ref(let n) = self { return n }
        return nil
    }

    /// Texto de una cadena PDF, que viene en UTF-16 o en un byte por letra.
    public var texto: String? {
        guard case .cadena(let d) = self else { return nil }
        if d.starts(with: [0xFE, 0xFF]) { return String(data: d.dropFirst(2), encoding: .utf16BigEndian) }
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: d.dropFirst(3), encoding: .utf8) }
        return String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .isoLatin1)
    }

    public static func texto(_ s: String) -> Obj {
        if s.allSatisfy(\.isASCII) { return .cadena(Data(s.utf8)) }
        return .cadena(Data([0xFE, 0xFF]) + s.data(using: .utf16BigEndian)!)
    }

    public static func rect(_ r: CGRect) -> Obj {
        .arreglo([.real(r.minX), .real(r.minY), .real(r.maxX), .real(r.maxY)])
    }

    public static func matriz(_ m: CGAffineTransform) -> Obj {
        .arreglo([m.a, m.b, m.c, m.d, m.tx, m.ty].map { .real($0) })
    }
}

// MARK: - Escritura de un objeto

extension Obj {
    static func escribirNumero(_ x: Double) -> String {
        guard x.isFinite else { return "0" }
        if x == x.rounded(), abs(x) < 1e15 { return String(Int(x)) }
        var s = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), x)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    static func escribirNombre(_ n: String) -> String {
        var s = "/"
        for u in n.unicodeScalars {
            let v = u.value
            if v > 32, v < 127, !"()<>[]{}/%#".unicodeScalars.contains(u) {
                s.unicodeScalars.append(u)
            } else {
                s += String(format: "#%02X", v & 0xFF)
            }
        }
        return s
    }

    /// Agrega el objeto a `salida`. `numerar` traduce cada referencia a su número y generación.
    func escribir(en salida: inout Data, numerar: (Int) -> (Int, Int)) {
        switch self {
        case .nulo: salida.append(contentsOf: "null".utf8)
        case .booleano(let b): salida.append(contentsOf: (b ? "true" : "false").utf8)
        case .entero(let n): salida.append(contentsOf: String(n).utf8)
        case .real(let x): salida.append(contentsOf: Obj.escribirNumero(x).utf8)
        case .nombre(let n): salida.append(contentsOf: Obj.escribirNombre(n).utf8)
        case .cadena(let d):
            salida.append(UInt8(ascii: "<"))
            let hex = Array("0123456789ABCDEF".utf8)
            for byte in d {
                salida.append(hex[Int(byte >> 4)])
                salida.append(hex[Int(byte & 15)])
            }
            salida.append(UInt8(ascii: ">"))
        case .arreglo(let a):
            salida.append(UInt8(ascii: "["))
            for (i, o) in a.enumerated() {
                if i > 0 { salida.append(32) }
                o.escribir(en: &salida, numerar: numerar)
            }
            salida.append(UInt8(ascii: "]"))
        case .dic(let d):
            Obj.escribirDic(d, en: &salida, numerar: numerar)
        case .flujo(let f):
            var d = f.dic
            d["Length"] = .entero(f.datos.count)
            Obj.escribirDic(d, en: &salida, numerar: numerar)
            salida.append(contentsOf: "\nstream\n".utf8)
            salida.append(f.datos)
            salida.append(contentsOf: "\nendstream".utf8)
        case .ref(let n):
            let (num, gen) = numerar(n)
            salida.append(contentsOf: (num == 0 ? "null" : "\(num) \(gen) R").utf8)
        }
    }

    private static func escribirDic(_ d: [String: Obj], en salida: inout Data, numerar: (Int) -> (Int, Int)) {
        salida.append(contentsOf: "<<".utf8)
        for k in d.keys.sorted() {
            salida.append(contentsOf: escribirNombre(k).utf8)
            salida.append(32)
            d[k]!.escribir(en: &salida, numerar: numerar)
        }
        salida.append(contentsOf: ">>".utf8)
    }
}
