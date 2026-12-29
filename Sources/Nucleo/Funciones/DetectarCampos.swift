import Foundation
import PDFKit

/// Encuentra los espacios para llenar de un formulario impreso: renglones, cuadros vacíos y casillas.
final class LectorDeTrazos: Recorrido {
    var horizontales: [CGRect] = [], verticales: [CGRect] = [], cuadros: [CGRect] = []

    override func trazo(_ camino: [Op], _ pintar: Op) -> [Op] {
        guard pintar.nombre != "n" else { return camino + [pintar] }
        let bordes = ["S", "s", "B", "B*", "b", "b*"].contains(pintar.nombre)
        var punto = CGPoint.zero, inicio = CGPoint.zero, tramos: [CGRect] = [], rectos = true
        func hasta(_ p: CGPoint) {
            tramos.append(CGRect(x: min(punto.x, p.x), y: min(punto.y, p.y), width: abs(p.x - punto.x), height: abs(p.y - punto.y)))
            punto = p
        }
        func cerrar() {
            // Cuatro lados rectos que vuelven al comienzo son un cuadro.
            let caja = tramos.reduce(CGRect.null) { $0.union($1) }
            let lados = tramos.filter { $0.width > 0.5 || $0.height > 0.5 }
            if rectos, bordes, lados.count == 4, lados.allSatisfy({ $0.width < 0.5 || $0.height < 0.5 }), caja.width > 4, caja.height > 4 { cuadros.append(caja) } else if bordes { tramos.forEach(anotar) }
            tramos = []
            rectos = true
        }
        for op in camino {
            switch op.nombre {
            case "m":
                cerrar()
                punto = CGPoint(x: op.num(0), y: op.num(1)).applying(estado.ctm)
                inicio = punto
            case "l": hasta(CGPoint(x: op.num(0), y: op.num(1)).applying(estado.ctm))
            case "h": hasta(inicio)
            case "re":
                cerrar()
                let r = CGRect(x: op.num(0), y: op.num(1), width: op.num(2), height: op.num(3)).standardized.applying(estado.ctm)
                // Muchos programas dibujan una línea como un rectángulo muy delgado y relleno.
                if min(r.width, r.height) < 2 { anotar(r) } else if bordes { cuadros.append(r) }
            default: rectos = false
            }
        }
        if ["s", "b", "b*"].contains(pintar.nombre) { hasta(inicio) }
        cerrar()
        return camino + [pintar]
    }

    private func anotar(_ r: CGRect) {
        if r.height < 2, r.width > 8 { horizontales.append(r) } else if r.width < 2, r.height > 4 { verticales.append(r) }
    }
}

extension Formularios {
    public struct Hallado: Equatable, Sendable {
        public var pagina: Int
        public var tipo: Tipo
        public var zona: CGRect
        /// El rótulo que tiene al lado, que queda como nombre del campo.
        public var nombre: String?
    }

    /// Los espacios para llenar que todavía no son campos.
    public static func detectar(_ url: URL) throws -> [Hallado] {
        let vista = try Archivos.abrir(url), doc = try Archivos.abrirEstructura(url), paginas = doc.paginas()
        return paginas.indices.flatMap { i -> [Hallado] in
            guard let p = vista.page(at: i), p.rotation == 0 else { return [] }
            return enPagina(i, p, doc, paginas[i])
        }
    }

    private static func enPagina(_ i: Int, _ p: PDFPage, _ doc: DocPDF, _ num: Int) -> [Hallado] {
        let trazos = LectorDeTrazos(doc)
        _ = trazos.recorrerPagina(num)
        let hoja = p.bounds(for: .cropBox), texto = p.string ?? "", ns = texto as NSString
        let rellenos: Set<Character> = ["_", ".", "…"], casillas: Set<Character> = ["☐", "□", "❑", "❏", "▢", "◻", "⬜"]
        // Las letras de la página, sin los espacios.
        var letras: [(caja: CGRect, letra: Character)] = []
        guard !trazos.horizontales.isEmpty || !trazos.cuadros.isEmpty || texto.contains(where: { rellenos.contains($0) || casillas.contains($0) }) else { return [] }
        for k in 0..<ns.length {
            let uno = NSRange(location: k, length: 1)
            guard let c = ns.substring(with: uno).first, !c.isWhitespace, let s = p.selection(for: uno) else { continue }
            letras.append((s.bounds(for: p), c))
        }
        let escrito = letras.filter { !rellenos.contains($0.letra) && !casillas.contains($0.letra) }
        func hay(_ r: CGRect) -> Bool { escrito.contains { $0.caja.insetBy(dx: $0.caja.width * 0.2, dy: $0.caja.height * 0.3).intersects(r) } }
        /// Lo escrito en el mismo renglón, a la izquierda del espacio y sin otro espacio en medio.
        func rotulo(_ r: CGRect, _ otros: [CGRect]) -> String? {
            let y = r.minY + min(6, r.height / 2)
            var fila = escrito.filter { $0.caja.minY - 2 < y && $0.caja.maxY + 1 > y && $0.caja.midX < r.minX + 1 }.sorted { $0.caja.minX < $1.caja.minX }
            if let corte = otros.filter({ $0.maxX <= r.minX + 1 && $0.minY < y && $0.maxY > y }).map(\.maxX).max() { fila.removeAll { $0.caja.midX < corte } }
            guard let ultima = fila.last, r.minX - ultima.caja.maxX < 60 else { return nil }
            var s = "", antes: CGRect?
            for x in fila {
                if let a = antes {
                    let hueco = x.caja.minX - a.maxX
                    if hueco > 24 { s = "" } else if hueco > max(1, a.height * 0.12) { s += " " }
                }
                s.append(x.letra)
                antes = x.caja
            }
            // El punto separa niveles en el nombre de un campo.
            s = s.replacingOccurrences(of: ".", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " :*"))
            return s.isEmpty ? nil : String(s.suffix(60))
        }

        var zonas: [(tipo: Tipo, zona: CGRect, conRotulo: Bool)] = []
        func agregar(_ tipo: Tipo, _ zona: CGRect, conRotulo: Bool = false) {
            guard hoja.contains(zona.insetBy(dx: 1, dy: 1)), !zonas.contains(where: { $0.zona.insetBy(dx: 1, dy: 1).intersects(zona) }),
                  !p.annotations.contains(where: { $0.type == "Widget" && $0.bounds.insetBy(dx: 1, dy: 1).intersects(zona) }) else { return }
            zonas.append((tipo, zona, conRotulo))
        }

        // Casillas: un cuadro pequeño y vacío, o la letra que lo dibuja.
        for c in trazos.cuadros where (5...22).contains(c.width) && (5...22).contains(c.height) && abs(c.width - c.height) < 3 && !hay(c) { agregar(.casilla, c) }
        for l in letras where casillas.contains(l.letra) { agregar(.casilla, l.caja.insetBy(dx: 0, dy: max(0, (l.caja.height - l.caja.width) / 2))) }
        // Renglones hechos con guiones bajos o con puntos.
        for m in try! NSRegularExpression(pattern: #"_{4,}|\.{12,}|…{4,}|(?:\. ){10,}\.?"#).matches(in: texto, range: NSRange(location: 0, length: ns.length)) {
            for s in p.selection(for: m.range)?.selectionsByLine() ?? [] {
                let b = s.bounds(for: p)
                // Los puntos que llevan a un número son de un índice.
                let sigue = escrito.filter { $0.caja.midX > b.maxX && $0.caja.minY < b.minY + 6 && $0.caja.maxY > b.minY }.min { $0.caja.minX < $1.caja.minX }
                if s.string?.contains("_") != true, sigue?.letra.isNumber == true { continue }
                agregar(.texto, CGRect(x: b.minX, y: b.minY, width: b.width, height: max(14, b.height)))
            }
        }
        // Cuadros vacíos donde cabe un renglón. En una tabla quedan las celdas en blanco.
        for c in trazos.cuadros where c.width > 30 && (11...160).contains(c.height) && !hay(c.insetBy(dx: 1, dy: 1)) { agregar(.texto, c.insetBy(dx: 1, dy: 1)) }
        // Líneas dibujadas. Una línea también puede separar partes o ser de una tabla, así que tiene que verse como un espacio.
        for h in trazos.horizontales where h.width > 36 {
            let toca = trazos.verticales.contains { $0.insetBy(dx: -2, dy: -2).intersects(h) }
            let arriba = CGRect(x: h.minX, y: h.maxY + 0.5, width: h.width, height: 11)
            guard !toca, !hay(arriba) else { continue }
            let zona = CGRect(x: h.minX, y: h.maxY, width: h.width, height: 15)
            if rotulo(zona, []) != nil { agregar(.texto, zona, conRotulo: true); continue }
            // Una línea de firma tiene su rótulo debajo y es corta.
            let paralelas = trazos.horizontales.contains { $0 != h && abs($0.minX - h.minX) < 3 && abs($0.width - h.width) < 3 && abs($0.minY - h.minY) < 80 }
            let debajo = escrito.filter { $0.caja.intersects(CGRect(x: h.minX - 2, y: h.minY - 14, width: h.width, height: 12)) }.min { $0.caja.minX < $1.caja.minX }
            // Si debajo hay un número o un asterisco, es la línea de las notas al pie.
            if !paralelas, h.width < hoja.width * 0.5, let debajo, debajo.letra.isLetter { agregar(.texto, zona) }
        }
        let otras = zonas.map(\.zona)
        return zonas.map { z in Hallado(pagina: i, tipo: z.tipo, zona: z.zona, nombre: rotulo(z.zona, otras.filter { $0 != z.zona })) }
            .sorted { ($0.zona.maxY, -$0.zona.minX) > ($1.zona.maxY, -$1.zona.minX) }
    }
}
