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

    // Censurar y recortar
    @State private var zonas: [Marca] = []
    @State private var buscado = ""
    @State private var notaBusqueda = ""
    @State private var soloEstaPagina = false
    // Editar texto
    @State private var renglones: [Int: [Renglon]] = [:]
    @State private var elegido: (pagina: Int, renglon: Renglon)?
    @State private var escrito = ""
    @State private var cambios: [EditarTexto.Cambio] = []
    @State private var agregados: [EditarTexto.Agregado] = []
    @State private var agregando = false
    @State private var tamanoNuevo = 12.0
    @State private var nota = ""
    @FocusState private var escribiendo: Bool
    // Firmar
    @State private var rubrica = RubricaElegida()
    // Formularios
    @State private var herramienta = Herramienta.llenar
    @State private var aplanar = false

    enum Herramienta: Hashable { case llenar, campo(Formularios.Tipo) }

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
                        LienzoPDF(documento: doc, marcas: marcas, modo: modo, alMarcar: marcar, alTocar: tocar)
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
        .onChange(of: modelo.utiles, initial: true) { if url == nil || !modelo.utiles.contains(url!) { url = modelo.utiles.first } }
        .onChange(of: url, initial: true) { abrir() }
    }

    private func abrir() {
        (zonas, renglones, elegido, cambios, agregados, nota, notaBusqueda, falla, doc) = ([], [:], nil, [], [], "", "", nil, nil)
        guard let url else { return }
        do { doc = try Archivos.abrir(url) } catch { falla = error.localizedDescription }
    }

    private var modo: LienzoPDF.Modo {
        switch funcion {
        case .editarTexto: .punto
        case .formularios: herramienta == .llenar ? .leer : .zona
        default: .zona
        }
    }

    private var marcas: [Marca] {
        guard funcion == .editarTexto else { return zonas }
        return (elegido.map { [Marca(pagina: $0.pagina, rect: $0.renglon.caja.insetBy(dx: -2, dy: -1), clase: .renglon)] } ?? [])
            + cambios.map { Marca(pagina: $0.pagina, rect: $0.renglon.caja.insetBy(dx: -2, dy: -1), clase: .cambio) }
    }

    private var listo: Bool {
        guard doc != nil else { return false }
        return switch funcion {
        case .editarTexto: !cambios.isEmpty || !agregados.isEmpty
        case .firmar: !zonas.isEmpty && rubrica.lista
        case .formularios: true
        default: !zonas.isEmpty
        }
    }

    // MARK: Panel de cada función

    @ViewBuilder private var panel: some View {
        switch funcion {
        case .censurar: censurar
        case .recortar:
            Toggle("Recortar solo la página marcada", isOn: $soloEstaPagina)
            Text("Lo recortado deja de verse, pero sigue en el archivo. Para borrar información usa Censurar.").font(.letra(12)).foregroundStyle(Estilo.suave)
        case .editarTexto: editar
        case .firmar:
            PanelFirma(r: $rubrica)
            Text(zonas.isEmpty ? "Arrastra en la página el espacio donde va la firma." : "La firma va en la página \(zonas[0].pagina + 1). Arrastra otra vez para cambiarla de sitio.").foregroundStyle(Estilo.suave)
        case .formularios: formulario
        default: EmptyView()
        }
    }

    @ViewBuilder private var censurar: some View {
        Campo(nombre: tr("Marcar un texto en todo el documento"), ayuda: notaBusqueda) {
            HStack {
                TextField("Nombre, número o frase", text: $buscado).onSubmit(buscar)
                Button("Marcar", action: buscar).buttonStyle(BotonSimple()).disabled(buscado.isEmpty)
            }
        }
        Text("También puedes arrastrar sobre la página para marcar una zona.").foregroundStyle(Estilo.suave)
        HStack {
            Text(zonas.isEmpty ? "Sin zonas marcadas" : zonas.count == 1 ? "1 zona marcada" : "\(zonas.count) zonas marcadas").monospacedDigit()
            Spacer()
            Button("Quitar la última") { zonas.removeLast() }.buttonStyle(BotonSimple()).disabled(zonas.isEmpty).keyboardShortcut("z")
        }
        Text("La copia pierde también los metadatos, los adjuntos y las etiquetas de accesibilidad, porque pueden repetir lo censurado.").font(.letra(12)).foregroundStyle(Estilo.suave)
    }

    @ViewBuilder private var editar: some View {
        Toggle("Agregar un texto nuevo", isOn: $agregando).onChange(of: agregando) { elegido = nil }
        if agregando {
            Campo(nombre: tr("Texto")) { TextField("Escribe y después haz clic en la página", text: $escrito, axis: .vertical).lineLimit(3...6) }
            Campo(nombre: tr("Tamaño")) {
                HStack { TextField("", value: $tamanoNuevo, format: .number).frame(width: 60); Text("puntos").foregroundStyle(Estilo.suave) }
            }
        } else if elegido != nil {
            Campo(nombre: tr("Texto del renglón")) { TextField("", text: $escrito, axis: .vertical).lineLimit(2...6).focused($escribiendo).onSubmit(cambiar) }
            HStack {
                Button("Cambiar", action: cambiar).buttonStyle(BotonSimple())
                Button("Borrar renglón") {
                    escrito = ""
                    cambiar()
                }
                .buttonStyle(BotonSimple())
            }
        }
        HStack {
            Text(cambios.isEmpty && agregados.isEmpty ? "Sin cambios" : cambios.count + agregados.count == 1 ? "1 cambio" : "\(cambios.count + agregados.count) cambios").monospacedDigit()
            Spacer()
            Button("Deshacer el último") {
                if agregados.isEmpty { cambios.removeLast() } else { agregados.removeLast() }
                actualizar()
            }
            .buttonStyle(BotonSimple()).disabled(cambios.isEmpty && agregados.isEmpty)
        }
        Text(nota).font(.letra(12)).foregroundStyle(Estilo.suave)
    }

    @ViewBuilder private var formulario: some View {
        Campo(nombre: tr("Herramienta"), ayuda: herramienta == .llenar ? tr("Haz clic en un campo para escribir.") : tr("Arrastra en la página el espacio del campo.")) {
            Picker("", selection: $herramienta) {
                Text("Llenar").tag(Herramienta.llenar)
                Text("Agregar campo de texto").tag(Herramienta.campo(.texto))
                Text("Agregar casilla").tag(Herramienta.campo(.casilla))
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        Toggle("Dejar los campos fijos al guardar", isOn: $aplanar)
        Text("Fijos quiere decir que lo escrito pasa a ser parte de la página y ya no se puede cambiar.").font(.letra(12)).foregroundStyle(Estilo.suave)
    }

    // MARK: Acciones

    private func marcar(_ pagina: Int, _ r: CGRect) {
        switch funcion {
        case .censurar: zonas.append(Marca(pagina: pagina, rect: r, clase: .censura))
        case .formularios:
            if case .campo(let tipo) = herramienta, let doc { Formularios.agregar(tipo, a: doc, pagina: pagina, zona: r) }
        default: zonas = [Marca(pagina: pagina, rect: r, clase: .zona)]
        }
    }

    private func buscar() {
        guard let doc else { return }
        let r = Censurar.buscar(buscado, en: doc)
        let nuevas = r.sorted { $0.key < $1.key }.flatMap { i, rects in rects.map { Marca(pagina: i, rect: $0, clase: .censura) } }.filter { !zonas.contains($0) }
        zonas += nuevas
        notaBusqueda = nuevas.isEmpty ? (r.isEmpty ? tr("No aparece en el texto. Si es un escaneado, márcalo a mano.") : tr("Ya estaba marcado.")) : tr("Zonas nuevas: \(nuevas.count). Páginas donde aparece: \(r.count).")
    }

    private func tocar(_ pagina: Int, _ p: CGPoint) {
        guard let url else { return }
        if agregando {
            guard !escrito.isEmpty else { return nota = tr("Escribe primero el texto que quieres agregar.") }
            agregados.append(.init(pagina: pagina, punto: p, texto: escrito, tamano: tamanoNuevo))
            return actualizar()
        }
        Task {
            if renglones[pagina] == nil { renglones[pagina] = (try? await Task.detached { try EditarTexto.renglones(url, pagina: pagina) }.value) ?? [] }
            // El renglón más cercano al clic, para que no haya que apuntar con precisión.
            let cerca = renglones[pagina]!.filter { $0.caja.insetBy(dx: -4, dy: -3).contains(p) }.min { abs($0.caja.midY - p.y) < abs($1.caja.midY - p.y) }
            guard let r = cerca else {
                elegido = nil
                return nota = renglones[pagina]!.isEmpty ? tr("Esta página no tiene texto que se pueda editar. Puede ser un escaneado.") : ""
            }
            elegido = (pagina, r)
            escrito = cambios.first { $0.pagina == pagina && $0.renglon.id == r.id }?.nuevo ?? r.texto
            nota = ""
            escribiendo = true
        }
    }

    private func cambiar() {
        guard let (pagina, r) = elegido else { return }
        cambios.removeAll { $0.pagina == pagina && $0.renglon.id == r.id }
        if escrito != r.texto { cambios.append(.init(pagina: pagina, renglon: r, nuevo: escrito)) }
        elegido = nil
        actualizar()
    }

    /// Vuelve a mostrar el PDF con los cambios hechos hasta ahora.
    private func actualizar() {
        guard let url else { return }
        let (c, a) = (cambios, agregados)
        Task {
            do {
                let (datos, avisos) = try await Task.detached { try EditarTexto.editar(url, c, a) }.value
                doc = PDFDocument(data: datos)
                nota = avisos.joined(separator: " ")
            } catch {
                nota = error.localizedDescription
                if !cambios.isEmpty { cambios.removeLast() }
            }
        }
    }

    private func correr() {
        guard let url, let doc else { return }
        let destino = modelo.destino, t = modelo.trabajo, porPagina = Dictionary(grouping: zonas, by: \.pagina).mapValues { $0.map(\.rect) }
        switch funcion {
        case .censurar: t.correr { _ in try Censurar.aplicar(url, porPagina, en: destino) }
        case .editarTexto:
            let (c, a) = (cambios, agregados)
            t.correr { _ in try EditarTexto.aplicar(url, c, a, en: destino) }
        case .formularios: t.correrAqui { try Formularios.guardar(doc, origen: url, aplanar: aplanar, en: destino) }
        case .recortar:
            let m = zonas[0], solo = soloEstaPagina
            t.correr { _ in try Paginas.recortar(url, marca: m.rect, en: m.pagina, soloEsa: solo, carpeta: destino) }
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
    @State private var enTrazo = false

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
            Canvas { ctx, t in
                for trazo in r.trazos {
                    var p = Path()
                    p.addLines(trazo.map { CGPoint(x: $0.x * t.width, y: (1 - $0.y) * t.height) })
                    ctx.stroke(p, with: .color(Color(red: 0.05, green: 0.1, blue: 0.3)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: 280, height: 120)
            .background(Color.white, in: RoundedRectangle(cornerRadius: Estilo.radio))
            .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(Estilo.linea))
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let p = CGPoint(x: min(1, max(0, g.location.x / 280)), y: min(1, max(0, 1 - g.location.y / 120)))
                if enTrazo { r.trazos[r.trazos.count - 1].append(p) } else { r.trazos.append([p]) }
                enTrazo = true
            }.onEnded { _ in enTrazo = false })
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
