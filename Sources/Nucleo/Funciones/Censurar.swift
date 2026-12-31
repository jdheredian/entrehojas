import Foundation
import PDFKit

public enum Censurar {
    /// Las zonas donde aparece un texto, por página. Sirve para censurar todas sus apariciones, también las que pasan de un renglón a otro.
    public static func buscar(_ texto: String, en url: URL) throws -> [Int: [CGRect]] {
        guard let frase = Frase(texto) else { return [:] }
        let vista = try Archivos.abrir(url), doc = try? Archivos.abrirEstructura(url), ubicador = Ubicador(doc)
        var tramos: [Int: [NSRange]] = [:]
        for (i, t) in try LectorDeTexto(doc).leer(vista).enumerated() { tramos[i] = vista.page(at: i).map { frase.tramos(t, $0) } }
        // PDFKit también busca, por si reconoce una letra que aquí se compara distinto.
        for s in vista.findString(texto.trimmingCharacters(in: .whitespacesAndNewlines), withOptions: [.caseInsensitive, .diacriticInsensitive]) {
            for p in s.pages {
                for k in 0..<s.numberOfTextRanges(on: p) {
                    let r = s.range(at: k, on: p), i = vista.index(for: p)
                    if tramos[i]?.contains(where: { NSIntersectionRange($0, r).length > 0 }) != true { tramos[i, default: []].append(r) }
                }
            }
        }
        var r: [Int: [CGRect]] = [:]
        for (i, rangos) in tramos where !rangos.isEmpty {
            guard let p = vista.page(at: i) else { continue }
            r[i] = rangos.compactMap { p.selection(for: $0) }.flatMap { ubicador.zonas($0, p, i) }
        }
        return r
    }

    /// Borra del archivo lo que hay en cada zona y deja un rectángulo negro en su lugar.
    /// Las zonas van en las coordenadas internas de cada página, que son las que usa PDFKit.
    ///
    /// También borra en todas las páginas lo que está por fuera de la parte visible, como lo que esconde un recorte. La búsqueda no lo
    /// ve, así que la persona no sabe que sigue ahí, y otro programa lo puede leer.
    public static func aplicar(_ url: URL, _ zonas: [Int: [CGRect]], en carpeta: URL?) throws -> Resultado {
        guard zonas.values.contains(where: { !$0.isEmpty }) else { throw ErrorPDF("Marca primero lo que hay que censurar.") }
        let original = try Archivos.abrir(url), doc = try Archivos.abrirEstructura(url), paginas = doc.paginas()
        guard paginas.count == original.pageCount else { throw ErrorPDF("El PDF está dañado. Usa primero Reparar.") }
        var secretos: Set<String> = [], dudosas: Set<Int> = [], porMirar: Set<Int> = [], habiaFuera = false
        for i in paginas.indices {
            let rects = zonas[i] ?? [], visible = doc.caja(paginas[i]).caja
            for r in rects {
                for linea in original.page(at: i)?.selection(for: r)?.string?.components(separatedBy: .newlines) ?? [] {
                    let s = linea.trimmingCharacters(in: .whitespaces)
                    if s.count > 3 { secretos.insert(s) }
                }
            }
            let b = Borrador(doc, zonas: rects, soloTexto: false, visible: visible)
            b.limpiar(paginas[i])
            if b.dudoso && !rects.isEmpty || b.quedoFuera { dudosas.insert(i) }
            let notasFuera = quitarAnotacionesDeFuera(doc, paginas[i], visible)
            if b.habiaFuera || notasFuera { habiaFuera = true }
            if b.habiaFuera || b.dudoso || b.dudosoLejos || doc.rect(doc.obtener(paginas[i]).diccionario?["MediaBox"]) != visible { porMirar.insert(i) }
            guard !rects.isEmpty else { continue }
            quitarAnotaciones(doc, paginas[i], rects)
            let cajas = rects.map { "\(Obj.escribirNumero($0.minX)) \(Obj.escribirNumero($0.minY)) \(Obj.escribirNumero($0.width)) \(Obj.escribirNumero($0.height)) re" }
            doc.agregarContenido(paginas[i], Data("q 0 g \(cajas.joined(separator: " ")) f Q\n".utf8))
        }
        limpiarDocumento(doc, secretos)

        var datos = doc.escribir()
        // Se vuelve a abrir el resultado y se busca texto en cada zona. Si queda algo, la página pasa a ser una imagen.
        dudosas.formUnion(quedaTexto(datos, zonas))
        dudosas.formUnion(quedaFuera(datos, porMirar))
        if !dudosas.isEmpty {
            guard let vista = PDFDocument(data: datos) else { throw ErrorPDF("No se pudo comprobar la censura, así que no se guardó nada.") }
            for i in dudosas {
                guard let img = Imagenes.pagina(vista.page(at: i)!, ppp: 200), let jpg = Imagenes.codificar(img, .jpeg, calidad: 0.9) else {
                    throw ErrorPDF("No se pudo censurar la página \(i + 1).")
                }
                volverImagen(doc, paginas[i], img, jpg)
            }
            datos = doc.escribir()
            guard quedaTexto(datos, zonas).isEmpty, quedaFuera(datos, porMirar).isEmpty else { throw ErrorPDF("Quedó texto debajo de la censura, así que no se guardó nada.") }
        }
        let salida = Archivos.salida(para: url, sufijo: Funcion.censurar.sufijo, en: carpeta)
        try Archivos.guardar(datos, en: salida)
        var avisos = [tr("Lo censurado se borró del archivo. También se quitaron los metadatos, los adjuntos y las etiquetas de accesibilidad, que podían repetirlo.")]
        if habiaFuera { avisos.append(tr("También se borró lo que había por fuera de la parte visible de las páginas, que no se veía pero seguía en el archivo.")) }
        if !dudosas.isEmpty {
            avisos.append(tr("Páginas que quedaron como imagen, porque su texto no se podía borrar por partes: \(dudosas.sorted().map { String($0 + 1) }.joined(separator: ", "))."))
        }
        return Resultado(archivos: [salida], avisos: avisos)
    }

    static func quedaTexto(_ datos: Data, _ zonas: [Int: [CGRect]]) -> Set<Int> {
        guard let doc = PDFDocument(data: datos) else { return Set(zonas.keys) }
        lazy var ubicador = Ubicador(try? DocPDF(datos))
        return Set(zonas.filter { i, rects in
            guard let p = doc.page(at: i) else { return true }
            return rects.contains { r in
                // El borde se deja por fuera para no contar la letra vecina, que apenas lo toca. Si los renglones se tocan, PDFKit también
                // entrega letras de otro renglón o de los lados del hueco, así que cada una se busca en el sitio que le da la app.
                leeAlgo(p, r.insetBy(dx: min(2, r.width * 0.15), dy: min(2, r.height * 0.25))) { !ubicador.esta($0, $1, porFueraDe: r, i) }
            }
        }.keys)
    }

    /// Si PDFKit lee en una zona alguna letra que cuente, según lo que dice y el sitio que ocupa.
    private static func leeAlgo(_ p: PDFPage, _ zona: CGRect, _ cuenta: (String, CGRect) -> Bool) -> Bool {
        guard let x = p.selection(for: zona), !(x.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let s = (p.string ?? "") as NSString
        return (0..<x.numberOfTextRanges(on: p)).contains { k in
            let r = x.range(at: k, on: p)
            return (r.location..<min(r.location + r.length, s.length)).contains { j in
                let letra = s.substring(with: NSRange(location: j, length: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                return !letra.isEmpty && cuenta(letra, p.characterBounds(at: j).standardized)
            }
        }
    }

    /// Las páginas donde todavía se puede leer algo por fuera de la parte visible. Para verlo, se abre una copia con las páginas más grandes.
    static func quedaFuera(_ datos: Data, _ cuales: Set<Int>) -> Set<Int> {
        guard !cuales.isEmpty else { return [] }
        guard let doc = try? DocPDF(datos), let cerrada = PDFDocument(data: datos) else { return cuales }
        let paginas = doc.paginas(), visibles = paginas.map { doc.caja($0).caja }, lado = 7000.0
        for i in cuales where i < paginas.count {
            let v = visibles[i], grande = Obj.rect(CGRect(x: v.midX - lado, y: v.midY - lado, width: 2 * lado, height: 2 * lado))
            doc.editarDic(paginas[i]) { ($0["MediaBox"], $0["CropBox"]) = (grande, grande) }
        }
        guard let vista = PDFDocument(data: doc.escribir()) else { return cuales }
        return cuales.filter { i in
            guard i < paginas.count, let p = vista.page(at: i) else { return true }
            func letras(_ p: PDFPage?) -> Int { (p?.string ?? "").reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) } }
            guard letras(p) > letras(cerrada.page(at: i)) else { return false }
            // Una letra que se asoma por el borde también se ve, así que no cuenta.
            let v = visibles[i]
            return Borrador.alrededor(de: v).contains { leeAlgo(p, $0) { !$1.insetBy(dx: -1, dy: -1).intersects(v) } }
        }
    }

    /// Quita las notas, los enlaces y los campos que están completos por fuera de la parte visible.
    private static func quitarAnotacionesDeFuera(_ doc: DocPDF, _ pagina: Int, _ visible: CGRect) -> Bool {
        guard let notas = doc.resolver(doc.obtener(pagina).diccionario?["Annots"]).lista else { return false }
        var quitadas: Set<Int> = []
        let quedan = notas.filter { o in
            // La ventana de un comentario suele ir al lado de la página y no tiene texto propio.
            guard let d = doc.resolver(o).diccionario, d["Subtype"]?.comoNombre != "Popup", let r = doc.rect(d["Rect"]), !visible.intersects(r) else { return true }
            for n in [o.referencia, d["Popup"]?.referencia] { if let n { quitadas.insert(n) } }
            return false
        }.filter { !quitadas.contains($0.referencia ?? -1) }
        guard quedan.count < notas.count else { return false }
        doc.editarDic(pagina) { $0["Annots"] = .arreglo(quedan) }
        for n in quitadas {
            // El valor de un campo puede estar en su campo padre. Si otra parte del mismo campo sí se ve, se deja.
            if let padre = doc.obtener(n).diccionario?["Parent"]?.referencia, let hijos = doc.resolver(doc.obtener(padre).diccionario?["Kids"]).lista {
                let otros = hijos.filter { !quitadas.contains($0.referencia ?? -1) }
                doc.editarDic(padre) {
                    $0["Kids"] = .arreglo(otros)
                    if otros.isEmpty { for k in ["V", "DV", "RV"] { $0[k] = nil } }
                }
            }
            doc.cambiar(n, .nulo)
        }
        return true
    }

    private static func quitarAnotaciones(_ doc: DocPDF, _ pagina: Int, _ zonas: [CGRect]) {
        guard let notas = doc.resolver(doc.obtener(pagina).diccionario?["Annots"]).lista else { return }
        var quitadas: Set<Int> = []
        let quedan = notas.filter { o in
            guard let d = doc.resolver(o).diccionario, let r = doc.rect(d["Rect"]), zonas.contains(where: { $0.intersects(r) }) else { return true }
            if let n = o.referencia { quitadas.insert(n) }
            // La ventana de un comentario repite su texto.
            if let n = d["Popup"]?.referencia { quitadas.insert(n) }
            // El valor de un campo puede estar en su campo padre.
            if let padre = d["Parent"]?.referencia { doc.editarDic(padre) { for k in ["V", "DV", "RV", "Kids"] { $0[k] = nil } } }
            return false
        }.filter { !quitadas.contains($0.referencia ?? -1) }
        guard quedan.count < notas.count else { return }
        doc.editarDic(pagina) { $0["Annots"] = .arreglo(quedan) }
        for n in quitadas { doc.cambiar(n, .nulo) }
    }

    /// Quita lo que puede repetir el texto censurado por fuera de la página.
    private static func limpiarDocumento(_ doc: DocPDF, _ secretos: Set<String>) {
        let juntos = Set(secretos.map(TextoDePagina.junto)).filter { !$0.isEmpty }
        doc.editarTrailer { $0["Info"] = nil }
        guard let raiz = doc.resolver(.ref(doc.raiz)).diccionario else { return }
        if let nombres = raiz["Names"], var d = doc.resolver(nombres).diccionario {
            d["EmbeddedFiles"] = nil
            doc.editarDic(doc.raiz) { $0["Names"] = .dic(d) }
        }
        if let f = raiz["AcroForm"], var d = doc.resolver(f).diccionario {
            d["XFA"] = nil
            doc.editarDic(doc.raiz) { $0["AcroForm"] = .dic(d) }
        }
        doc.editarDic(doc.raiz) { for k in ["Metadata", "StructTreeRoot", "MarkInfo", "PieceInfo", "AF"] { $0[k] = nil } }
        for n in doc.numeros {
            guard let d = doc.obtener(n).diccionario else { continue }
            if d["Metadata"] != nil || d["PieceInfo"] != nil || d["Thumb"] != nil || d["ActualText"] != nil || d["Alt"] != nil {
                doc.editarDic(n) { for k in ["Metadata", "PieceInfo", "Thumb", "ActualText", "Alt"] { $0[k] = nil } }
            }
            // Los títulos del índice que repiten lo censurado. Se comparan sin espacios, porque PDFKit a veces los deja por fuera.
            if d["Parent"] != nil, let titulo = doc.resolver(d["Title"]).texto.map(TextoDePagina.junto), !titulo.isEmpty, juntos.contains(where: { titulo.contains($0) || $0.contains(titulo) }) {
                doc.editarDic(n) { $0["Title"] = .texto("Censurado") }
            }
        }
        // El contenido también puede llevar el texto leído en voz alta como una etiqueta.
        for p in doc.paginas() {
            let ops = Contenido.leer(doc.contenido(p))
            guard ops.contains(where: { $0.nombre == "BDC" && ($0.args.last?.diccionario?["ActualText"] ?? $0.args.last?.diccionario?["Alt"]) != nil }) else { continue }
            doc.reemplazarContenido(p, Contenido.escribir(ops.map { op in
                guard op.nombre == "BDC", var d = op.args.last?.diccionario else { return op }
                for k in ["ActualText", "Alt", "E"] { d[k] = nil }
                return Op("BDC", [op.args[0], .dic(d)])
            }))
        }
    }

    private static func volverImagen(_ doc: DocPDF, _ p: Int, _ img: CGImage, _ jpg: Data) {
        let n = doc.agregar(.flujo(Flujo(dic: [
            "Type": .nombre("XObject"), "Subtype": .nombre("Image"), "Width": .entero(img.width), "Height": .entero(img.height),
            "ColorSpace": .nombre("DeviceRGB"), "BitsPerComponent": .entero(8), "Filter": .nombre("DCTDecode"),
        ], datos: jpg)))
        let t = doc.tamanoVisible(p), m = CGAffineTransform(scaleX: t.width, y: t.height).concatenating(doc.deVistaAPagina(p))
        let numeros = [m.a, m.b, m.c, m.d, m.tx, m.ty].map(Obj.escribirNumero).joined(separator: " ")
        doc.editarDic(p) {
            $0["Resources"] = .dic(["XObject": .dic(["Pagina": .ref(n)])])
            $0["Annots"] = nil
        }
        doc.reemplazarContenido(p, Data("q \(numeros) cm /Pagina Do Q".utf8))
    }
}
