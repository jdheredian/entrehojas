import Foundation
import zlib

/// Compresión y descompresión de los flujos de un PDF.
enum Filtros {
    /// Descomprime datos zlib. Si están cortados o dañados, devuelve lo que alcanzó a leer.
    static func inflar(_ d: Data) -> Data? {
        guard !d.isEmpty else { return Data() }
        if let r = inflar(d, ventana: 15), !r.isEmpty { return r }
        // Algunos archivos traen el encabezado zlib dañado: se intenta sin él.
        return inflar(d.dropFirst(2), ventana: -15) ?? Data()
    }

    /// Sin el encabezado zlib, como van los datos dentro de un ZIP.
    static func inflarCrudo(_ d: Data) -> Data? { inflar(d, ventana: -15) }

    static func inflarGzip(_ d: Data) -> Data? { inflar(d, ventana: 31) }

    private static func inflar(_ d: Data, ventana: Int32) -> Data? {
        var z = z_stream()
        guard inflateInit2_(&z, ventana, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&z) }
        var salida = Data(), entrada = [UInt8](d)
        var trozo = [UInt8](repeating: 0, count: max(65536, min(d.count * 4, 4 << 20)))
        let cabe = trozo.count
        entrada.withUnsafeMutableBufferPointer { e in
            z.next_in = e.baseAddress
            z.avail_in = uInt(e.count)
            var estado = Z_OK
            while estado == Z_OK {
                trozo.withUnsafeMutableBufferPointer { t in
                    z.next_out = t.baseAddress
                    z.avail_out = uInt(cabe)
                    estado = inflate(&z, Z_NO_FLUSH)
                    salida.append(t.baseAddress!, count: cabe - Int(z.avail_out))
                }
                if z.avail_in == 0, z.avail_out > 0 { break }
            }
        }
        return salida
    }

    static func desinflar(_ d: Data, nivel: Int32 = 9) -> Data {
        var n = compressBound(uLong(d.count))
        var salida = Data(count: Int(n))
        let r = salida.withUnsafeMutableBytes { s in
            d.withUnsafeBytes { e in
                compress2(s.bindMemory(to: Bytef.self).baseAddress!, &n,
                          e.bindMemory(to: Bytef.self).baseAddress ?? UnsafePointer(bitPattern: 1)!, uLong(d.count), nivel)
            }
        }
        precondition(r == Z_OK, "zlib no pudo comprimir")
        return salida.prefix(Int(n))
    }

    static func ascii85(_ d: Data) -> Data {
        var r = Data(), grupo: [UInt32] = []
        for c in d {
            if c == 126 { break }
            if c == 122, grupo.isEmpty {
                r.append(contentsOf: [0, 0, 0, 0])
                continue
            }
            guard c >= 33, c <= 117 else { continue }
            grupo.append(UInt32(c - 33))
            if grupo.count == 5 {
                let v = grupo.reduce(UInt32(0)) { $0 &* 85 &+ $1 }
                r.append(contentsOf: [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)])
                grupo = []
            }
        }
        if grupo.count > 1 {
            let n = grupo.count
            while grupo.count < 5 { grupo.append(84) }
            let v = grupo.reduce(UInt32(0)) { $0 &* 85 &+ $1 }
            r.append(contentsOf: [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)].prefix(n - 1))
        }
        return r
    }

    static func asciiHex(_ d: Data) -> Data {
        var r = Data(), alto: UInt8?
        for c in d {
            if c == 62 { break }
            guard let h = Lexico.hex(c) else { continue }
            if let a = alto {
                r.append(a << 4 | h)
                alto = nil
            } else {
                alto = h
            }
        }
        if let a = alto { r.append(a << 4) }
        return r
    }

    static func runLength(_ d: Data) -> Data {
        let b = [UInt8](d)
        var r = Data(), i = 0
        while i < b.count, b[i] != 128 {
            let n = Int(b[i])
            if n < 128 {
                r.append(contentsOf: b[min(i + 1, b.count)..<min(i + 2 + n, b.count)])
                i += n + 2
            } else {
                if i + 1 < b.count { r.append(contentsOf: repeatElement(b[i + 1], count: 257 - n)) }
                i += 2
            }
        }
        return r
    }

    static func lzw(_ d: Data, anticipo: Int) -> Data {
        var r = Data(), tabla: [[UInt8]] = [], ancho = 9, acumulado = 0, bits = 0, previo: [UInt8]?
        func reiniciar() {
            tabla = (0..<256).map { [UInt8($0)] } + [[], []]
            ancho = 9
            previo = nil
        }
        reiniciar()
        for byte in d {
            acumulado = (acumulado << 8 | Int(byte)) & 0xFFFFFF
            bits += 8
            guard bits >= ancho else { continue }
            bits -= ancho
            let codigo = acumulado >> bits & (1 << ancho - 1)
            if codigo == 257 { break }
            if codigo == 256 {
                reiniciar()
                continue
            }
            var entrada: [UInt8]
            if codigo < tabla.count {
                entrada = tabla[codigo]
            } else if let q = previo {
                entrada = q + [q[0]]
            } else {
                break
            }
            r.append(contentsOf: entrada)
            if let q = previo, let primero = entrada.first { tabla.append(q + [primero]) }
            previo = entrada
            entrada = []
            if tabla.count + anticipo >= 1 << ancho, ancho < 12 { ancho += 1 }
        }
        return r
    }

    /// Deshace el predictor de PNG o de TIFF, que se aplica antes de comprimir.
    static func quitarPredictor(_ d: Data, _ parametros: [String: Obj]) -> Data {
        let predictor = parametros["Predictor"]?.comoEntero ?? 1
        guard predictor > 1 else { return d }
        let colores = max(1, parametros["Colors"]?.comoEntero ?? 1)
        let bits = max(1, parametros["BitsPerComponent"]?.comoEntero ?? 8)
        let columnas = max(1, parametros["Columns"]?.comoEntero ?? 1)
        let paso = max(1, colores * bits / 8), fila = (colores * bits * columnas + 7) / 8
        var b = [UInt8](d)
        if predictor == 2 {
            guard bits == 8 else { return d }
            var i = 0
            while i < b.count {
                for j in stride(from: paso, to: fila, by: 1) where i + j < b.count { b[i + j] = b[i + j] &+ b[i + j - paso] }
                i += fila
            }
            return Data(b)
        }
        var r = [UInt8](), previa = [UInt8](repeating: 0, count: fila), i = 0
        r.reserveCapacity(b.count)
        while i < b.count {
            let tipo = b[i]
            var actual = [UInt8](repeating: 0, count: fila)
            let n = min(fila, b.count - i - 1)
            guard n > 0 else { break }
            for j in 0..<n {
                let x = b[i + 1 + j]
                let izq = j >= paso ? actual[j - paso] : 0, arr = previa[j], diag = j >= paso ? previa[j - paso] : 0
                switch tipo {
                case 1: actual[j] = x &+ izq
                case 2: actual[j] = x &+ arr
                case 3: actual[j] = x &+ UInt8((Int(izq) + Int(arr)) / 2)
                case 4:
                    let p = Int(izq) + Int(arr) - Int(diag)
                    let pa = abs(p - Int(izq)), pb = abs(p - Int(arr)), pc = abs(p - Int(diag))
                    actual[j] = x &+ (pa <= pb && pa <= pc ? izq : pb <= pc ? arr : diag)
                default: actual[j] = x
                }
            }
            r.append(contentsOf: actual[0..<n])
            previa = actual
            i += fila + 1
        }
        return Data(r)
    }
}
