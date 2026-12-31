import Nucleo
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Escoge con cuál archivo de la lista se trabaja, cuando la función es de uno a la vez.
struct SelectorArchivo: View {
    @Binding var url: URL?
    /// Los que la persona ya revisó, si la función lo pide.
    var revisados: Set<URL> = []
    @Environment(Modelo.self) private var modelo

    var body: some View {
        HStack(spacing: 8) {
            Picker("Archivo", selection: $url) {
                ForEach(modelo.utiles, id: \.self) { u in
                    let n = corto(u.lastPathComponent)
                    Text(revisados.contains(u) ? tr("\(n), revisado") : n).tag(Optional(u))
                }
            }
            // Con el mismo ancho para todos los nombres, el panel no se mueve al cambiar de archivo.
            .labelsHidden().frame(width: 178, alignment: .leading)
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
    /// Nulo mientras se lee.
    @State private var doc: PDFDocument?
    /// El de antes, que se sigue viendo un momento mientras se lee otro, para que la página no parpadee.
    @State private var anterior: PDFDocument?
    @State private var falla: String?

    // La zona para firmar o recortar
    @State private var zonas: [Marca] = []
    @State private var alcance = Alcance.estePdf
    @State private var censura = CensuraPorArchivo()
    @State private var edicion = EdicionEnCurso()
    @State private var renglones: [Int: [Renglon]] = [:]
    @State private var irA: Int?
    // Firmar
    @State private var rubrica = RubricaElegida()
    /// En los demás PDF, si la firma va en la última página. Sin escoger, depende de dónde se marcó.
    @State private var enLaUltima: Bool?
    /// El PDF con la firma puesta, para verla antes de guardar.
    @State private var firmado: PDFDocument?
    // Formularios
    @State private var herramienta = Herramienta.llenar
    @State private var aplanar = false
    @State private var notaCampos = ""
    @State private var lista: ListaElegida?

    /// Hasta dónde llega el recorte o la firma que se marcó.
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
                    if let hoja = firmado ?? doc ?? anterior {
                        LienzoPDF(documento: hoja, marcas: doc == nil ? [] : marcas, modo: modo, irA: irA, alMarcar: marcar, alTocar: tocar, alTrazar: trazar)
                            .allowsHitTesting(doc != nil)
                    } else if let falla {
                        Text(falla).foregroundStyle(Estilo.error).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Espera(leyendo: url).id(url)
                    }
                    Rectangle().fill(Estilo.linea).frame(width: 1)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Encabezado(titulo: funcion.nombre, texto: funcion.explicacion)
                            SelectorArchivo(url: $url, revisados: censura.enTodos ? censura.revisados : [])
                            panel.disabled(doc == nil && anterior == nil && !censura.enTodos)
                        }
                        .textFieldStyle(.roundedBorder)
                        .padding(20)
                    }
                    .frame(width: 320)
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            BarraAccion(verbo: verbo, activo: listo, accion: correr)
        }
        .onChange(of: modelo.utiles, initial: true) {
            if url == nil || !modelo.utiles.contains(url!) { url = modelo.utiles.first }
            if modelo.utiles.count < 2 { (alcance, censura.enTodos) = (alcance == .todosLosPdf ? .estePdf : alcance, false) }
        }
        .onChange(of: url, initial: true) { olvidar() }
        .task(id: url) { await abrir() }
        .task(id: Firma(url: url, zona: zonas.first, rubrica: rubrica)) { await ponerFirma() }
    }

    private struct Firma: Equatable { var url: URL?, zona: Marca?, rubrica: RubricaElegida }

    /// Pone la firma en una copia temporal, sin el certificado, y muestra esa copia.
    private func ponerFirma() async {
        guard funcion == .firmar else { return }
        guard let url, let m = zonas.first, rubrica.lista else { return firmado = nil }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let r = rubrica.valor
        let datos = await Task.detached { try? Firmar.muestra(url, pagina: m.pagina, zona: m.rect, r) }.value
        if !Task.isCancelled { firmado = datos.flatMap(PDFDocument.init(data:)) }
    }

    /// Borra lo que se había marcado en el archivo de antes.
    private func olvidar() {
        (zonas, renglones, notaCampos, irA, falla, firmado, lista, enLaUltima) = ([], [:], "", nil, nil, nil, nil, nil)
        (edicion.hechos, edicion.elegido, edicion.nota) = ([], nil, "")
        (anterior, doc) = (doc ?? anterior, nil)
    }

    private func abrir() async {
        guard let url else { return anterior = nil }
        let tarda = Task { if (try? await Task.sleep(for: .milliseconds(400))) != nil, self.url == url { anterior = nil } }
        defer { tarda.cancel() }
        do {
            let d = try await abrirAparte(url)
            // Mientras se leía, la persona pudo escoger otro.
            if !Task.isCancelled, self.url == url { (doc, anterior) = (d, nil) }
        } catch {
            if !Task.isCancelled, self.url == url { (falla, anterior) = (error.localizedDescription, nil) }
        }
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
        case .censurar: censura[url].zonas
        case .editarTexto: edicion.elegido.map { [Marca(pagina: $0.pagina, rect: $0.renglon.caja.insetBy(dx: -2, dy: -1), clase: .renglon)] } ?? []
        case .recortar: zonas + zonas.flatMap(fuera)
        default: zonas
        }
    }

    /// Lo que el recorte quita de la página: las cuatro franjas alrededor de lo marcado.
    private func fuera(_ m: Marca) -> [Marca] {
        guard let c = doc?.page(at: m.pagina)?.bounds(for: .cropBox) else { return [] }
        let r = m.rect
        return [CGRect(x: c.minX, y: r.maxY, width: c.width, height: c.maxY - r.maxY), CGRect(x: c.minX, y: c.minY, width: c.width, height: r.minY - c.minY),
                CGRect(x: c.minX, y: r.minY, width: r.minX - c.minX, height: r.height), CGRect(x: r.maxX, y: r.minY, width: c.maxX - r.maxX, height: r.height)]
            .filter { $0.width > 0.5 && $0.height > 0.5 }.map { Marca(pagina: m.pagina, rect: $0, clase: .fuera) }
    }

    private var listo: Bool {
        guard doc != nil else { return false }
        return switch funcion {
        case .editarTexto: !edicion.hechos.isEmpty
        case .censurar: censura.enTodos ? !porCensurar.isEmpty : !censura[url].zonas.isEmpty
        case .firmar: !zonas.isEmpty && rubrica.lista
        case .formularios: lista.map { !$0.mapa.isEmpty } ?? true
        default: !zonas.isEmpty
        }
    }

    private var verbo: String {
        if let lista { return tr("Crear \(lista.renglones) PDF") }
        if funcion == .censurar, censura.enTodos, !porCensurar.isEmpty { return tr("Censurar \(porCensurar.count) PDF") }
        if funcion == .firmar, alcance == .todosLosPdf { return tr("Firmar \(modelo.utiles.count) PDF") }
        return funcion.verbo
    }

    /// Los archivos ya revisados que tienen algo marcado.
    private var porCensurar: [URL] { modelo.utiles.filter { censura.revisados.contains($0) && !censura[$0].zonas.isEmpty } }

    // MARK: Panel de cada función

    @ViewBuilder private var panel: some View {
        switch funcion {
        case .censurar: PanelCensurar(t: $censura, url: $url, doc: doc ?? anterior, urls: modelo.utiles) { irA = $0 }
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
            if modelo.utiles.count > 1 { cualesSeFirman }
            Text(zonas.isEmpty ? "Arrastra en la página el espacio donde va la firma." : "La firma va en la página \(zonas[0].pagina + 1). Arrastra otra vez para cambiarla de sitio.").foregroundStyle(Estilo.suave)
        case .formularios: formulario
        default: EmptyView()
        }
    }

    @ViewBuilder private var cualesSeFirman: some View {
        let n = modelo.utiles.count
        Campo(nombre: tr("Qué se firma"), ayuda: alcance == .todosLosPdf ? tr("En los demás la firma queda en el mismo sitio, según el tamaño de la página.") : nil) {
            Picker("", selection: $alcance) {
                Text("Solo este PDF").tag(Alcance.estePdf)
                Text("Los \(n) PDF de la lista").tag(Alcance.todosLosPdf)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        if alcance == .todosLosPdf, let m = zonas.first {
            Campo(nombre: tr("En qué página")) {
                Picker("", selection: Binding { firmaAlFinal } set: { enLaUltima = $0 }) {
                    Text("La última de cada PDF").tag(true)
                    Text("La página \(m.pagina + 1) de cada PDF").tag(false)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
        }
    }

    private var firmaAlFinal: Bool { enLaUltima ?? (zonas.first?.pagina == (doc?.pageCount ?? 0) - 1) }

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
        if let d = doc ?? anterior { LlenarLista(lista: $lista, doc: d) }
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
        case .censurar: censura[url].aMano.append(Marca(pagina: pagina, rect: r, clase: .censura))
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
            guard case .campo(let tipo) = herramienta, let doc else { return }
            Formularios.agregar(tipo, a: doc, pagina: pagina, zona: r)
            lista?.ajustar(a: doc)
        default: zonas = [Marca(pagina: pagina, rect: r, clase: .zona)]
        }
    }

    private func trazar(_ pagina: Int, _ puntos: [CGPoint]) {
        edicion.poner(pagina, .trazo(puntos))
        actualizar()
    }

    private func tocar(_ pagina: Int, _ p: CGPoint) {
        switch funcion {
        case .censurar: censura[url].quitar(pagina, p)
        case .formularios:
            guard herramienta == .quitar, let doc, let hoja = doc.page(at: pagina), let a = hoja.annotation(at: p), a.type == "Widget" else { return }
            hoja.removeAnnotation(a)
            lista?.ajustar(a: doc)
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
            let leidos = if let ya = renglones[pagina] { ya } else { (try? await Task.detached { try EditarTexto.renglones(url, pagina: pagina) }.value) ?? [] }
            guard self.url == url else { return }
            renglones[pagina] = leidos
            // El renglón más cercano al clic, para que no haya que apuntar con precisión.
            let cerca = leidos.filter { $0.caja.insetBy(dx: -4, dy: -3).contains(p) }.min { abs($0.caja.midY - p.y) < abs($1.caja.midY - p.y) }
            guard let r = cerca else {
                edicion.elegido = nil
                return edicion.nota = leidos.isEmpty ? tr("Esta página no tiene texto que se pueda editar. Puede ser un escaneado.") : ""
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
            guard self.url == url else { return }
            let puestos = Formularios.campos(doc)
            var n = 0
            for x in h where !puestos.contains(where: { $0.page == doc.page(at: x.pagina) && $0.bounds.intersects(x.zona) }) {
                Formularios.agregar(x.tipo, a: doc, pagina: x.pagina, zona: x.zona, nombre: x.nombre)
                n += 1
            }
            lista?.ajustar(a: doc)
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
                guard self.url == url else { return }
                doc = PDFDocument(data: datos)
                edicion.nota = avisos.joined(separator: " ")
            } catch {
                guard self.url == url else { return }
                edicion.nota = error.localizedDescription
                if !edicion.hechos.isEmpty { edicion.hechos.removeLast() }
            }
        }
    }

    private func correr() {
        guard let url, let doc else { return }
        let destino = modelo.destino, t = modelo.trabajo
        switch funcion {
        case .censurar:
            let todas = (censura.enTodos ? porCensurar : [url]).map { (url: $0, zonas: censura[$0].porPagina) }
            let faltan = censura.enTodos ? modelo.utiles.filter { !censura.revisados.contains($0) } : []
            t.correr { try await Ejecutor.censurar(todas, sinRevisar: faltan, en: destino, $0) }
        case .editarTexto:
            let (c, a, f) = (edicion.cambios, edicion.agregados, edicion.figuras)
            t.correr { _ in try EditarTexto.aplicar(url, c, a, f, en: destino) }
        case .formularios where lista != nil:
            guard let l = lista, let plantilla = doc.dataRepresentation() else { return }
            let fijos = aplanar
            t.correr { try LlenarConLista.crear(plantilla, l.tabla, l.mapa, nombre: l.nombre, aplanar: fijos, origen: url, en: destino, $0) }
        case .formularios: t.correrAqui { try Formularios.guardar(doc, origen: url, aplanar: aplanar, en: destino) }
        case .recortar:
            let m = zonas[0], solo = alcance == .estaPagina, urls = alcance == .todosLosPdf ? modelo.utiles : [url]
            t.correr { try await Ejecutor.recortar(urls, marca: m.rect, en: m.pagina, de: url, soloEsa: solo, carpeta: destino, $0) }
        case .firmar:
            let m = zonas[0], r = rubrica, todos = alcance == .todosLosPdf, urls = todos ? modelo.utiles : [url], alFinal = todos && firmaAlFinal
            t.correr {
                let cert = try r.certificado.map { try Firmar.certificado($0, clave: r.clave) }
                guard todos else { return try Firmar.firmar(url, pagina: m.pagina, zona: m.rect, r.valor, certificado: cert, en: destino) }
                return try await Ejecutor.firmar(urls, zona: m.rect, en: m.pagina, de: url, enLaUltima: alFinal, r.valor, certificado: cert, carpeta: destino, $0)
            }
        default: break
        }
    }
}

/// Una lista de Excel o CSV y a qué campo del formulario va cada columna.
struct ListaElegida {
    let url: URL
    let tabla: [[String]]
    var campos: [LlenarConLista.Campo]
    var mapa: [String: Int]
    /// La columna que va en el nombre de cada archivo, o nil para numerarlos.
    var nombre: Int? = 0

    var columnas: [String] { tabla[0] }
    var renglones: Int { tabla.count - 1 }

    init(_ url: URL, _ tabla: [[String]], _ doc: PDFDocument) {
        (self.url, self.tabla, campos) = (url, tabla, LlenarConLista.campos(doc))
        mapa = LlenarConLista.emparejar(campos, tabla[0])
    }

    /// Los campos pueden cambiar después de escoger la lista. Lo que la persona ya escogió se conserva.
    mutating func ajustar(a doc: PDFDocument) {
        let antes = Set(campos.map(\.nombre)), nuevos = LlenarConLista.campos(doc), quedan = Set(nuevos.map(\.nombre))
        mapa = mapa.filter { quedan.contains($0.key) }.merging(LlenarConLista.emparejar(nuevos.filter { !antes.contains($0.nombre) }, columnas)) { a, _ in a }
        campos = nuevos
    }
}

private struct LlenarLista: View {
    @Binding var lista: ListaElegida?
    let doc: PDFDocument
    @State private var falla: String?

    var body: some View {
        Campo(nombre: tr("Llenar con una lista"), ayuda: falla == nil ? (lista == nil ? tr("Un Excel o CSV con los nombres de las columnas en el primer renglón. Sale un PDF por cada uno de los demás renglones.") : resumen) : nil) {
            HStack {
                Button(lista == nil ? "Escoger lista…" : "Cambiar…", action: escoger).buttonStyle(BotonSimple())
                if let lista {
                    Text(lista.url.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(Estilo.suave)
                    Spacer(minLength: 0)
                    Button("Quitar") { self.lista = nil }.buttonStyle(BotonSimple())
                }
            }
            if let falla { Text(falla).font(.letra(11.5)).foregroundStyle(Estilo.error).fixedSize(horizontal: false, vertical: true) }
        }
        #if DEBUG
        .task { if let l = ProcessInfo.processInfo.environment["LISTA"] { await leer(URL(fileURLWithPath: l)) } }
        #endif
        if let lista, !lista.campos.isEmpty {
            Campo(nombre: tr("Qué columna va en cada campo")) {
                VStack(spacing: 6) {
                    ForEach(lista.campos) { c in
                        columna(c.rotulo, tr("Sin llenar"), Binding { self.lista?.mapa[c.nombre] } set: { self.lista?.mapa[c.nombre] = $0 }).help(c.nombre)
                    }
                }
            }
            Campo(nombre: tr("Nombre de cada archivo")) {
                columna(tr("Termina en"), tr("El número del renglón"), Binding { self.lista?.nombre } set: { self.lista?.nombre = $0 })
            }
        }
    }

    private func columna(_ rotulo: String, _ ninguna: String, _ v: Binding<Int?>) -> some View {
        HStack(spacing: 8) {
            Text(rotulo).lineLimit(1).truncationMode(.middle).frame(width: 116, alignment: .leading)
            Picker(rotulo, selection: v) {
                Text(ninguna).tag(Int?.none)
                ForEach(Array((lista?.columnas ?? []).enumerated()), id: \.offset) { i, n in Text(n.isEmpty ? tr("Columna \(i + 1)") : n).tag(Optional(i)) }
            }
            .labelsHidden().frame(maxWidth: .infinity)
        }
    }

    private var resumen: String {
        guard let l = lista else { return "" }
        if l.campos.isEmpty { return tr("Este PDF no tiene campos. Usa primero Detectar campos o agrégalos en la página.") }
        return tr("La lista tiene \(l.renglones) renglones. Una celda vacía deja el campo como está en el formulario.")
    }

    private func escoger() {
        guard let u = escogerTabla(tr("Un Excel o CSV con los nombres de las columnas en el primer renglón.")) else { return }
        Task { await leer(u) }
    }

    private func leer(_ u: URL) async {
        do {
            let t = try await Tabla.leer(u)
            guard t.count > 1 else { throw ErrorPDF(texto: tr("La lista solo tiene un renglón. El primero lleva los nombres de las columnas y los demás, los datos.")) }
            (falla, lista) = (nil, ListaElegida(u, t, doc))
        } catch { falla = error.localizedDescription }
    }
}

struct RubricaElegida: Equatable, Sendable {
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
