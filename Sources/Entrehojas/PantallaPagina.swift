import Nucleo
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Escoge con cuál archivo de la lista se trabaja, cuando la función es de uno a la vez.
struct SelectorArchivo: View {
    @Binding var url: URL?
    @Environment(Modelo.self) private var modelo

    var body: some View {
        HStack(spacing: 8) {
            Picker("Archivo", selection: $url) {
                ForEach(modelo.utiles, id: \.self) { Text(corto($0.lastPathComponent)).tag(Optional($0)) }
            }
            .labelsHidden().fixedSize()
            Button("Abrir otro…") {
                let antes = Set(modelo.archivos)
                modelo.escogerArchivos(varios: false)
                if let nuevo = modelo.utiles.first(where: { !antes.contains($0) }) { url = nuevo }
            }
            .buttonStyle(BotonSimple())
        }
    }
}

/// Un nombre largo se corta por la mitad, para que se vea también cómo termina.
private func corto(_ s: String) -> String { s.count <= 26 ? s : "\(s.prefix(13))…\(s.suffix(12))" }

/// La pantalla de las funciones en las que se marca algo sobre la página.
struct PantallaPagina: View {
    let funcion: Funcion
    @Environment(Modelo.self) private var modelo
    @State private var url: URL?
    @State private var doc: PDFDocument?
    @State private var falla: String?

    // La zona para firmar o recortar
    @State private var zonas: [Marca] = []
    @State private var alcance = Alcance.estePdf
    @State private var censura = CensuraEnCurso()
    @State private var edicion = EdicionEnCurso()
    @State private var renglones: [Int: [Renglon]] = [:]
    @State private var irA: Int?
    // Firmar
    @State private var rubrica = RubricaElegida()
    // Formularios
    @State private var herramienta = Herramienta.llenar
    @State private var aplanar = false
    @State private var notaCampos = ""

    /// Hasta dónde llega el recorte que se marcó.
    enum Alcance: Hashable { case estePdf, estaPagina, todosLosPdf }
    enum Herramienta: Hashable { case llenar, campo(Formularios.Tipo), quitar }

    var body: some View {
        VStack(spacing: 0) {
            if modelo.utiles.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    Encabezado(titulo: funcion.nombre, texto: funcion.explicacion)
                    ListaArchivos()
                }
                .padding(24)
            } else {
                HStack(spacing: 0) {
                    if let doc {
                        LienzoPDF(documento: doc, marcas: marcas, modo: modo, irA: irA, alMarcar: marcar, alTocar: tocar, alTrazar: trazar)
                    } else {
                        Text(falla ?? "").foregroundStyle(Estilo.error).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Rectangle().fill(Estilo.linea).frame(width: 1)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Encabezado(titulo: funcion.nombre, texto: funcion.explicacion)
                            SelectorArchivo(url: $url)
                            panel.disabled(doc == nil)
                        }
                        .textFieldStyle(.roundedBorder)
                        .padding(20)
                    }
                    .frame(width: 320)
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            BarraAccion(verbo: funcion.verbo, activo: listo, accion: correr)
        }
        .onChange(of: modelo.utiles, initial: true) {
            if url == nil || !modelo.utiles.contains(url!) { url = modelo.utiles.first }
            if modelo.utiles.count < 2, alcance == .todosLosPdf { alcance = .estePdf }
        }
        .onChange(of: url, initial: true) { abrir() }
    }

    private func abrir() {
        (zonas, renglones, censura, notaCampos, irA, falla, doc) = ([], [:], CensuraEnCurso(), "", nil, nil, nil)
        (edicion.hechos, edicion.elegido, edicion.nota) = ([], nil, "")
        guard let url else { return }
        do { doc = try Archivos.abrir(url) } catch { falla = error.localizedDescription }
    }

    private var modo: LienzoPDF.Modo {
        switch funcion {
        case .editarTexto: edicion.modo
        case .formularios: herramienta == .llenar ? .leer : herramienta == .quitar ? .punto : .zona
        default: .zona
        }
    }

    private var marcas: [Marca] {
        switch funcion {
        case .censurar: censura.zonas
        case .editarTexto: edicion.elegido.map { [Marca(pagina: $0.pagina, rect: $0.renglon.caja.insetBy(dx: -2, dy: -1), clase: .renglon)] } ?? []
        default: zonas
        }
    }

    private var listo: Bool {
        guard doc != nil else { return false }
        return switch funcion {
        case .editarTexto: !edicion.hechos.isEmpty
        case .censurar: !censura.zonas.isEmpty
        case .firmar: !zonas.isEmpty && rubrica.lista
        case .formularios: true
        default: !zonas.isEmpty
        }
    }

    // MARK: Panel de cada función

    @ViewBuilder private var panel: some View {
        switch funcion {
        case .censurar: PanelCensurar(c: $censura, url: url, doc: doc) { irA = $0 }
        case .recortar:
            let n = modelo.utiles.count
            Campo(nombre: tr("Qué se recorta"), ayuda: alcance == .estaPagina ? nil : tr("En las demás páginas se recorta la misma parte, según el tamaño de cada una.")) {
                Picker("", selection: $alcance) {
                    Text("Todas las páginas de este PDF").tag(Alcance.estePdf)
                    Text("Solo la página marcada").tag(Alcance.estaPagina)
                    if n > 1 { Text("Todas las páginas de los \(n) PDF de la lista").tag(Alcance.todosLosPdf) }
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
            Text("Lo recortado deja de verse, pero sigue en el archivo. Para borrar información usa Censurar.").font(.letra(12)).foregroundStyle(Estilo.suave)
        case .editarTexto: PanelEditar(e: $edicion, actualizar: actualizar)
        case .firmar:
            PanelFirma(r: $rubrica)
            Text(zonas.isEmpty ? "Arrastra en la página el espacio donde va la firma." : "La firma va en la página \(zonas[0].pagina + 1). Arrastra otra vez para cambiarla de sitio.").foregroundStyle(Estilo.suave)
        case .formularios: formulario
        default: EmptyView()
        }
    }

    @ViewBuilder private var formulario: some View {
        Campo(nombre: tr("Herramienta"), ayuda: ayudaCampos) {
            Picker("", selection: $herramienta) {
                Text("Llenar").tag(Herramienta.llenar)
                Text("Agregar campo de texto").tag(Herramienta.campo(.texto))
                Text("Agregar casilla").tag(Herramienta.campo(.casilla))
                Text("Quitar campo").tag(Herramienta.quitar)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        Campo(nombre: tr("Formulario sin campos"), ayuda: notaCampos.isEmpty ? tr("Busca los renglones, los cuadros vacíos y las casillas, y los convierte en campos.") : notaCampos) {
            Button("Detectar campos", action: detectarCampos).buttonStyle(BotonSimple())
        }
        Toggle("Dejar los campos fijos al guardar", isOn: $aplanar)
        Text("Fijos quiere decir que lo escrito pasa a ser parte de la página y ya no se puede cambiar.").font(.letra(12)).foregroundStyle(Estilo.suave)
    }

    private var ayudaCampos: String {
        switch herramienta {
        case .llenar: tr("Haz clic en un campo para escribir.")
        case .campo: tr("Arrastra en la página el espacio del campo.")
        case .quitar: tr("Haz clic en el campo que quieres quitar.")
        }
    }

    // MARK: Acciones

    private func marcar(_ pagina: Int, _ r: CGRect) {
        switch funcion {
        case .censurar: censura.aMano.append(Marca(pagina: pagina, rect: r, clase: .censura))
        case .editarTexto:
            switch edicion.herramienta {
            case .resaltar: edicion.poner(pagina, .resaltado(doc?.page(at: pagina).map { Figura.renglones(en: r, de: $0) } ?? [r]))
            case .rectangulo: edicion.poner(pagina, .rectangulo(r))
            case .ovalo: edicion.poner(pagina, .ovalo(r))
            case .imagen:
                guard let u = edicion.imagen else { return edicion.nota = tr("Escoge primero la imagen.") }
                edicion.poner(pagina, .imagen(u, r))
            default: return
            }
            actualizar()
        case .formularios:
            if case .campo(let tipo) = herramienta, let doc { Formularios.agregar(tipo, a: doc, pagina: pagina, zona: r) }
        default: zonas = [Marca(pagina: pagina, rect: r, clase: .zona)]
        }
    }

    private func trazar(_ pagina: Int, _ puntos: [CGPoint]) {
        edicion.poner(pagina, .trazo(puntos))
        actualizar()
    }

    private func tocar(_ pagina: Int, _ p: CGPoint) {
        switch funcion {
        case .censurar: censura.quitar(pagina, p)
        case .formularios:
            guard herramienta == .quitar, let hoja = doc?.page(at: pagina), let a = hoja.annotation(at: p), a.type == "Widget" else { return }
            hoja.removeAnnotation(a)
        case .editarTexto: tocarTexto(pagina, p)
        default: break
        }
    }

    private func tocarTexto(_ pagina: Int, _ p: CGPoint) {
        guard let url else { return }
        if edicion.herramienta == .texto {
            guard !edicion.escrito.isEmpty else { return edicion.nota = tr("Escribe primero el texto que quieres agregar.") }
            edicion.hechos.append(.agregado(.init(pagina: pagina, punto: p, texto: edicion.escrito, tamano: edicion.tamano, color: EdicionEnCurso.numeros(edicion.color))))
            return actualizar()
        }
        guard edicion.herramienta == .cambiar else { return }
        Task {
            if renglones[pagina] == nil { renglones[pagina] = (try? await Task.detached { try EditarTexto.renglones(url, pagina: pagina) }.value) ?? [] }
            // El renglón más cercano al clic, para que no haya que apuntar con precisión.
            let cerca = renglones[pagina]!.filter { $0.caja.insetBy(dx: -4, dy: -3).contains(p) }.min { abs($0.caja.midY - p.y) < abs($1.caja.midY - p.y) }
            guard let r = cerca else {
                edicion.elegido = nil
                return edicion.nota = renglones[pagina]!.isEmpty ? tr("Esta página no tiene texto que se pueda editar. Puede ser un escaneado.") : ""
            }
            edicion.escrito = edicion.cambios.first { $0.pagina == pagina && $0.renglon.id == r.id }?.nuevo ?? r.texto
            (edicion.elegido, edicion.nota) = ((pagina, r), "")
        }
    }

    /// Convierte en campos los espacios para llenar que encuentre.
    private func detectarCampos() {
        guard let url, let doc else { return }
        Task {
            let h = (try? await Task.detached { try Formularios.detectar(url) }.value) ?? []
            let puestos = Formularios.campos(doc)
            var n = 0
            for x in h where !puestos.contains(where: { $0.page == doc.page(at: x.pagina) && $0.bounds.intersects(x.zona) }) {
                Formularios.agregar(x.tipo, a: doc, pagina: x.pagina, zona: x.zona, nombre: x.nombre)
                n += 1
            }
            notaCampos = n == 0 ? tr("No se encontraron espacios para llenar.") : tr("Campos nuevos: \(n). Revisa las páginas. Los que sobren se quitan con Quitar campo.")
        }
    }

    /// Vuelve a mostrar el PDF con los cambios hechos hasta ahora.
    private func actualizar() {
        guard let url else { return }
        let (c, a, f) = (edicion.cambios, edicion.agregados, edicion.figuras)
        Task {
            do {
                let (datos, avisos) = try await Task.detached { try EditarTexto.editar(url, c, a, f) }.value
                doc = PDFDocument(data: datos)
                edicion.nota = avisos.joined(separator: " ")
            } catch {
                edicion.nota = error.localizedDescription
                if !edicion.hechos.isEmpty { edicion.hechos.removeLast() }
            }
        }
    }

    private func correr() {
        guard let url, let doc else { return }
        let destino = modelo.destino, t = modelo.trabajo, porPagina = Dictionary(grouping: censura.zonas, by: \.pagina).mapValues { $0.map(\.rect) }
        switch funcion {
        case .censurar: t.correr { _ in try Censurar.aplicar(url, porPagina, en: destino) }
        case .editarTexto:
            let (c, a, f) = (edicion.cambios, edicion.agregados, edicion.figuras)
            t.correr { _ in try EditarTexto.aplicar(url, c, a, f, en: destino) }
        case .formularios: t.correrAqui { try Formularios.guardar(doc, origen: url, aplanar: aplanar, en: destino) }
        case .recortar:
            let m = zonas[0], solo = alcance == .estaPagina, urls = alcance == .todosLosPdf ? modelo.utiles : [url]
            t.correr { try await Ejecutor.recortar(urls, marca: m.rect, en: m.pagina, de: url, soloEsa: solo, carpeta: destino, $0) }
        case .firmar:
            let m = zonas[0], r = rubrica
            t.correr { _ in
                let cert = try r.certificado.map { try Firmar.certificado($0, clave: r.clave) }
                return try Firmar.firmar(url, pagina: m.pagina, zona: m.rect, r.valor, certificado: cert, en: destino)
            }
        default: break
        }
    }
}

struct RubricaElegida: Sendable {
    enum Clase: Hashable { case dibujar, escribir, imagen }
    var clase = Clase.dibujar
    var trazos: [[CGPoint]] = []
    var nombre = ""
    var imagen: URL?
    var certificado: URL?
    var clave = ""

    var lista: Bool {
        switch clase {
        case .dibujar: !trazos.isEmpty
        case .escribir: !nombre.isEmpty
        case .imagen: imagen != nil
        }
    }

    var valor: Rubrica {
        switch clase {
        case .dibujar: .trazos(trazos, proporcion: 280.0 / 120)
        case .escribir: .nombre(nombre)
        case .imagen: .imagen(imagen!)
        }
    }
}

struct PanelFirma: View {
    @Binding var r: RubricaElegida

    var body: some View {
        Campo(nombre: tr("Firma")) {
            Picker("", selection: $r.clase) {
                Text("Dibujar").tag(RubricaElegida.Clase.dibujar)
                Text("Escribir").tag(RubricaElegida.Clase.escribir)
                Text("Imagen").tag(RubricaElegida.Clase.imagen)
            }
            .pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
        }
        switch r.clase {
        case .dibujar:
            LienzoFirma(trazos: $r.trazos)
            .frame(width: 280, height: 120)
            .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(Estilo.linea))
            .accessibilityLabel("Espacio para dibujar la firma")
            Button("Borrar el dibujo") { r.trazos = [] }.buttonStyle(BotonSimple()).disabled(r.trazos.isEmpty)
        case .escribir: TextField("Tu nombre", text: $r.nombre)
        case .imagen: elegir(tr("Escoger imagen…"), r.imagen, [.image]) { r.imagen = $0 }
        }
        Campo(nombre: tr("Certificado digital, opcional"), ayuda: tr("Un archivo .p12 o .pfx. Con él, quien reciba el PDF puede comprobar que no cambió después de la firma.")) {
            elegir(tr("Escoger certificado…"), r.certificado, [.pkcs12]) { r.certificado = $0 }
        }
        if r.certificado != nil {
            Campo(nombre: tr("Contraseña del certificado")) { SecureField("", text: $r.clave) }
            Button("Firmar sin certificado") { (r.certificado, r.clave) = (nil, "") }.buttonStyle(BotonSimple())
        }
    }

    private func elegir(_ nombre: String, _ actual: URL?, _ tipos: [UTType], _ usar: @escaping (URL?) -> Void) -> some View {
        HStack {
            Button(nombre) {
                let p = NSOpenPanel()
                p.allowedContentTypes = tipos
                if p.runModal() == .OK { usar(p.url) }
            }
            .buttonStyle(BotonSimple())
            Text(actual?.lastPathComponent ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(Estilo.suave)
        }
    }
}

/// El recuadro donde se dibuja la firma. Recibe el ratón directamente para no perder ningún punto del trazo.
private struct LienzoFirma: NSViewRepresentable {
    /// Cada trazo con sus puntos, de 0 a 1 desde abajo a la izquierda.
    @Binding var trazos: [[CGPoint]]

    func makeNSView(context: Context) -> Vista { Vista() }

    func updateNSView(_ v: Vista, context: Context) {
        v.alTerminar = { trazos.append($0) }
        v.trazos = trazos
    }

    final class Vista: NSView {
        var trazos: [[CGPoint]] = [] { didSet { needsDisplay = true } }
        var alTerminar: ([CGPoint]) -> Void = { _ in }
        private var actual: [CGPoint] = [] { didSet { needsDisplay = true } }

        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

        private func punto(_ e: NSEvent) -> CGPoint {
            let p = convert(e.locationInWindow, from: nil)
            return CGPoint(x: min(1, max(0, p.x / bounds.width)), y: min(1, max(0, p.y / bounds.height)))
        }
        override func mouseDown(with e: NSEvent) { actual = [punto(e)] }
        override func mouseDragged(with e: NSEvent) { actual.append(punto(e)) }
        override func mouseUp(with e: NSEvent) {
            let hecho = actual
            actual = []
            if !hecho.isEmpty { alTerminar(hecho) }
        }

        override func draw(_ sucio: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let marco = CGPath(roundedRect: bounds, cornerWidth: Estilo.radio, cornerHeight: Estilo.radio, transform: nil)
            ctx.addPath(marco)
            ctx.setFillColor(.white)
            ctx.fillPath()
            ctx.setStrokeColor(CGColor(srgbRed: 0.05, green: 0.1, blue: 0.3, alpha: 1))
            ctx.setLineWidth(2.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for t in trazos + [actual] { ctx.addPath(Figura.camino(t.map { CGPoint(x: $0.x * bounds.width, y: $0.y * bounds.height) })) }
            ctx.strokePath()
        }
    }
}
