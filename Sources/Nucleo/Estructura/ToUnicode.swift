import Foundation

extension DocPDF {
    /// Agrega a cada fuente simple la tabla que dice qué letra es cada código, si le falta.
    ///
    /// Los PDF que hace macOS no la traen. Sin ella, Ghostscript deja el PDF/A con tildes y eñes que no
    /// se pueden buscar ni copiar.
    func completarToUnicode() {
        for n in numeros {
            guard let d = obtener(n).diccionario, d["Type"]?.comoNombre == "Font", d["ToUnicode"] == nil, let letras = letrasPorCodificacion(d) else { continue }
            var s = "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n1 begincodespacerange\n<00> <FF>\nendcodespacerange\n"
            let pares = letras.sorted { $0.key < $1.key }.filter { !$0.value.isEmpty && $0.key < 256 }
            for i in stride(from: 0, to: pares.count, by: 100) {
                let grupo = pares[i..<min(i + 100, pares.count)]
                s += "\(grupo.count) beginbfchar\n"
                for (c, l) in grupo { s += String(format: "<%02X> <", c) + l.utf16.map { String(format: "%04X", $0) }.joined() + ">\n" }
                s += "endbfchar\n"
            }
            s += "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
            let tabla = agregar(DocPDF.flujoComprimido([:], Data(s.utf8)))
            editarDic(n) { $0["ToUnicode"] = .ref(tabla) }
        }
    }

    /// Qué letra es cada código de una fuente simple, según su codificación.
    private func letrasPorCodificacion(_ d: [String: Obj]) -> [Int: String]? {
        guard ["TrueType", "Type1", "MMType1"].contains(resolver(d["Subtype"]).comoNombre ?? "") else { return nil }
        let codificacion = resolver(d["Encoding"]), dic = codificacion.diccionario
        let base: String.Encoding
        switch codificacion.comoNombre ?? resolver(dic?["BaseEncoding"]).comoNombre {
        case "MacRomanEncoding": base = .macOSRoman
        case "WinAnsiEncoding": base = .windowsCP1252
        default: return nil
        }
        var letras: [Int: String] = [:]
        for c in 32..<256 { letras[c] = String(data: Data([UInt8(c)]), encoding: base) }
        var codigo = 0
        for o in resolver(dic?["Differences"]).lista ?? [] {
            if let k = o.comoEntero { codigo = k }
            if let nombre = o.comoNombre {
                letras[codigo] = NombresDeLetras.unicode(nombre)
                codigo += 1
            }
        }
        return letras
    }

    /// Qué letra es cada código de una fuente, si la fuente lo dice.
    func letras(de fuente: [String: Obj]) -> [Int: String] {
        guard case .flujo(let f) = resolver(fuente["ToUnicode"]) else { return letrasPorCodificacion(fuente) ?? [:] }
        var lex = Lexico([UInt8](descomprimir(f).datos), conReferencias: false), args: [Obj] = [], r: [Int: String] = [:]
        func bytes(_ o: Obj) -> [UInt8] { if case .cadena(let d) = o { [UInt8](d) } else { [] } }
        func codigo(_ o: Obj) -> Int { bytes(o).suffix(4).reduce(0) { $0 << 8 | Int($1) } }
        func texto(_ b: [UInt8], mas: Int = 0) -> String? {
            var u = stride(from: 0, to: b.count - 1, by: 2).map { UInt16(b[$0]) << 8 | UInt16(b[$0 + 1]) }
            guard let ultima = u.last else { return nil }
            u[u.count - 1] = ultima &+ UInt16(truncatingIfNeeded: mas)
            return String(decoding: u, as: UTF16.self)
        }
        while true {
            switch lex.siguiente() {
            case .fin: return r
            case .objeto(let o): args.append(o)
            case .palabra(let s):
                if s == "endbfchar" {
                    for i in stride(from: 0, to: args.count - 1, by: 2) { r[codigo(args[i])] = texto(bytes(args[i + 1])) }
                } else if s == "endbfrange" {
                    for i in stride(from: 0, to: args.count - 2, by: 3) {
                        let a = codigo(args[i]), b = codigo(args[i + 1])
                        guard b >= a, b - a < 65536 else { continue }
                        if let lista = args[i + 2].lista {
                            for (k, x) in lista.enumerated() where a + k <= b { r[a + k] = texto(bytes(x)) }
                        } else {
                            for c in a...b { r[c] = texto(bytes(args[i + 2]), mas: c - a) }
                        }
                    }
                }
                args = []
            default: break
            }
        }
    }
}

/// Traduce los nombres que el PDF da a las letras, como "eacute", a la letra.
enum NombresDeLetras {
    private static let sueltos: [String: String] = [
        "space": " ", "exclam": "!", "quotedbl": "\"", "numbersign": "#", "dollar": "$", "percent": "%", "ampersand": "&", "quotesingle": "'",
        "parenleft": "(", "parenright": ")", "asterisk": "*", "plus": "+", "comma": ",", "hyphen": "-", "period": ".", "slash": "/",
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
        "colon": ":", "semicolon": ";", "less": "<", "equal": "=", "greater": ">", "question": "?", "at": "@", "bracketleft": "[", "backslash": "\\",
        "bracketright": "]", "asciicircum": "^", "underscore": "_", "grave": "`", "braceleft": "{", "bar": "|", "braceright": "}", "asciitilde": "~",
        "quoteleft": "\u{2018}", "quoteright": "\u{2019}", "quotedblleft": "\u{201C}", "quotedblright": "\u{201D}", "quotesinglbase": "\u{201A}",
        "quotedblbase": "\u{201E}", "endash": "\u{2013}", "emdash": "\u{2014}", "bullet": "\u{2022}", "ellipsis": "\u{2026}", "fi": "fi", "fl": "fl",
        "ff": "ff", "ffi": "ffi", "ffl": "ffl", "exclamdown": "¡", "questiondown": "¿", "ordfeminine": "ª", "ordmasculine": "º", "degree": "°",
        "guillemotleft": "«", "guillemotright": "»", "section": "§", "paragraph": "¶", "copyright": "©", "registered": "®", "trademark": "™",
        "Euro": "€", "sterling": "£", "yen": "¥", "cent": "¢", "plusminus": "±", "multiply": "×", "divide": "÷", "minus": "\u{2212}", "mu": "µ",
        "germandbls": "ß", "ae": "æ", "AE": "Æ", "oe": "œ", "OE": "Œ", "oslash": "ø", "Oslash": "Ø", "dotlessi": "ı", "periodcentered": "·",
        "onehalf": "½", "onequarter": "¼", "threequarters": "¾", "onesuperior": "¹", "twosuperior": "²", "threesuperior": "³", "nbspace": "\u{A0}",
    ]
    private static let tildes = ["acute": "\u{301}", "grave": "\u{300}", "circumflex": "\u{302}", "dieresis": "\u{308}", "tilde": "\u{303}",
                                 "ring": "\u{30A}", "cedilla": "\u{327}", "caron": "\u{30C}"]

    static func unicode(_ nombre: String) -> String? {
        if let s = sueltos[nombre] { return s }
        if nombre.count == 1 { return nombre }
        if nombre.hasPrefix("uni"), nombre.count == 7, let v = UInt32(nombre.dropFirst(3), radix: 16), let u = UnicodeScalar(v) { return String(u) }
        if let (_, t) = tildes.first(where: { nombre.count == $0.key.count + 1 && nombre.hasSuffix($0.key) }) {
            return (String(nombre.first!) + t).precomposedStringWithCanonicalMapping
        }
        return nil
    }
}
