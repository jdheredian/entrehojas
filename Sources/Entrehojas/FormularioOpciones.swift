import Nucleo
import SwiftUI
import Translation
import UniformTypeIdentifiers

/// Lo que se puede escoger en cada función. También se usa en los pasos de un flujo.
struct FormularioOpciones: View {
    let funcion: Funcion
    @Binding var o: Opciones
    var enFlujo = false
    @Environment(Modelo.self) private var modelo

    static func tiene(_ f: Funcion, enFlujo: Bool = false) -> Bool {
        ![.reparar, .pdfAMarkdown].contains(f) && !(enFlujo && f == .unir)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch funcion {
            case .unir: unir
            case .dividir: dividir
            case .girar: girar
            case .quitarPaginas: cuales($o.quitarCuales, [.escritas, .primera, .ultima, .blancas])
            case .recortar: recortar
            case .numerar: numerar
            case .marcaDeAgua: marca
            case .comprimir: comprimir
            case .ocr: ocr
            case .imagenesAPdf: hojas(conImagen: true)
            case .htmlAPdf: hojas(conImagen: false)
            case .officeAPdf: office
            case .pdfAImagenes: imagenes
            case .pdfAPdfA: pdfA
            case .proteger: proteger
            case .cambiarClave: cambiarClave
            case .desbloquear: if !enFlujo { desbloquear }
            case .traducir: SelectorIdiomas(o: $o)
            case .resumir: ModeloResumen(o: $o)
            case .pdfAWord, .pdfAPowerPoint: idioma(tr("Se usa para leer las páginas escaneadas."))
            case .pdfAExcel: idioma(o.idiomaDocumento == .es ? tr("1.322 se lee como mil trescientos veintidós. Si otras cifras del documento muestran otro formato, se usa el del documento.") : tr("1.322 se lee como uno y 322 milésimas. Si otras cifras del documento muestran otro formato, se usa el del documento."))
            default: EmptyView()
            }
        }
        .textFieldStyle(.roundedBorder)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func numero(_ v: Binding<Double>, _ unidad: String, _ rango: ClosedRange<Double>, paso: Double = 1) -> some View {
        HStack(spacing: 6) {
            TextField("", value: v, format: .number).multilineTextAlignment(.trailing).frame(width: 60)
            Stepper("", value: v, in: rango, step: paso).labelsHidden()
            Text(unidad).foregroundStyle(Estilo.suave)
        }
    }

    private func entero(_ v: Binding<Int>, _ unidad: String, _ rango: ClosedRange<Int>) -> some View {
        numero(Binding { Double(v.wrappedValue) } set: { v.wrappedValue = Int(max(Double(rango.lowerBound), min($0, Double(rango.upperBound)))) }, unidad, Double(rango.lowerBound)...Double(rango.upperBound))
    }

    private var unir: some View {
        let n = Ejecutor.porCarpeta(modelo.utiles).count
        return Campo(nombre: tr("Qué sale"), ayuda: !o.unirPorCarpeta ? nil : n < 2 ? tr("Cada PDF lleva el nombre de su carpeta. Arrastra una carpeta con subcarpetas, o varias a la vez.") : tr("Salen \(n) PDF, cada uno con el nombre de su carpeta.")) {
            Picker("", selection: $o.unirPorCarpeta) {
                Text("Un solo PDF con todos").tag(false)
                Text("Un PDF por cada carpeta").tag(true)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
    }

    private var office: some View {
        Campo(nombre: tr("Hojas de Excel"), ayuda: tr("Una tabla más ancha que la página queda horizontal y se reduce hasta que quepa. Sin marcar, sale partida en varias páginas, como al imprimirla.")) {
            Toggle("Ajustar al ancho de la página", isOn: $o.ajustarAncho)
        }
    }

    @ViewBuilder private var dividir: some View {
        Campo(nombre: tr("Cómo se divide")) {
            Picker("", selection: $o.division) {
                Text("Cada tantas páginas").tag(Opciones.Division.cadaTantas)
                Text("Por rangos").tag(Opciones.Division.rangos)
                Text("Donde aparece un texto").tag(Opciones.Division.texto)
                Text("Por los capítulos del índice").tag(Opciones.Division.indice)
                Text("En cada página en blanco").tag(Opciones.Division.blancas)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        switch o.division {
        case .cadaTantas:
            Campo(nombre: tr("Páginas por archivo")) { entero($o.cadaTantas, o.cadaTantas == 1 ? tr("página") : tr("páginas"), 1...9999) }
        case .rangos:
            Campo(nombre: tr("Rangos"), ayuda: tr("Cada rango queda en un archivo. Por ejemplo, 1-3, 5, 8-10.")) { TextField("1-3, 5, 8-10", text: $o.rangos) }
        case .texto:
            Campo(nombre: tr("Texto con el que empieza cada archivo"), ayuda: tr("Por ejemplo, Factura No. o Empleado: con sus dos puntos. Las páginas seguidas con el mismo número o nombre quedan juntas, y ese dato va en el nombre del archivo.")) {
                TextField("Factura No.", text: $o.textoDivision)
            }
        case .indice:
            Text("Usa el índice que trae el PDF, el que se ve al lado de las páginas. No es la página con la tabla de contenido.").font(.letra(11.5)).foregroundStyle(Estilo.suave)
        case .blancas:
            Text("Sirve cuando se escanean varios documentos seguidos con una hoja en blanco entre ellos. Las hojas en blanco no se guardan.").font(.letra(11.5)).foregroundStyle(Estilo.suave)
        }
    }

    @ViewBuilder private var girar: some View {
        Campo(nombre: tr("Giro")) {
            Picker("", selection: $o.giroPaginas) {
                Text("A la derecha").tag(90)
                Text("A la izquierda").tag(270)
                Text("Media vuelta").tag(180)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        cuales($o.girarCuales, [.todas, .primera, .ultima, .escritas])
    }

    /// Qué páginas de cada archivo se cambian.
    @ViewBuilder private func cuales(_ v: Binding<Opciones.Cuales>, _ opciones: [Opciones.Cuales]) -> some View {
        Campo(nombre: tr("Páginas")) {
            Picker("", selection: v) {
                ForEach(opciones, id: \.self) { c in
                    switch c {
                    case .todas: Text("Todas")
                    case .primera: Text("La primera")
                    case .ultima: Text("La última")
                    case .blancas: Text("Las que están en blanco")
                    case .escritas: Text("Las que escribas")
                    }
                }
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        if v.wrappedValue == .escritas {
            Campo(nombre: tr("Números de página"), ayuda: tr("Por ejemplo, 1-3, 5 o 8- para ir de la 8 a la última. Si un PDF no tiene esas páginas, no se cambia y la lista lo dice.")) {
                TextField("1-3, 5, 8-", text: $o.paginas)
            }
        }
    }

    @ViewBuilder private var recortar: some View {
        ForEach([(tr("Arriba"), $o.margenArriba), (tr("Abajo"), $o.margenAbajo), (tr("Izquierda"), $o.margenIzquierda), (tr("Derecha"), $o.margenDerecha)], id: \.0) { nombre, valor in
            Campo(nombre: nombre) { numero(valor, "mm", 0...300) }
        }
        Text("Lo recortado deja de verse, pero sigue en el archivo. Para borrar información usa Censurar.").font(.letra(11.5)).foregroundStyle(Estilo.suave)
    }

    @ViewBuilder private var numerar: some View {
        Campo(nombre: tr("Qué dice")) {
            Picker("", selection: $o.formatoNumero) {
                Text("1").tag(Opciones.FormatoNumero.solo)
                Text("1 de 10").tag(Opciones.FormatoNumero.deTotal)
                Text("Página 1").tag(Opciones.FormatoNumero.pagina)
                Text("Página 1 de 10").tag(Opciones.FormatoNumero.paginaDeTotal)
            }.labelsHidden()
        }
        Campo(nombre: tr("Dónde")) {
            Picker("", selection: $o.lugar) {
                Text("Arriba a la izquierda").tag(Opciones.Lugar.arribaIzquierda)
                Text("Arriba en el centro").tag(Opciones.Lugar.arribaCentro)
                Text("Arriba a la derecha").tag(Opciones.Lugar.arribaDerecha)
                Text("Abajo a la izquierda").tag(Opciones.Lugar.abajoIzquierda)
                Text("Abajo en el centro").tag(Opciones.Lugar.abajoCentro)
                Text("Abajo a la derecha").tag(Opciones.Lugar.abajoDerecha)
            }.labelsHidden()
        }
        Campo(nombre: tr("Empieza en la página")) { entero($o.desdePagina, "", 1...9999) }
        Campo(nombre: tr("Con el número")) { entero($o.primerNumero, "", 0...99999) }
        Campo(nombre: tr("Tamaño de la letra")) { numero($o.tamanoNumero, tr("puntos"), 5...40) }
    }

    @ViewBuilder private var marca: some View {
        Campo(nombre: tr("Marca")) {
            Picker("", selection: Binding { o.imagenMarca != nil } set: { if $0 { escogerImagen() } else { o.imagenMarca = nil } }) {
                Text("Texto").tag(false)
                Text("Imagen").tag(true)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        if let u = o.imagenMarca {
            HStack {
                Text(u.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(Estilo.suave)
                Button("Cambiar…", action: escogerImagen).buttonStyle(BotonSimple())
            }
        } else {
            TextField("Texto de la marca", text: $o.textoMarca)
        }
        Campo(nombre: tr("Tamaño")) { numero($o.tamanoMarca, tr("puntos"), 8...600, paso: 4) }
        Campo(nombre: tr("Giro")) { numero($o.giroMarca, tr("grados"), -180...180, paso: 5) }
        Campo(nombre: tr("Opacidad, \(Int(o.opacidad * 100)) %")) { Slider(value: $o.opacidad, in: 0.05...1) }
        Toggle("Repetir en toda la página", isOn: $o.mosaico)
        Toggle("Detrás del contenido", isOn: $o.marcaDebajo)
    }

    private func escogerImagen() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        if p.runModal() == .OK { o.imagenMarca = p.url }
    }

    private var comprimir: some View {
        Campo(nombre: tr("Cuánto se reduce")) {
            Picker("", selection: $o.compresion) {
                Text("Poco, 220 puntos por pulgada").tag(Opciones.Compresion.baja)
                Text("Medio, 150 puntos por pulgada").tag(Opciones.Compresion.media)
                Text("Mucho, 96 puntos por pulgada").tag(Opciones.Compresion.alta)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
    }

    private func idioma(_ ayuda: String) -> some View {
        Campo(nombre: tr("Idioma del documento"), ayuda: ayuda) { SelectorIdioma(idioma: $o.idiomaDocumento) }
    }

    @ViewBuilder private var ocr: some View {
        idioma(tr("Lee los dos idiomas, pero prueba primero este."))
        Campo(nombre: tr("Páginas")) {
            Picker("", selection: $o.ocrEnTodas) {
                Text("Solo las que no tienen texto").tag(false)
                Text("Todas").tag(true)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
    }

    @ViewBuilder private func hojas(conImagen: Bool) -> some View {
        Campo(nombre: tr("Tamaño de la hoja")) {
            Picker("", selection: Binding { !conImagen && o.hoja == .comoImagen ? .carta : o.hoja } set: { o.hoja = $0 }) {
                if conImagen { Text("Igual a la imagen").tag(Opciones.TamanoHoja.comoImagen) }
                Text("Carta").tag(Opciones.TamanoHoja.carta)
                Text("A4").tag(Opciones.TamanoHoja.a4)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        if conImagen { Campo(nombre: tr("Margen")) { numero($o.margenHoja, tr("puntos"), 0...150, paso: 6) } }
    }

    @ViewBuilder private var imagenes: some View {
        Campo(nombre: tr("Qué se guarda")) {
            Picker("", selection: $o.soloImagenesDentro) {
                Text("Cada página como imagen").tag(false)
                Text("Las imágenes que trae el PDF").tag(true)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        if !o.soloImagenesDentro {
            Campo(nombre: tr("Formato")) {
                Picker("", selection: $o.formatoImagen) {
                    Text("JPG").tag(Opciones.FormatoImagen.jpg)
                    Text("PNG").tag(Opciones.FormatoImagen.png)
                }
                .pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
            }
            Campo(nombre: tr("Resolución")) {
                Picker("", selection: $o.puntosPorPulgada) {
                    ForEach([72, 150, 300, 600], id: \.self) { Text("\($0) puntos por pulgada").tag($0) }
                }.labelsHidden()
            }
        }
    }

    private var pdfA: some View {
        Campo(nombre: tr("Versión"), ayuda: tr("PDF/A-2b sirve en la mayoría de los casos. PDF/A-1b no permite transparencias.")) {
            Picker("", selection: $o.versionPdfA) {
                Text("PDF/A-1b").tag(1)
                Text("PDF/A-2b").tag(2)
                Text("PDF/A-3b").tag(3)
            }.labelsHidden()
        }
    }

    @ViewBuilder private var proteger: some View {
        if !enFlujo {
            Campo(nombre: tr("Qué contraseña")) {
                Picker("", selection: Binding { o.listaClaves != nil } set: { if $0 { escogerLista() } else { o.listaClaves = nil } }) {
                    Text("La misma en todos").tag(false)
                    Text("Una por archivo, de una lista…").tag(true)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
            if let lista = o.listaClaves {
                HStack {
                    Button("Cambiar…", action: escogerLista).buttonStyle(BotonSimple())
                    Text(lista.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(Estilo.suave)
                }
                CuantosConClave(lista: lista, urls: modelo.utiles)
            } else {
                clave(tr("Contraseña"), Self.reglasClave)
            }
        }
        permisos
    }

    private func escogerLista() {
        if let u = escogerTabla(tr("Un Excel o CSV con el nombre de cada archivo en la primera columna y su contraseña en la segunda.")) { o.listaClaves = u }
    }

    @ViewBuilder private var cambiarClave: some View {
        clave(tr("Contraseña actual"), nil)
        Campo(nombre: tr("Contraseña nueva"), ayuda: Self.reglasClave) { SecureField("", text: $o.claveNueva) }
        otrasClaves(conNueva: true)
        permisos
    }

    @ViewBuilder private var desbloquear: some View {
        clave(tr("Contraseña del PDF"), nil)
        otrasClaves(conNueva: false)
    }

    /// Las contraseñas de los demás grupos de archivos.
    @ViewBuilder private func otrasClaves(conNueva: Bool) -> some View {
        ForEach($o.otrasClaves) { x in
            let n = (o.otrasClaves.firstIndex { $0.id == x.wrappedValue.id } ?? 0) + 2
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Grupo \(n)").font(.letra(12, .medium))
                    Spacer()
                    Button("Quitar") { o.otrasClaves.removeAll { $0.id == x.wrappedValue.id } }.buttonStyle(BotonSimple())
                }
                Campo(nombre: conNueva ? tr("Contraseña actual") : tr("Contraseña del PDF")) { SecureField("", text: x.actual) }
                if conNueva {
                    Campo(nombre: tr("Contraseña nueva"), ayuda: tr("Si la dejas vacía, queda la misma del primer grupo.")) { SecureField("", text: x.nueva) }
                }
            }
            .padding(12)
            .background(Estilo.superficie, in: RoundedRectangle(cornerRadius: Estilo.radio))
            .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(Estilo.linea))
        }
        Campo(nombre: tr("PDF con otra contraseña"), ayuda: tr("Si un grupo de archivos tiene otra, agrégala. La app prueba todas en cada PDF, así que no tienes que separarlos.")) {
            Button("Agregar otra contraseña") { o.otrasClaves.append(OtraClave()) }.buttonStyle(BotonSimple())
        }
    }

    private static let reglasClave = tr("Hasta 32 letras sin tilde ni eñe, números y signos. Si la olvidas, el PDF no se puede abrir.")

    @ViewBuilder private var permisos: some View {
        Toggle("Permitir imprimir", isOn: $o.permitirImprimir)
        Toggle("Permitir copiar el texto", isOn: $o.permitirCopiar)
    }

    private func clave(_ nombre: String, _ ayuda: String?) -> some View {
        Campo(nombre: nombre, ayuda: ayuda) { SecureField("", text: $o.clave) }
    }
}

/// Pide un Excel o CSV. El mensaje dice qué tiene que traer.
@MainActor func escogerTabla(_ mensaje: String) -> URL? {
    let p = NSOpenPanel()
    p.allowedContentTypes = Tabla.entradas.compactMap { UTType(filenameExtension: $0) }
    p.message = mensaje
    return p.runModal() == .OK ? p.url : nil
}

/// Compara la lista de contraseñas con los archivos, para saber antes de empezar cuáles faltan.
private struct CuantosConClave: View {
    let lista: URL
    let urls: [URL]
    @State private var texto = ""
    @State private var falla = false

    var body: some View {
        Text(texto).font(.letra(11.5)).foregroundStyle(falla ? Estilo.error : Estilo.suave).fixedSize(horizontal: false, vertical: true)
            .task(id: [lista] + urls) {
                do {
                    let faltan = try await Contrasena.sinClave(urls, en: lista)
                    falla = !faltan.isEmpty
                    texto = urls.isEmpty ? tr("La lista se leyó bien. Agrega los archivos.")
                        : faltan.isEmpty ? tr("Todos los archivos están en la lista.")
                        : tr("Sin contraseña en la lista: \(faltan.count) de \(urls.count). \(faltan.prefix(3).map(\.lastPathComponent).joined(separator: ", ")). Esos no se procesan.")
                } catch { (falla, texto) = (true, error.localizedDescription) }
            }
    }
}

struct SelectorIdiomas: View {
    @Binding var o: Opciones
    @State private var estado = ""
    @State private var faltan = false
    @State private var bajar: TranslationSession.Configuration?

    static let idiomas = [("es", tr("Español")), ("en", tr("Inglés")), ("pt", tr("Portugués")), ("fr", tr("Francés")), ("it", tr("Italiano")), ("de", tr("Alemán"))]

    var body: some View {
        Campo(nombre: tr("Del")) { selector($o.idiomaDesde) }
        Campo(nombre: tr("Al"), ayuda: estado) { selector($o.idiomaHasta) }
        if faltan {
            Button("Bajar estos idiomas…") { bajar = .init(source: .init(identifier: o.idiomaDesde), target: .init(identifier: o.idiomaHasta)) }
                .buttonStyle(BotonSimple())
        }
        Color.clear.frame(height: 0)
            .task(id: o.idiomaDesde + o.idiomaHasta) { await revisar() }
            // El sistema muestra su propia ventana y baja los idiomas solo si la persona acepta.
            .translationTask(bajar) { s in
                try? await s.prepareTranslation()
                await revisar()
            }
    }

    private func revisar() async {
        let e = await Traducir.estado(de: o.idiomaDesde, a: o.idiomaHasta)
        faltan = e == .supported
        estado = switch e {
        case .installed: tr("Los dos idiomas ya están en el equipo.")
        case .supported: tr("macOS tiene que bajar estos idiomas una vez. Los baja de Apple y no envía ningún archivo.")
        default: tr("macOS no traduce entre estos dos idiomas.")
        }
    }

    private func selector(_ v: Binding<String>) -> some View {
        Picker("", selection: v) { ForEach(Self.idiomas, id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden()
    }
}

struct SelectorIdioma: View {
    @Binding var idioma: Idioma

    var body: some View {
        Picker("", selection: $idioma) { ForEach(Idioma.allCases, id: \.self) { Text($0.nombre).tag($0) } }
            .pickerStyle(.segmented).labelsHidden()
    }
}

/// Con qué modelo se resume. Si el escogido no está activo, dice qué falta y trae el botón para activarlo.
struct ModeloResumen: View {
    @Binding var o: Opciones
    @State private var sugerido = Resumir.Modelo.apple
    @State private var estado: Resumir.Estado?
    @State private var abriendo = false
    @State private var falla: String?

    private var elegido: Resumir.Modelo { o.modelo ?? sugerido }

    var body: some View {
        if let estado, !estado.listo { Text("Esta función todavía no sirve en este Mac").font(.letra(13, .semibold)) }
        // Si falta instalarlo, eso ya lo dice el botón.
        Campo(nombre: tr("Modelo"), ayuda: falla ?? ([.ollamaSinInstalar, .ollamaSinModelos].contains(estado) ? nil : estado?.texto)) {
            Picker("", selection: Binding { elegido } set: { o.modelo = $0 }) {
                Text("Apple Intelligence").tag(Resumir.Modelo.apple)
                Text("Ollama").tag(Resumir.Modelo.ollama)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        switch estado {
        case .appleApagado:
            Button("Activar en Ajustes del Sistema…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
            }
            .buttonStyle(BotonSimple())
        case .ollamaSinInstalar: InstalarPrograma(e: .ollama)
        case .ollamaSinModelos: InstalarPrograma(e: .ollama, soloModelo: true)
        case .ollamaCerrado where Programas.app.enCurso[.ollama] != nil: InstalarPrograma(e: .ollama)
        case .ollamaCerrado:
            Button(abriendo ? "Abriendo Ollama" : "Abrir Ollama") { abrir() }.buttonStyle(BotonSimple()).disabled(abriendo)
        default: EmptyView()
        }
        Campo(nombre: tr("Escribir el resumen en")) { SelectorIdioma(idioma: $o.idiomaResumen) }
            .task(id: elegido) { await revisar() }
            .onChange(of: Programas.app.enCurso[.ollama] == nil) { Task { await revisar() } }
            // Al volver de Ajustes del Sistema o de la Terminal puede haber cambiado.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await revisar() } }
    }

    private func revisar() async {
        sugerido = await Resumir.sugerido()
        estado = await Resumir.estado(elegido)
    }

    private func abrir() {
        (abriendo, falla) = (true, nil)
        Task {
            do { try await Resumir.abrirOllama() } catch { falla = error.localizedDescription }
            abriendo = false
            await revisar()
        }
    }
}
