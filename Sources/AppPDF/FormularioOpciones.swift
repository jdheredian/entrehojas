import Nucleo
import SwiftUI
import Translation

/// Lo que se puede escoger en cada función. También se usa en los pasos de un flujo.
struct FormularioOpciones: View {
    let funcion: Funcion
    @Binding var o: Opciones
    var enFlujo = false

    static func tiene(_ f: Funcion) -> Bool {
        ![.unir, .reparar, .pdfAWord, .pdfAExcel, .pdfAPowerPoint, .pdfAMarkdown, .officeAPdf].contains(f)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch funcion {
            case .dividir: dividir
            case .recortar: recortar
            case .numerar: numerar
            case .marcaDeAgua: marca
            case .comprimir: comprimir
            case .ocr: ocr
            case .imagenesAPdf: hojas(conImagen: true)
            case .htmlAPdf: hojas(conImagen: false)
            case .pdfAImagenes: imagenes
            case .pdfAPdfA: pdfA
            case .proteger: proteger
            case .desbloquear: if !enFlujo { clave("Contraseña del PDF", nil) }
            case .traducir: SelectorIdiomas(o: $o)
            case .resumir: MotorResumen()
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

    @ViewBuilder private var dividir: some View {
        Campo(nombre: "Cómo se divide") {
            Picker("", selection: $o.division) {
                Text("Cada tantas páginas").tag(Opciones.Division.cadaTantas)
                Text("Por rangos").tag(Opciones.Division.rangos)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        if o.division == .cadaTantas {
            Campo(nombre: "Páginas por archivo") { entero($o.cadaTantas, o.cadaTantas == 1 ? "página" : "páginas", 1...9999) }
        } else {
            Campo(nombre: "Rangos", ayuda: "Cada rango queda en un archivo. Por ejemplo, 1-3, 5, 8-10.") { TextField("1-3, 5, 8-10", text: $o.rangos) }
        }
    }

    @ViewBuilder private var recortar: some View {
        ForEach([("Arriba", $o.margenArriba), ("Abajo", $o.margenAbajo), ("Izquierda", $o.margenIzquierda), ("Derecha", $o.margenDerecha)], id: \.0) { nombre, valor in
            Campo(nombre: nombre) { numero(valor, "mm", 0...300) }
        }
        Text("Lo recortado deja de verse, pero sigue en el archivo. Para borrar información usa Censurar.").font(.fira(11.5)).foregroundStyle(Estilo.suave)
    }

    @ViewBuilder private var numerar: some View {
        Campo(nombre: "Qué dice") {
            Picker("", selection: $o.formatoNumero) {
                Text("1").tag(Opciones.FormatoNumero.solo)
                Text("1 de 10").tag(Opciones.FormatoNumero.deTotal)
                Text("Página 1").tag(Opciones.FormatoNumero.pagina)
                Text("Página 1 de 10").tag(Opciones.FormatoNumero.paginaDeTotal)
            }.labelsHidden()
        }
        Campo(nombre: "Dónde") {
            Picker("", selection: $o.lugar) {
                Text("Arriba a la izquierda").tag(Opciones.Lugar.arribaIzquierda)
                Text("Arriba en el centro").tag(Opciones.Lugar.arribaCentro)
                Text("Arriba a la derecha").tag(Opciones.Lugar.arribaDerecha)
                Text("Abajo a la izquierda").tag(Opciones.Lugar.abajoIzquierda)
                Text("Abajo en el centro").tag(Opciones.Lugar.abajoCentro)
                Text("Abajo a la derecha").tag(Opciones.Lugar.abajoDerecha)
            }.labelsHidden()
        }
        Campo(nombre: "Empieza en la página") { entero($o.desdePagina, "", 1...9999) }
        Campo(nombre: "Con el número") { entero($o.primerNumero, "", 0...99999) }
        Campo(nombre: "Tamaño de la letra") { numero($o.tamanoNumero, "puntos", 5...40) }
    }

    @ViewBuilder private var marca: some View {
        Campo(nombre: "Marca") {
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
        Campo(nombre: "Tamaño") { numero($o.tamanoMarca, "puntos", 8...600, paso: 4) }
        Campo(nombre: "Giro") { numero($o.giroMarca, "grados", -180...180, paso: 5) }
        Campo(nombre: "Opacidad, \(Int(o.opacidad * 100)) %") { Slider(value: $o.opacidad, in: 0.05...1) }
        Toggle("Repetir en toda la página", isOn: $o.mosaico)
        Toggle("Detrás del contenido", isOn: $o.marcaDebajo)
    }

    private func escogerImagen() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        if p.runModal() == .OK { o.imagenMarca = p.url }
    }

    private var comprimir: some View {
        Campo(nombre: "Cuánto se reduce") {
            Picker("", selection: $o.compresion) {
                Text("Poco, 220 puntos por pulgada").tag(Opciones.Compresion.baja)
                Text("Medio, 150 puntos por pulgada").tag(Opciones.Compresion.media)
                Text("Mucho, 96 puntos por pulgada").tag(Opciones.Compresion.alta)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
    }

    private var ocr: some View {
        Campo(nombre: "Páginas", ayuda: "Lee español e inglés.") {
            Picker("", selection: $o.ocrEnTodas) {
                Text("Solo las que no tienen texto").tag(false)
                Text("Todas").tag(true)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
    }

    @ViewBuilder private func hojas(conImagen: Bool) -> some View {
        Campo(nombre: "Tamaño de la hoja") {
            Picker("", selection: Binding { !conImagen && o.hoja == .comoImagen ? .carta : o.hoja } set: { o.hoja = $0 }) {
                if conImagen { Text("Igual a la imagen").tag(Opciones.TamanoHoja.comoImagen) }
                Text("Carta").tag(Opciones.TamanoHoja.carta)
                Text("A4").tag(Opciones.TamanoHoja.a4)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        if conImagen { Campo(nombre: "Margen") { numero($o.margenHoja, "puntos", 0...150, paso: 6) } }
    }

    @ViewBuilder private var imagenes: some View {
        Campo(nombre: "Qué se guarda") {
            Picker("", selection: $o.soloImagenesDentro) {
                Text("Cada página como imagen").tag(false)
                Text("Las imágenes que trae el PDF").tag(true)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        if !o.soloImagenesDentro {
            Campo(nombre: "Formato") {
                Picker("", selection: $o.formatoImagen) {
                    Text("JPG").tag(Opciones.FormatoImagen.jpg)
                    Text("PNG").tag(Opciones.FormatoImagen.png)
                }
                .pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
            }
            Campo(nombre: "Resolución") {
                Picker("", selection: $o.puntosPorPulgada) {
                    ForEach([72, 150, 300, 600], id: \.self) { Text("\($0) puntos por pulgada").tag($0) }
                }.labelsHidden()
            }
        }
    }

    private var pdfA: some View {
        Campo(nombre: "Versión", ayuda: "PDF/A-2b sirve en la mayoría de los casos. PDF/A-1b no permite transparencias.") {
            Picker("", selection: $o.versionPdfA) {
                Text("PDF/A-1b").tag(1)
                Text("PDF/A-2b").tag(2)
                Text("PDF/A-3b").tag(3)
            }.labelsHidden()
        }
    }

    @ViewBuilder private var proteger: some View {
        if !enFlujo { clave("Contraseña", "Hasta 32 letras sin tilde ni eñe, números y signos. Si la olvidas, el PDF no se puede abrir.") }
        Toggle("Permitir imprimir", isOn: $o.permitirImprimir)
        Toggle("Permitir copiar el texto", isOn: $o.permitirCopiar)
    }

    private func clave(_ nombre: String, _ ayuda: String?) -> some View {
        Campo(nombre: nombre, ayuda: ayuda) { SecureField("", text: $o.clave) }
    }
}

struct SelectorIdiomas: View {
    @Binding var o: Opciones
    @State private var estado = ""
    @State private var bajar: TranslationSession.Configuration?

    static let idiomas = [("es", "Español"), ("en", "Inglés"), ("pt", "Portugués"), ("fr", "Francés"), ("it", "Italiano"), ("de", "Alemán")]

    var body: some View {
        Campo(nombre: "Del") { selector($o.idiomaDesde) }
        Campo(nombre: "Al", ayuda: estado) { selector($o.idiomaHasta) }
        if estado.contains("bajar") {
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
        estado = switch await Traducir.estado(de: o.idiomaDesde, a: o.idiomaHasta) {
        case .installed: "Los dos idiomas ya están en el equipo."
        case .supported: "macOS tiene que bajar estos idiomas una vez. Los baja de Apple y no envía ningún archivo."
        default: "macOS no traduce entre estos dos idiomas."
        }
    }

    private func selector(_ v: Binding<String>) -> some View {
        Picker("", selection: v) { ForEach(Self.idiomas, id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden()
    }
}

struct MotorResumen: View {
    @State private var texto = ""

    var body: some View {
        Campo(nombre: "Modelo") { Text(texto).foregroundStyle(Estilo.suave).fixedSize(horizontal: false, vertical: true) }
            .task {
                let m = await Resumir.motor()
                texto = m.nombre ?? m.motivo
            }
    }
}
