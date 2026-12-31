import CoreText
import Foundation
import PDFKit

/// Un renglón de texto de una página, con lo que hace falta para escribir otro igual.
public struct Renglon: Sendable, Identifiable, Equatable {
    public let id = UUID()
    /// En las coordenadas internas de la página.
    public var caja: CGRect
    public var texto: String
    public var tamano: Double
    var base: CGPoint
    var angulo: Double
    var fuente: String
    var negrita: Bool
    var cursiva: Bool
    var serifa: Bool
    var fija: Bool
    var color: [Double]

    var ctFont: CTFont { fuente(tamano) }

    /// La misma letra si está instalada. Si no, una parecida del sistema.
    func fuente(_ tamano: Double) -> CTFont {
        let limpio = fuente.split(separator: "+").last.map(String.init) ?? fuente
        let propia = CTFontCreateWithName(limpio as CFString, tamano, nil)
        if CTFontCopyPostScriptName(propia) as String == limpio { return propia }
        let familia = fija ? "Courier New" : serifa ? "Times New Roman" : "Helvetica Neue"
        let f = CTFontCreateWithName(familia as CFString, tamano, nil)
        var rasgos: CTFontSymbolicTraits = []
        if negrita { rasgos.insert(.traitBold) }
        if cursiva { rasgos.insert(.traitItalic) }
        return CTFontCreateCopyWithSymbolicTraits(f, tamano, nil, rasgos, [.traitBold, .traitItalic]) ?? f
    }

    var cgColor: CGColor { CGColor(srgbRed: color[0], green: color[1], blue: color[2], alpha: 1) }
}

/// Junta las letras de una página en renglones, separando las columnas y las celdas.
final class LectorDeRenglones: Recorrido {
    private struct Suelta {
        var letra: Letra
        var texto: EstadoTexto
        var color: [Double]
    }
    private var letras: [Suelta] = []

    override func texto(_ op: Op, _ piezas: [PiezaTexto], _ tm: CGAffineTransform) -> [Op] {
        for case .letra(let l) in piezas where l.ancho > 0 { letras.append(Suelta(letra: l, texto: estado.texto, color: estado.relleno)) }
        return [op]
    }

    func leer(_ pagina: Int, _ vista: PDFPage) -> [Renglon] {
        letras = []
        _ = recorrerPagina(pagina)
        let todo = doc.paginas().firstIndex(of: pagina).map { LectorDeTexto(doc).leer(vista, $0) }
        var r: [Renglon] = [], actual: [Suelta] = []
        func escala(_ s: Suelta) -> Double { s.texto.tamano * hypot(s.letra.matriz.c, s.letra.matriz.d) }
        func cerrar() {
            defer { actual = [] }
            guard let a = actual.first, let f = a.texto.fuente else { return }
            let t = escala(a)
            // La altura completa del renglón, no solo la parte media de las letras.
            var caja = actual.reduce(CGRect.null) { $0.union($1.letra.caja) }
            let angulo = atan2(a.letra.matriz.b, a.letra.matriz.a)
            if abs(angulo) < 0.01 { caja = CGRect(x: caja.minX, y: a.letra.matriz.ty - 0.22 * t, width: caja.width, height: 0.95 * t) }
            guard let sel = vista.selection(for: caja.insetBy(dx: 0.2, dy: t * 0.2)), var s = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !s.isEmpty else { return }
            if let todo, todo.corregido { s = (0..<sel.numberOfTextRanges(on: vista)).map { todo.desde(sel.range(at: $0, on: vista)) }.joined(separator: " ") }
            r.append(Renglon(caja: caja, texto: s.replacingOccurrences(of: "\n", with: " "), tamano: t,
                             base: CGPoint(x: a.letra.matriz.tx, y: a.letra.matriz.ty), angulo: angulo, fuente: f.nombre,
                             negrita: f.negrita, cursiva: f.cursiva, serifa: f.conSerifa, fija: f.monoespaciada, color: a.color))
        }
        for s in letras {
            if let u = actual.last {
                let t = max(escala(u), 1), m = u.letra.matriz
                // Distancia a la letra anterior, medida a lo largo del renglón y a través de él.
                let largo = hypot(m.a, m.b), ux = largo > 0 ? m.a / largo : 1, uy = largo > 0 ? m.b / largo : 0
                let finX = m.tx + ux * u.letra.ancho * u.texto.tamano * largo * u.texto.horizontal
                let finY = m.ty + uy * u.letra.ancho * u.texto.tamano * largo * u.texto.horizontal
                let dx = s.letra.matriz.tx - finX, dy = s.letra.matriz.ty - finY
                let avance = dx * ux + dy * uy, salto = abs(dy * ux - dx * uy)
                if salto > 0.45 * t || avance > 1.2 * t || avance < -0.6 * t { cerrar() }
            }
            actual.append(s)
        }
        cerrar()
        return r
    }
}

public enum EditarTexto {
    public struct Cambio: Sendable {
        public var pagina: Int
        public var renglon: Renglon
        public var nuevo: String
        public init(pagina: Int, renglon: Renglon, nuevo: String) {
            self.pagina = pagina
            self.renglon = renglon
            self.nuevo = nuevo
        }
    }

    public struct Agregado: Sendable {
        public var pagina: Int
        /// Donde se apoya la primera letra, en las coordenadas internas de la página.
        public var punto: CGPoint
        public var texto: String
        public var tamano: Double
        public var color: [Double]
        public init(pagina: Int, punto: CGPoint, texto: String, tamano: Double, color: [Double] = [0, 0, 0]) {
            self.pagina = pagina
            self.punto = punto
            self.texto = texto
            self.tamano = tamano
            self.color = color
        }
    }

    /// Los renglones de una página que se pueden editar.
    public static func renglones(_ url: URL, pagina: Int) throws -> [Renglon] {
        let vista = try Archivos.abrir(url), doc = try Archivos.abrirEstructura(url), paginas = doc.paginas()
        guard pagina < paginas.count, let p = vista.page(at: pagina) else { return [] }
        return LectorDeRenglones(doc).leer(paginas[pagina], p)
    }

    public static func aplicar(_ url: URL, _ cambios: [Cambio], _ agregados: [Agregado], _ figuras: [Figura] = [], en carpeta: URL?) throws -> Resultado {
        guard !cambios.isEmpty || !agregados.isEmpty || !figuras.isEmpty else { throw ErrorPDF("Todavía no has hecho ningún cambio.") }
        let (datos, avisos) = try editar(url, cambios, agregados, figuras)
        let salida = Archivos.salida(para: url, sufijo: Funcion.editarTexto.sufijo, en: carpeta)
        try Archivos.guardar(datos, en: salida)
        return Resultado(archivos: [salida], avisos: avisos)
    }

    /// El PDF con los cambios, sin guardarlo. Sirve para mostrar cómo va quedando.
    public static func editar(_ url: URL, _ cambios: [Cambio], _ agregados: [Agregado], _ figuras: [Figura] = []) throws -> (datos: Data, avisos: [String]) {
        let doc = try Archivos.abrirEstructura(url), paginas = doc.paginas()
        var avisos: Set<String> = []
        for (i, grupo) in Dictionary(grouping: cambios, by: \.pagina) {
            let b = Borrador(doc, zonas: grupo.map(\.renglon.caja), soloTexto: true)
            b.limpiar(paginas[i])
            guard !b.dudoso else { throw ErrorPDF("El texto de la página \(i + 1) usa una codificación que no se puede editar.") }
        }
        let tocadas = Set(cambios.map(\.pagina) + agregados.map(\.pagina) + figuras.map(\.pagina)).sorted()
        try doc.superponer(en: tocadas.map { paginas[$0] }) { ctx, _, k in
            let aVista = doc.deVistaAPagina(paginas[tocadas[k]]).inverted()
            // Las figuras van primero, para que un texto nuevo se pueda poner encima de una forma rellena.
            for f in figuras where f.pagina == tocadas[k] { try f.dibujar(ctx, aVista) }
            // El texto se dibuja en las coordenadas internas de la página.
            ctx.concatenate(aVista)
            for c in cambios where c.pagina == tocadas[k] && !c.nuevo.isEmpty {
                let r = c.renglon, l = Marcas.linea(c.nuevo, r.ctFont, r.cgColor)
                let limpio = r.fuente.split(separator: "+").last.map(String.init) ?? r.fuente, usada = CTFontCopyPostScriptName(r.ctFont) as String
                if usada != limpio { avisos.insert(tr("La letra \(limpio) no está instalada y se usó \(CTFontCopyFamilyName(r.ctFont) as String).")) }
                ctx.saveGState()
                ctx.translateBy(x: r.base.x, y: r.base.y)
                ctx.rotate(by: r.angulo)
                ctx.textPosition = .zero
                CTLineDraw(l, ctx)
                ctx.restoreGState()
            }
            for a in agregados where a.pagina == tocadas[k] {
                let f = CTFontCreateWithName("Helvetica" as CFString, a.tamano, nil), color = CGColor(srgbRed: a.color[0], green: a.color[1], blue: a.color[2], alpha: 1)
                for (n, renglon) in a.texto.components(separatedBy: "\n").enumerated() {
                    ctx.textPosition = CGPoint(x: a.punto.x, y: a.punto.y - Double(n) * a.tamano * 1.2)
                    CTLineDraw(Marcas.linea(renglon, f, color), ctx)
                }
            }
        }
        return (doc.escribir(), avisos.sorted())
    }
}
