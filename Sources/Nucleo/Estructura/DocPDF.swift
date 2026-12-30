import CoreGraphics
import Foundation

public struct ErrorPDF: LocalizedError, Equatable {
    public let mensaje: String
    public init(_ clave: String.LocalizationValue) { mensaje = tr(clave) }
    /// Para un mensaje que ya está en el idioma de la app.
    public init(texto: String) { mensaje = texto }
    public var errorDescription: String? { mensaje }
}

/// Un PDF abierto como lo que es por dentro: una tabla de objetos numerados.
///
/// PDFKit muestra y une páginas, pero no deja quitar letras del contenido ni cambiar una imagen.
/// Esta clase sí, y es la base de censurar, editar, comprimir, firmar y reparar.
public final class DocPDF {
    enum Entrada {
        case en(Int)
        case comprimido(flujo: Int, indice: Int)
    }

    let b: [UInt8]
    private(set) var entradas: [Int: Entrada] = [:]
    private(set) var generaciones: [Int: Int] = [:]
    private var leidos: [Int: Obj] = [:]
    private var contenedores: [Int: [Int: Obj]] = [:]
    private var leyendo: Set<Int> = []
    private let clave: String?
    private var cifrado: Cifrado?
    private(set) var modificados: Set<Int> = []
    public private(set) var trailer: [String: Obj] = [:]
    private(set) var inicioXref = 0
    private(set) var xrefEsFlujo = false
    private var siguienteNumero = 1
    /// Dice si la tabla de objetos estaba dañada y hubo que armarla de nuevo.
    public private(set) var reconstruido = false

    // MARK: Abrir

    /// Con `clave` abre también un PDF cifrado. Lo que se lea y se guarde después ya no lo está.
    public init(_ datos: Data, clave: String? = nil) throws {
        self.clave = clave
        b = [UInt8](datos)
        guard b.count > 20 else { throw ErrorPDF("El archivo está vacío o no es un PDF.") }
        do {
            try leerXref()
        } catch {
            try reconstruir()
        }
        if paginas().isEmpty, !reconstruido { try reconstruir() }
    }

    /// Prepara la lectura de un PDF cifrado. Va antes de buscar las páginas, porque el catálogo también puede ir cifrado.
    private func abrirCifrado() throws {
        guard let dic = resolver(trailer["Encrypt"]).diccionario else { return }
        guard let clave else { throw ErrorPDF("El PDF tiene contraseña. Desbloquéalo primero.") }
        guard let c = Cifrado(dic.mapValues(resolver), id: identificador, clave: clave) else {
            throw ErrorPDF("La contraseña no es esa, o el PDF usa un cifrado que la app no conoce.")
        }
        // Lo que ya se leyó estaba cifrado, así que se vuelve a leer.
        (cifrado, leidos, contenedores) = (c, [:], [:])
    }

    /// El valor que identifica al archivo y que entra en la cuenta de su cifrado.
    private var identificador: Data {
        if case .cadena(let d) = resolver(resolver(trailer["ID"]).lista?.first) { d } else { Data() }
    }

    /// Un documento nuevo y sin páginas.
    public init() {
        (b, clave) = ([], nil)
        siguienteNumero = 3
        leidos[1] = .dic(["Type": .nombre("Catalog"), "Pages": .ref(2)])
        leidos[2] = .dic(["Type": .nombre("Pages"), "Kids": .arreglo([]), "Count": .entero(0)])
        trailer = ["Root": .ref(1)]
    }

    private func leerXref() throws {
        // El archivo dice al final dónde empieza su tabla de objetos.
        var q = b.count - 9, limite = max(0, b.count - 4096), inicio: Int?
        let lex0 = Lexico(b)
        while q >= limite {
            if lex0.empieza(con: "startxref", en: q) {
                var lex = Lexico(b, en: q + 9)
                inicio = lex.leerEntero()
                limite = b.count
            }
            q -= 1
        }
        guard let inicio else { throw ErrorPDF("Sin tabla de objetos.") }
        inicioXref = inicio
        var pendientes = [inicio], vistos: Set<Int> = [], primero = true
        while let pos = pendientes.popLast() {
            guard pos >= 0, pos < b.count, vistos.insert(pos).inserted else { continue }
            var lex = Lexico(b, en: pos)
            lex.saltarBlancos()
            let dic: [String: Obj]
            if lex.empieza(con: "xref") {
                lex.p += 4
                dic = try leerTabla(&lex)
            } else {
                guard let (_, _, obj) = leerIndirecto(en: lex.p), case .flujo(let f) = obj,
                      f.dic["Type"]?.comoNombre == "XRef" else { throw ErrorPDF("Tabla de objetos dañada.") }
                try leerFlujoXref(f)
                dic = f.dic
                if primero { xrefEsFlujo = true }
            }
            if primero { trailer = dic }
            primero = false
            if let previo = dic["Prev"]?.comoEntero { pendientes.append(previo) }
            if let mixto = dic["XRefStm"]?.comoEntero { pendientes.append(mixto) }
        }
        siguienteNumero = (entradas.keys.max() ?? 0) + 1
        try abrirCifrado()
        guard resolver(resolver(trailer["Root"]).diccionario?["Pages"]).diccionario != nil else {
            throw ErrorPDF("Sin catálogo.")
        }
    }

    private func leerTabla(_ lex: inout Lexico) throws -> [String: Obj] {
        while true {
            lex.saltarBlancos()
            if lex.empieza(con: "trailer") {
                lex.p += 7
                guard case .dic(let d) = lex.objeto() else { throw ErrorPDF("Tabla de objetos dañada.") }
                return d
            }
            guard let desde = lex.leerEntero(), let cuantos = lex.leerEntero() else { throw ErrorPDF("Tabla de objetos dañada.") }
            for i in 0..<cuantos {
                guard let pos = lex.leerEntero(), let gen = lex.leerEntero() else { throw ErrorPDF("Tabla de objetos dañada.") }
                lex.saltarBlancos()
                let usado = lex.empieza(con: "n")
                lex.p += 1
                if usado, pos > 0, entradas[desde + i] == nil, !libres.contains(desde + i) {
                    entradas[desde + i] = .en(pos)
                    if gen > 0 { generaciones[desde + i] = gen }
                } else if !usado, entradas[desde + i] == nil {
                    libres.insert(desde + i)
                }
            }
        }
    }
    private var libres: Set<Int> = []

    private func leerFlujoXref(_ f: Flujo) throws {
        guard let w = f.dic["W"]?.lista?.compactMap(\.comoEntero), w.count >= 3, w.allSatisfy({ $0 >= 0 && $0 <= 8 }),
              case let datos = [UInt8](descomprimir(f).datos) else { throw ErrorPDF("Tabla de objetos dañada.") }
        let indice = f.dic["Index"]?.lista?.compactMap(\.comoEntero) ?? [0, f.dic["Size"]?.comoEntero ?? 0]
        let ancho = w[0] + w[1] + w[2]
        guard ancho > 0 else { throw ErrorPDF("Tabla de objetos dañada.") }
        var i = 0
        func leer(_ n: Int) -> Int {
            var v = 0
            for _ in 0..<n {
                v = v << 8 | Int(datos[i])
                i += 1
            }
            return v
        }
        for par in stride(from: 0, to: indice.count - 1, by: 2) {
            for k in 0..<max(0, indice[par + 1]) {
                guard i + ancho <= datos.count else { return }
                let tipo = w[0] == 0 ? 1 : leer(w[0]), x = leer(w[1]), y = leer(w[2]), n = indice[par] + k
                guard entradas[n] == nil, !libres.contains(n) else { continue }
                switch tipo {
                case 1:
                    entradas[n] = .en(x)
                    if y > 0 { generaciones[n] = y }
                case 2: entradas[n] = .comprimido(flujo: x, indice: y)
                default: libres.insert(n)
                }
            }
        }
    }

    /// Lee "12 0 obj ... endobj" en una posición del archivo.
    private func leerIndirecto(en pos: Int) -> (Int, Int, Obj)? {
        guard pos >= 0, pos < b.count else { return nil }
        var lex = Lexico(b, en: pos)
        guard let num = lex.leerEntero(), let gen = lex.leerEntero() else { return nil }
        lex.saltarBlancos()
        guard lex.empieza(con: "obj") else { return nil }
        lex.p += 3
        let obj = lex.objeto()
        guard case .dic(let d) = obj else { return (num, gen, obj) }
        lex.saltarBlancos()
        guard lex.empieza(con: "stream") else { return (num, gen, obj) }
        var ini = lex.p + 6
        if ini < b.count, b[ini] == 13 { ini += 1 }
        if ini < b.count, b[ini] == 10 { ini += 1 }
        var largo = resolver(d["Length"]).comoEntero ?? -1
        if largo >= 0, ini + largo <= b.count {
            var fin = Lexico(b, en: ini + largo)
            while fin.p < b.count, Lexico.esBlanco(b[fin.p]) { fin.p += 1 }
            if !fin.empieza(con: "endstream") { largo = -1 }
        } else {
            largo = -1
        }
        if largo < 0 {
            // El largo declarado no sirve: el flujo va hasta "endstream".
            let fin = buscar("endstream", desde: ini) ?? buscar("endobj", desde: ini) ?? b.count
            largo = fin - ini
            if largo > 0, b[ini + largo - 1] == 10 { largo -= 1 }
            if largo > 0, b[ini + largo - 1] == 13 { largo -= 1 }
        }
        return (num, gen, .flujo(Flujo(dic: d, datos: Data(b[ini..<ini + largo]))))
    }

    private func buscar(_ s: StaticString, desde: Int) -> Int? {
        let n = s.utf8CodeUnitCount
        return b.withUnsafeBufferPointer { m in
            var q = desde
            while q + n <= m.count {
                guard let r = memmem(m.baseAddress! + q, m.count - q, s.utf8Start, n) else { return nil }
                q = UnsafeRawPointer(r) - UnsafeRawPointer(m.baseAddress!)
                return q
            }
            return nil
        }
    }

    /// Recorre todo el archivo y arma de nuevo la tabla con los objetos que encuentre.
    private func reconstruir() throws {
        reconstruido = true
        entradas = [:]
        generaciones = [:]
        leidos = [:]
        contenedores = [:]
        libres = []
        cifrado = nil
        trailer = [:]
        xrefEsFlujo = false
        var q = 0
        while let r = buscar("obj", desde: q) {
            q = r + 3
            // Hacia atrás desde "obj": blancos, generación, blancos, número.
            var i = r - 1
            func blancos() -> Bool {
                let ini = i
                while i >= 0, Lexico.esBlanco(b[i]) { i -= 1 }
                return i < ini
            }
            func cifras() -> Bool {
                let ini = i
                while i >= 0, Lexico.esDigito(b[i]) { i -= 1 }
                return i < ini
            }
            _ = blancos()
            guard cifras(), blancos(), cifras() else { continue }
            var lex = Lexico(b, en: i + 1)
            guard let num = lex.leerEntero(), let gen = lex.leerEntero(), num > 0, num < 10_000_000 else { continue }
            entradas[num] = .en(i + 1)
            generaciones[num] = gen > 0 ? gen : nil
        }
        q = 0
        while let r = buscar("trailer", desde: q) {
            q = r + 7
            var lex = Lexico(b, en: q)
            if case .dic(let d) = lex.objeto() { trailer.merge(d) { _, nuevo in nuevo } }
        }
        let sueltos = entradas.keys.sorted()
        for n in sueltos {
            guard case .flujo(let f) = obtener(n), f.dic["Type"]?.comoNombre == "XRef" else { continue }
            for k in ["Root", "Info", "Encrypt", "ID"] where trailer[k] == nil { trailer[k] = f.dic[k] }
        }
        try abrirCifrado()
        for n in sueltos {
            guard case .flujo(let f) = obtener(n), f.dic["Type"]?.comoNombre == "ObjStm" else { continue }
            for (indice, num) in numerosDentro(de: f).enumerated() where entradas[num] == nil {
                entradas[num] = .comprimido(flujo: n, indice: indice)
            }
        }
        siguienteNumero = (entradas.keys.max() ?? 0) + 1
        for k in ["Prev", "XRefStm", "Size", "W", "Index", "Filter", "DecodeParms", "Length", "Type"] { trailer[k] = nil }
        if resolver(trailer["Root"]).diccionario?["Pages"] == nil {
            trailer["Root"] = entradas.keys.sorted().last { obtener($0).diccionario?["Type"]?.comoNombre == "Catalog" }.map { .ref($0) }
        }
        guard !entradas.isEmpty else { throw ErrorPDF("El archivo no tiene objetos de PDF que se puedan leer.") }
        if paginas().isEmpty {
            // Sin árbol de páginas se arma uno con las páginas sueltas, en el orden de su número.
            let sueltas = entradas.keys.sorted().filter { obtener($0).diccionario?["Type"]?.comoNombre == "Page" }
            guard !sueltas.isEmpty else { throw ErrorPDF("El archivo no tiene páginas que se puedan recuperar.") }
            let arbol = agregar(.dic(["Type": .nombre("Pages"), "Kids": .arreglo(sueltas.map { .ref($0) }), "Count": .entero(sueltas.count)]))
            for n in sueltas { editarDic(n) { $0["Parent"] = .ref(arbol) } }
            var raiz = resolver(trailer["Root"]).diccionario ?? ["Type": .nombre("Catalog")]
            raiz["Pages"] = .ref(arbol)
            trailer["Root"] = .ref(agregar(.dic(raiz)))
        }
    }

    // MARK: Leer y cambiar objetos

    public func obtener(_ n: Int) -> Obj {
        if let o = leidos[n] { return o }
        guard let e = entradas[n], leyendo.insert(n).inserted else { return .nulo }
        defer { leyendo.remove(n) }
        var o = Obj.nulo
        switch e {
        case .en(let pos):
            var hallado = leerIndirecto(en: pos)
            if hallado?.0 != n { hallado = reconstruido ? nil : posicionReal(de: n).flatMap(leerIndirecto) }
            if let (_, gen, leido) = hallado { o = cifrado?.quitar(leido, n, gen) ?? leido }
        case .comprimido(let flujo, _):
            if contenedores[flujo] == nil {
                guard case .flujo(let f) = obtener(flujo) else { return .nulo }
                contenedores[flujo] = objetosDentro(de: f)
            }
            o = contenedores[flujo]?[n] ?? .nulo
        }
        leidos[n] = o
        return o
    }

    /// Cuando la tabla apunta a un sitio equivocado, busca la última definición del objeto.
    private func posicionReal(de n: Int) -> Int? {
        if posiciones == nil {
            var p: [Int: Int] = [:], q = 0
            while let r = buscar(" obj", desde: q) {
                q = r + 4
                var i = r - 1
                while i >= 0, Lexico.esDigito(b[i]) { i -= 1 }
                while i >= 0, Lexico.esBlanco(b[i]) { i -= 1 }
                while i >= 0, Lexico.esDigito(b[i]) { i -= 1 }
                var lex = Lexico(b, en: i + 1)
                if let num = lex.leerEntero() { p[num] = i + 1 }
            }
            posiciones = p
        }
        return posiciones?[n]
    }
    private var posiciones: [Int: Int]?

    private func numerosDentro(de f: Flujo) -> [Int] {
        var lex = Lexico([UInt8](descomprimir(f).datos)), r: [Int] = []
        for _ in 0..<max(0, resolver(f.dic["N"]).comoEntero ?? 0) {
            guard let n = lex.leerEntero(), lex.leerEntero() != nil else { break }
            r.append(n)
        }
        return r
    }

    private func objetosDentro(de f: Flujo) -> [Int: Obj] {
        let datos = [UInt8](descomprimir(f).datos), primero = resolver(f.dic["First"]).comoEntero ?? 0
        var lex = Lexico(datos), r: [Int: Obj] = [:]
        for _ in 0..<max(0, resolver(f.dic["N"]).comoEntero ?? 0) {
            guard let n = lex.leerEntero(), let pos = lex.leerEntero(), primero + pos <= datos.count else { break }
            var dentro = Lexico(datos, en: primero + pos)
            r[n] = dentro.objeto()
        }
        return r
    }

    /// Sigue las referencias hasta llegar a un objeto.
    public func resolver(_ o: Obj?) -> Obj {
        var o = o ?? .nulo, vueltas = 0
        while case .ref(let n) = o, vueltas < 20 {
            o = obtener(n)
            vueltas += 1
        }
        return o
    }

    @discardableResult
    public func agregar(_ o: Obj) -> Int {
        let n = siguienteNumero
        siguienteNumero += 1
        leidos[n] = o
        modificados.insert(n)
        return n
    }

    public func cambiar(_ n: Int, _ o: Obj) {
        leidos[n] = o
        modificados.insert(n)
    }

    func editarDic(_ n: Int, _ cambio: (inout [String: Obj]) -> Void) {
        switch obtener(n) {
        case .flujo(var f):
            cambio(&f.dic)
            cambiar(n, .flujo(f))
        case let o:
            var d = o.diccionario ?? [:]
            cambio(&d)
            cambiar(n, .dic(d))
        }
    }

    func editarTrailer(_ cambio: (inout [String: Obj]) -> Void) { cambio(&trailer) }

    /// El número del catálogo, de donde cuelga todo lo demás.
    var raiz: Int {
        if let n = trailer["Root"]?.referencia { return n }
        let n = agregar(resolver(trailer["Root"]))
        trailer["Root"] = .ref(n)
        return n
    }

    var numeros: [Int] { Set(entradas.keys).union(leidos.keys).sorted() }

    // MARK: Flujos

    /// Quita los filtros que se pueden quitar. Si queda uno de imagen, como JPEG, lo devuelve en `filtro`.
    public func descomprimir(_ f: Flujo) -> (datos: Data, filtro: String?) {
        var datos = f.datos
        let crudo = resolver(f.dic["Filter"] ?? f.dic["F"])
        let filtros = crudo.lista?.compactMap { resolver($0).comoNombre } ?? crudo.comoNombre.map { [$0] } ?? []
        let p = resolver(f.dic["DecodeParms"] ?? f.dic["DP"])
        for (i, filtro) in filtros.enumerated() {
            var par = (p.lista.map { i < $0.count ? resolver($0[i]) : .nulo } ?? p).diccionario ?? [:]
            for (k, v) in par { par[k] = resolver(v) }
            switch filtro {
            case "FlateDecode", "Fl": datos = Filtros.quitarPredictor(Filtros.inflar(datos) ?? Data(), par)
            case "LZWDecode", "LZW": datos = Filtros.quitarPredictor(Filtros.lzw(datos, anticipo: par["EarlyChange"]?.comoEntero ?? 1), par)
            case "ASCII85Decode", "A85": datos = Filtros.ascii85(datos)
            case "ASCIIHexDecode", "AHx": datos = Filtros.asciiHex(datos)
            case "RunLengthDecode", "RL": datos = Filtros.runLength(datos)
            case "Crypt": break
            default: return (datos, filtro)
            }
        }
        return (datos, nil)
    }

    public static func flujoComprimido(_ dic: [String: Obj], _ datos: Data) -> Obj {
        var d = dic
        d["Filter"] = .nombre("FlateDecode")
        d["DecodeParms"] = nil
        return .flujo(Flujo(dic: d, datos: Filtros.desinflar(datos)))
    }

    // MARK: Páginas

    /// Los números de objeto de las páginas, en orden. Lo que una página hereda queda escrito en ella.
    public func paginas() -> [Int] {
        if let paginasLeidas { return paginasLeidas }
        var r: [Int] = [], vistos: Set<Int> = []
        let heredables = ["Resources", "MediaBox", "CropBox", "Rotate"]
        func bajar(_ o: Obj, _ herencia: [String: Obj], _ nivel: Int) {
            guard nivel < 100, case .ref(let n) = o, vistos.insert(n).inserted, let d = obtener(n).diccionario else { return }
            var h = herencia
            for k in heredables { if let v = d[k] { h[k] = v } }
            if let hijos = resolver(d["Kids"]).lista, d["Type"]?.comoNombre != "Page" {
                for hijo in hijos { bajar(hijo, h, nivel + 1) }
            } else {
                let faltan = h.filter { d[$0.key] == nil }
                if !faltan.isEmpty {
                    let sinCambios = !modificados.contains(n)
                    editarDic(n) { $0.merge(faltan) { propio, _ in propio } }
                    if sinCambios { modificados.remove(n) }
                }
                r.append(n)
            }
        }
        if let raiz = resolver(trailer["Root"]).diccionario?["Pages"] { bajar(raiz, [:], 0) }
        paginasLeidas = r
        return r
    }
    private var paginasLeidas: [Int]?

    func rect(_ o: Obj?) -> CGRect? {
        guard let v = resolver(o).lista?.compactMap({ resolver($0).numero }), v.count == 4 else { return nil }
        let r = CGRect(x: min(v[0], v[2]), y: min(v[1], v[3]), width: abs(v[2] - v[0]), height: abs(v[3] - v[1]))
        return r.width > 0 && r.height > 0 ? r : nil
    }

    func matriz(_ o: Obj?) -> CGAffineTransform {
        guard let v = resolver(o).lista?.compactMap({ resolver($0).numero }), v.count == 6 else { return .identity }
        return CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
    }

    /// La parte visible de una página y cuánto está girada.
    func caja(_ pagina: Int) -> (caja: CGRect, giro: Int) {
        let d = obtener(pagina).diccionario ?? [:]
        let media = rect(d["MediaBox"]) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        let visible = rect(d["CropBox"]).map { $0.intersection(media) }
        let giro = (((resolver(d["Rotate"]).comoEntero ?? 0) % 360) + 360) % 360
        return (visible.map { $0.isNull || $0.isEmpty ? media : $0 } ?? media, giro)
    }

    /// Lleva un punto de la página como se ve, con el origen abajo a la izquierda, a sus coordenadas internas.
    func deVistaAPagina(_ pagina: Int) -> CGAffineTransform {
        let (c, giro) = caja(pagina)
        switch giro {
        case 90: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: c.maxX, ty: c.minY)
        case 180: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: c.maxX, ty: c.maxY)
        case 270: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: c.minX, ty: c.maxY)
        default: return CGAffineTransform(translationX: c.minX, y: c.minY)
        }
    }

    /// El ancho y el alto de la página como se ve, ya girada.
    func tamanoVisible(_ pagina: Int) -> CGSize {
        let (c, giro) = caja(pagina)
        return giro % 180 == 0 ? c.size : CGSize(width: c.height, height: c.width)
    }

    /// El contenido de la página en un solo bloque, sin comprimir.
    func contenido(_ pagina: Int) -> Data {
        let c = resolver(obtener(pagina).diccionario?["Contents"])
        if case .flujo(let f) = c { return descomprimir(f).datos }
        var r = Data()
        for o in c.lista ?? [] {
            if case .flujo(let f) = resolver(o) {
                r.append(descomprimir(f).datos)
                r.append(10)
            }
        }
        return r
    }

    // MARK: Copiar objetos de otro PDF

    /// Copia un objeto de otro PDF con todo lo que usa. `mapa` recuerda lo ya copiado.
    func importar(_ o: Obj, de otro: DocPDF, mapa: inout [Int: Int]) -> Obj {
        var cola: [(Int, Int)] = []
        func traducir(_ o: Obj) -> Obj {
            switch o {
            case .ref(let n):
                if let m = mapa[n] { return .ref(m) }
                let m = agregar(.nulo)
                mapa[n] = m
                cola.append((n, m))
                return .ref(m)
            case .arreglo(let a): return .arreglo(a.map(traducir))
            case .dic(let d): return .dic(d.mapValues(traducir))
            case .flujo(let f): return .flujo(Flujo(dic: f.dic.mapValues(traducir), datos: f.datos))
            default: return o
            }
        }
        let r = traducir(o)
        while let (n, m) = cola.popLast() {
            var copia = otro.obtener(n)
            // Una página copiada no arrastra el árbol de páginas del otro documento.
            if case .dic(var d) = copia, d["Type"]?.comoNombre == "Page" {
                d["Parent"] = nil
                copia = .dic(d)
            }
            leidos[m] = traducir(copia)
        }
        return r
    }

    // MARK: Guardar

    /// Escribe el documento completo. Lo que ya nadie usa no pasa al archivo nuevo.
    public func escribir(compacto: Bool = true, version: String = "1.7") -> Data { escribir(compacto: compacto, version: version, con: nil) }

    func escribir(compacto: Bool = true, version: String = "1.7", con proteccion: Proteccion?) -> Data {
        var orden: [Int] = [], numero: [Int: Int] = [:], pila: [Int] = []
        func visitar(_ o: Obj) {
            switch o {
            case .ref(let n):
                guard numero[n] == nil, obtener(n) != .nulo else { return }
                orden.append(n)
                numero[n] = orden.count
                pila.append(n)
            case .arreglo(let a): a.forEach(visitar)
            case .dic(let d): for k in d.keys.sorted() { visitar(d[k]!) }
            case .flujo(let f): for k in f.dic.keys.sorted() where k != "Length" { visitar(f.dic[k]!) }
            default: break
            }
        }
        var final: [String: Obj] = [:]
        for k in ["Root", "Info", "ID"] { final[k] = trailer[k] }
        if resolver(final["ID"]).lista?.isEmpty ?? true || (proteccion != nil && identificador.isEmpty) {
            let id = Obj.cadena(Data((0..<16).map { _ in UInt8.random(in: 0...255) }))
            final["ID"] = .arreglo([id, id])
        }
        let nuevo: Cifrado? = proteccion.map {
            // El identificador va sin cifrar, así que no puede ser una referencia.
            final["ID"] = .arreglo((resolver(final["ID"]).lista ?? []).map(resolver))
            if case .cadena(let id) = final["ID"]!.lista![0] { return Cifrado($0, id: id) }
            return Cifrado($0, id: Data())
        }
        visitar(.dic(final))
        while let n = pila.popLast() { visitar(obtener(n)) }

        let traducir: (Int) -> (Int, Int) = { (numero[$0] ?? 0, 0) }
        var salida = Data("%PDF-\(version)\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".unicodeScalars.map { UInt8($0.value) })
        var posicion = [Int](repeating: 0, count: orden.count + 1)
        var dentro: [Int: (Int, Int)] = [:], paquete: [(Int, Obj)] = [], total = orden.count

        func escribirSuelto(_ n: Int, _ o: Obj, cifrar: Bool = true) {
            if n < posicion.count { posicion[n] = salida.count } else { posicion.append(salida.count) }
            salida.append(contentsOf: "\(n) 0 obj\n".utf8)
            (cifrar ? nuevo?.poner(o, n) ?? o : o).escribir(en: &salida, numerar: traducir)
            salida.append(contentsOf: "\nendobj\n".utf8)
        }
        func cerrarPaquete() {
            guard !paquete.isEmpty else { return }
            total += 1
            var indice = "", cuerpo = Data()
            for (i, (n, o)) in paquete.enumerated() {
                indice += "\(n) \(cuerpo.count) "
                o.escribir(en: &cuerpo, numerar: traducir)
                cuerpo.append(10)
                dentro[n] = (total, i)
            }
            let f = DocPDF.flujoComprimido(["Type": .nombre("ObjStm"), "N": .entero(paquete.count), "First": .entero(indice.utf8.count)], Data(indice.utf8) + cuerpo)
            escribirSuelto(total, f)
            paquete = []
        }
        for (i, n) in orden.enumerated() {
            let o = obtener(n)
            if compacto, o.comoFlujo == nil {
                paquete.append((i + 1, o))
                if paquete.count == 200 { cerrarPaquete() }
            } else {
                escribirSuelto(i + 1, o)
            }
        }
        cerrarPaquete()
        if let nuevo {
            total += 1
            numero[-1] = total
            escribirSuelto(total, .dic(nuevo.dic), cifrar: false)
            final["Encrypt"] = .ref(-1)
        }
        let inicio = salida.count
        if compacto {
            total += 1
            var filas = Data([0, 0, 0, 0, 0, 0xFF, 0xFF])
            posicion.append(inicio)
            for n in 1...total {
                if let (c, i) = dentro[n] {
                    filas.append(2)
                    filas.append(contentsOf: [UInt8(c >> 24 & 255), UInt8(c >> 16 & 255), UInt8(c >> 8 & 255), UInt8(c & 255), UInt8(i >> 8), UInt8(i & 255)])
                } else {
                    let p = posicion[n]
                    filas.append(1)
                    filas.append(contentsOf: [UInt8(p >> 24 & 255), UInt8(p >> 16 & 255), UInt8(p >> 8 & 255), UInt8(p & 255), 0, 0])
                }
            }
            final["Type"] = .nombre("XRef")
            final["Size"] = .entero(total + 1)
            final["W"] = .arreglo([.entero(1), .entero(4), .entero(2)])
            escribirSuelto(total, DocPDF.flujoComprimido(final, filas), cifrar: false)
        } else {
            salida.append(contentsOf: "xref\n0 \(total + 1)\n0000000000 65535 f \n".utf8)
            for n in 1...total { salida.append(contentsOf: String(format: "%010d 00000 n \n", posicion[n]).utf8) }
            final["Size"] = .entero(total + 1)
            salida.append(contentsOf: "trailer\n".utf8)
            Obj.dic(final).escribir(en: &salida, numerar: traducir)
            salida.append(10)
        }
        salida.append(contentsOf: "startxref\n\(inicio)\n%%EOF\n".utf8)
        return salida
    }

    /// Agrega los cambios al final y deja intactos los bytes originales. Así no se daña una firma que ya exista.
    func escribirIncremental() -> Data {
        var salida = Data(b)
        if salida.last != 10 { salida.append(10) }
        var posicion: [Int: Int] = [:]
        let traducir: (Int) -> (Int, Int) = { ($0, self.generaciones[$0] ?? 0) }
        for n in modificados.sorted() {
            posicion[n] = salida.count
            salida.append(contentsOf: "\(n) \(generaciones[n] ?? 0) obj\n".utf8)
            obtener(n).escribir(en: &salida, numerar: traducir)
            salida.append(contentsOf: "\nendobj\n".utf8)
        }
        var final: [String: Obj] = ["Prev": .entero(inicioXref)]
        for k in ["Root", "Info", "ID"] { final[k] = trailer[k] }
        let inicio = salida.count
        if xrefEsFlujo {
            let n = siguienteNumero
            posicion[n] = inicio
            var filas = Data(), indice: [Obj] = []
            for k in posicion.keys.sorted() {
                let p = posicion[k]!, g = generaciones[k] ?? 0
                indice += [.entero(k), .entero(1)]
                filas.append(contentsOf: [1, UInt8(p >> 24 & 255), UInt8(p >> 16 & 255), UInt8(p >> 8 & 255), UInt8(p & 255), UInt8(g >> 8 & 255), UInt8(g & 255)])
            }
            final["Type"] = .nombre("XRef")
            final["Size"] = .entero(n + 1)
            final["W"] = .arreglo([.entero(1), .entero(4), .entero(2)])
            final["Index"] = .arreglo(indice)
            salida.append(contentsOf: "\(n) 0 obj\n".utf8)
            DocPDF.flujoComprimido(final, filas).escribir(en: &salida, numerar: traducir)
            salida.append(contentsOf: "\nendobj\n".utf8)
        } else {
            salida.append(contentsOf: "xref\n".utf8)
            for k in posicion.keys.sorted() {
                salida.append(contentsOf: "\(k) 1\n".utf8)
                salida.append(contentsOf: String(format: "%010d %05d n \n", posicion[k]!, generaciones[k] ?? 0).utf8)
            }
            final["Size"] = .entero(siguienteNumero)
            salida.append(contentsOf: "trailer\n".utf8)
            Obj.dic(final).escribir(en: &salida, numerar: traducir)
            salida.append(10)
        }
        salida.append(contentsOf: "startxref\n\(inicio)\n%%EOF\n".utf8)
        return salida
    }
}
