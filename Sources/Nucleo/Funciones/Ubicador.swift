import Foundation
import PDFKit

/// Dice qué zonas de la página ocupa un texto encontrado.
///
/// PDFKit se equivoca cuando los renglones van muy pegados y uno llega hasta el borde, como en un listado: junta su final con el
/// comienzo del siguiente y la zona que da deja letras por fuera. Por eso cada zona se compara con las letras que lee la app.
final class Ubicador {
    private struct Suelta {
        var base: CGPoint
        var tamano: Double
        var caja: CGRect
        var clave: String
        var fuente: FuentePDF?
        var bytes: Data
        var horizontal: Bool
        /// No se ve, como el texto que el OCR pone debajo de una página escaneada.
        var invisible: Bool
        /// Lleva el código del espacio. En algunas fuentes ese código es otra letra, así que solo cuenta si PDFKit no dice qué es.
        var espacio: Bool
        /// Lo que dice la letra, sin tildes ni mayúsculas. Un espacio queda vacío, y es nil si no se pudo saber.
        var dice: String?

        /// La altura completa del renglón, no solo la parte media de la letra.
        var zona: CGRect { CGRect(x: caja.minX, y: base.y - 0.22 * tamano, width: caja.width, height: 0.95 * tamano) }
        var centro: CGPoint { CGPoint(x: caja.midX, y: caja.midY) }
        func mismoRenglon(_ otra: Suelta) -> Bool { abs(base.y - otra.base.y) <= 0.5 * max(tamano, otra.tamano) }
    }

    private final class Lector: Recorrido {
        var letras: [Suelta] = []
        override func texto(_ op: Op, _ piezas: [PiezaTexto], _ tm: CGAffineTransform) -> [Op] {
            for case .letra(let l) in piezas where l.ancho > 0 {
                let m = l.matriz, t = estado.texto
                letras.append(Suelta(base: CGPoint(x: m.tx, y: m.ty), tamano: abs(t.tamano) * hypot(m.c, m.d), caja: l.caja,
                                     clave: "\(t.fuente?.nombre ?? "") \(l.bytes.base64EncodedString())", fuente: t.fuente, bytes: l.bytes, horizontal: abs(m.b) < 0.01 * abs(m.a), invisible: t.modo == 3, espacio: l.bytes == Data([32])))
            }
            return [op]
        }
    }

    private let doc: DocPDF?
    private let paginas: [Int]
    private var leidas: [Int: [Suelta]] = [:]
    /// Lo que dice cada letra de cada fuente, que es lo mismo en todo el documento.
    private var dicen: [String: String] = [:]
    private var sinLeer: Set<Sitio> = []
    private struct Sitio: Hashable { var clave: String, x: Int, y: Int }

    /// Si el archivo no se puede leer por dentro, se usan las zonas de PDFKit.
    init(_ doc: DocPDF?) {
        self.doc = doc
        paginas = doc?.paginas() ?? []
    }

    /// Las zonas de un texto seleccionado en la página i.
    func zonas(_ s: PDFSelection, _ p: PDFPage, _ i: Int) -> [CGRect] {
        let renglones = s.selectionsByLine().filter { $0.pages.contains(p) }.map { (texto: Self.llano($0.string ?? ""), caja: $0.bounds(for: p)) }.filter { $0.caja.width > 0 }
        let cajas = renglones.map(\.caja), letras = letras(i), cerca = cajas.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -1, dy: -1)
        guard !letras.isEmpty, renglones.contains(where: { !cuadra($0.texto, $0.caja, leer(letras.filter { cerca.contains($0.centro) }, p, i)) }) else {
            return cajas.map { soloSuRenglon($0, letras) }
        }
        // Las letras de esos renglones, y también las que PDFKit dejó por fuera en los lados.
        let leidas = leer(letras, p, i).filter { $0.dice != "" }, segunFuente = letras.map(Self.segunFuente).filter { $0.dice != "" }, buscado = Self.llano(s.string ?? "")
        let primera = s.numberOfTextRanges(on: p) > 0 ? p.selection(for: NSRange(location: s.range(at: 0, on: p).location, length: 1))?.bounds(for: p) : nil
        // Primero va lo que dice la fuente, porque si los renglones se tocan PDFKit los junta en uno y dice mal qué letra hay en cada sitio.
        for orden in [segunFuente, enOrdenDeLectura(segunFuente), leidas, enOrdenDeLectura(leidas)] {
            // Si el mismo dato está dos veces en esa parte de la página, se marcan las dos.
            let hallados = apariciones(buscado, orden, primera).filter { $0.contains { cerca.contains($0.centro) } }
            if !hallados.isEmpty { return hallados.flatMap(porRenglon).map { soloSuRenglon($0, letras) } }
        }
        // Sin saber cuáles letras son, se marcan completos los renglones que toca. Es mejor marcar de más que dejar algo por fuera.
        return cajas + porRenglon(leidas.filter { (cerca.minY...cerca.maxY).contains($0.centro.y) })
    }

    /// Con los renglones muy pegados, la caja de PDFKit alcanza el de arriba o el de abajo y también lo borraría. De ese lado se deja hasta
    /// donde llegan sus propias letras. En una página escaneada se queda entera, porque las letras del OCR no caen justo sobre la imagen.
    private func soloSuRenglon(_ caja: CGRect, _ letras: [Suelta]) -> CGRect {
        let propias = letras.filter { caja.contains($0.centro) }
        guard let una = propias.first, propias.allSatisfy({ $0.horizontal && !$0.invisible && $0.mismoRenglon(una) }) else { return caja }
        let minima = propias.reduce(CGRect.null) { $0.union($1.caja) }, normal = propias.reduce(minima) { $0.union($1.zona) }, otras = letras.filter { !$0.mismoRenglon(una) }
        var r = caja
        for hasta in [normal, minima] {
            for l in otras where l.caja.intersects(r) {
                let (abajo, arriba) = l.base.y > una.base.y ? (r.minY, min(r.maxY, max(hasta.maxY, l.caja.minY))) : (max(r.minY, min(hasta.minY, l.caja.maxY)), r.maxY)
                r = CGRect(x: r.minX, y: abajo, width: r.width, height: arriba - abajo)
            }
        }
        return r
    }

    /// La zona es buena si todas sus letras son del mismo renglón y son más o menos las del texto.
    private func cuadra(_ texto: String, _ caja: CGRect, _ letras: [Suelta]) -> Bool {
        let dentro = letras.filter { caja.contains($0.centro) && $0.dice != "" }
        guard let una = dentro.first else { return false }
        if dentro.contains(where: { !$0.horizontal }) { return true }
        // Una letra que no se pudo leer puede ser dos o tres, como "ffi".
        let alMenos = dentro.reduce(0) { $0 + ($1.dice?.count ?? 1) }, aLoMas = dentro.reduce(0) { $0 + ($1.dice?.count ?? 3) }
        return dentro.allSatisfy { $0.mismoRenglon(una) } && aLoMas >= texto.count && alMenos <= texto.count * 3 / 2 + 2
    }

    /// Los grupos de letras seguidas que dicen el texto. Si casi ninguna se pudo leer, tienen que empezar donde PDFKit ve la primera
    /// y repetirse donde se repiten los signos del texto.
    private func apariciones(_ texto: String, _ letras: [Suelta], _ primera: CGRect?) -> [[Suelta]] {
        let t = Array(texto)
        /// Hasta qué letra llega el texto si sigue en la letra j desde su signo k.
        func fin(_ j: Int, _ k: Int, _ dicen: [String: ArraySlice<Character>]) -> Int? {
            if k == t.count { return j }
            guard j < letras.count else { return nil }
            let l = letras[j]
            if let d = l.dice { return t[k...].starts(with: d) ? fin(j + 1, k + d.count, dicen) : nil }
            if let d = dicen[l.clave] { return t[k...].starts(with: d) ? fin(j + 1, k + d.count, dicen) : nil }
            for n in 1...3 where k + n <= t.count {
                if let r = fin(j + 1, k + n, dicen.merging([l.clave: t[k..<k + n]]) { $1 }) { return r }
            }
            return nil
        }
        guard !t.isEmpty else { return [] }
        return letras.indices.compactMap { inicio in
            guard let j = fin(inicio, 0, [:]) else { return nil }
            let r = Array(letras[inicio..<j]), una = r[0]
            let sabidas = r.reduce(0) { $0 + ($1.dice?.count ?? 0) }
            return sabidas * 2 >= t.count || primera.map { abs($0.minX - una.caja.minX) < 0.4 * una.tamano && ($0.minY...$0.maxY).contains(una.centro.y) } == true ? r : nil
        }
    }

    private func enOrdenDeLectura(_ letras: [Suelta]) -> [Suelta] {
        var renglones: [[Suelta]] = []
        for l in letras.sorted(by: { $0.base.y > $1.base.y }) {
            if renglones.last?[0].mismoRenglon(l) == true { renglones[renglones.count - 1].append(l) } else { renglones.append([l]) }
        }
        return renglones.flatMap { $0.sorted { $0.caja.minX < $1.caja.minX } }
    }

    private func porRenglon(_ letras: [Suelta]) -> [CGRect] {
        var r: [(una: Suelta, zona: CGRect)] = []
        for l in letras {
            if let k = r.firstIndex(where: { $0.una.mismoRenglon(l) }) { r[k].zona = r[k].zona.union(l.zona) } else { r.append((l, l.zona)) }
        }
        return r.map(\.zona)
    }

    /// Las letras de la página en el orden en que están escritas.
    private func letras(_ i: Int) -> [Suelta] {
        if let ya = leidas[i] { return ya }
        guard let doc, i < paginas.count else { return [] }
        let l = Lector(doc)
        _ = l.recorrerPagina(paginas[i])
        leidas[i] = sinRepetir(l.letras)
        return leidas[i]!
    }

    /// Pone lo que dice cada letra. Se le pregunta a PDFKit en varios sitios de la página, porque en los renglones donde se equivoca no responde.
    private func leer(_ unas: [Suelta], _ p: PDFPage, _ i: Int) -> [Suelta] {
        let faltan = Set(unas.map(\.clave)).filter { dicen[$0] == nil && !sinLeer.contains(Sitio(clave: $0, x: i, y: 0)) }
        if !faltan.isEmpty {
            for (clave, iguales) in Dictionary(grouping: letras(i).filter { faltan.contains($0.clave) }, by: \.clave) {
                let salto = max(1, iguales.count / 3)
                let votos = stride(from: 0, to: iguales.count, by: salto).prefix(4).compactMap { k -> String? in
                    let c = iguales[k].caja
                    guard let s = p.selection(for: c.insetBy(dx: c.width * 0.25, dy: c.height * 0.2))?.string, !s.isEmpty, s.count <= 3 else { return nil }
                    // Un espacio, o una tilde escrita aparte de su letra, queda vacío.
                    return Self.llano(s)
                }
                if let v = Dictionary(grouping: votos, by: { $0 }).max(by: { $0.value.count < $1.value.count }), v.value.count * 2 > votos.count {
                    dicen[clave] = v.key
                } else { sinLeer.insert(Sitio(clave: clave, x: i, y: 0)) }
            }
        }
        return unas.map { (l: Suelta) -> Suelta in
            var l = l
            l.dice = dicen[l.clave] ?? (l.espacio ? "" : nil)
            return l
        }
    }

    /// Si una letra que PDFKit da en ese sitio es en realidad una que está por fuera de la zona, según lo que lee la app.
    func esta(_ letra: String, _ sitio: CGRect, porFueraDe zona: CGRect, _ i: Int) -> Bool {
        let dice = Self.llano(letra)
        return letras(i).contains { l in
            l.horizontal && (sitio.minX - 1...sitio.maxX + 1).contains(l.centro.x) && (l.zona.minY...l.zona.maxY).contains(sitio.midY)
                && !l.caja.insetBy(dx: l.caja.width * 0.05, dy: l.caja.height * 0.05).intersects(zona) && Self.segunFuente(l).dice == dice
        }
    }

    private static func segunFuente(_ l: Suelta) -> Suelta {
        var l = l
        l.dice = l.fuente?.letras[l.bytes.reduce(0) { $0 << 8 | Int($1) }].map(llano) ?? (l.espacio ? "" : nil)
        return l
    }

    /// Quita las letras escritas dos veces casi en el mismo sitio, que es como algunos programas hacen la negrita.
    private func sinRepetir(_ letras: [Suelta]) -> [Suelta] {
        var puestas: Set<Sitio> = []
        return letras.filter { l in
            let paso = max(l.tamano * 0.05, 0.05), x = Int((l.base.x / paso).rounded()), y = Int((l.base.y / paso).rounded())
            for dx in -1...1 { for dy in -1...1 where puestas.contains(Sitio(clave: l.clave, x: x + dx, y: y + dy)) { return false } }
            puestas.insert(Sitio(clave: l.clave, x: x, y: y))
            return true
        }
    }

    private static func llano(_ s: String) -> String {
        String(s.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { !$0.isWhitespace })
    }
}
