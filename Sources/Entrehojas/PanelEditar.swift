import Nucleo
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Lo que se está cambiando en un PDF y la herramienta con la que se hace.
struct EdicionEnCurso {
    enum Herramienta: CaseIterable { case cambiar, texto, resaltar, lapiz, linea, rectangulo, ovalo, imagen }
    enum Hecho {
        case cambio(EditarTexto.Cambio), agregado(EditarTexto.Agregado), figura(Figura)
    }

    var herramienta = Herramienta.cambiar
    /// En el orden en que se hicieron, para deshacer siempre lo último.
    var hechos: [Hecho] = []
    var elegido: (pagina: Int, renglon: Renglon)?
    var escrito = ""
    var tamano = 12.0
    var color = Color.black
    var resaltador = Color(.sRGB, red: 1, green: 0.88, blue: 0.3)
    var grosor = 1.5
    var rellena = false
    var imagen: URL?
    var nota = ""

    var cambios: [EditarTexto.Cambio] { hechos.compactMap { if case .cambio(let x) = $0 { x } else { nil } } }
    var agregados: [EditarTexto.Agregado] { hechos.compactMap { if case .agregado(let x) = $0 { x } else { nil } } }
    var figuras: [Figura] { hechos.compactMap { if case .figura(let x) = $0 { x } else { nil } } }

    static func numeros(_ c: Color) -> [Double] {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return [0, 0, 0] }
        return [n.redComponent, n.greenComponent, n.blueComponent]
    }

    mutating func poner(_ pagina: Int, _ clase: Figura.Clase) {
        hechos.append(.figura(Figura(pagina: pagina, clase: clase, color: Self.numeros(herramienta == .resaltar ? resaltador : color), grosor: grosor, rellena: rellena)))
    }

    /// Cambia el renglón elegido. Si ya se había cambiado, queda solo lo último.
    mutating func cambiar() {
        guard let (pagina, r) = elegido else { return }
        hechos.removeAll { if case .cambio(let x) = $0 { x.pagina == pagina && x.renglon.id == r.id } else { false } }
        if escrito != r.texto { hechos.append(.cambio(.init(pagina: pagina, renglon: r, nuevo: escrito))) }
        elegido = nil
    }

    var modo: LienzoPDF.Modo {
        switch herramienta {
        case .cambiar, .texto: .punto
        case .resaltar, .rectangulo, .ovalo, .imagen: .zona
        case .linea: .linea
        case .lapiz: .lapiz
        }
    }
}

struct PanelEditar: View {
    @Binding var e: EdicionEnCurso
    let actualizar: () -> Void
    @FocusState private var escribiendo: Bool

    var body: some View {
        Campo(nombre: tr("Herramienta")) {
            Picker("", selection: $e.herramienta) {
                Text("Cambiar un renglón").tag(EdicionEnCurso.Herramienta.cambiar)
                Text("Agregar texto").tag(EdicionEnCurso.Herramienta.texto)
                Text("Resaltar").tag(EdicionEnCurso.Herramienta.resaltar)
                Text("Dibujar a mano").tag(EdicionEnCurso.Herramienta.lapiz)
                Text("Línea").tag(EdicionEnCurso.Herramienta.linea)
                Text("Rectángulo").tag(EdicionEnCurso.Herramienta.rectangulo)
                Text("Óvalo").tag(EdicionEnCurso.Herramienta.ovalo)
                Text("Imagen").tag(EdicionEnCurso.Herramienta.imagen)
            }
            .pickerStyle(.radioGroup).labelsHidden()
            .onChange(of: e.herramienta) { (e.elegido, e.nota) = (nil, "") }
        }
        switch e.herramienta {
        case .cambiar:
            if e.elegido != nil {
                Campo(nombre: tr("Texto del renglón")) { TextField("", text: $e.escrito, axis: .vertical).lineLimit(2...6).focused($escribiendo).onSubmit(cambiar) }
                    .onAppear { escribiendo = true }
                HStack {
                    Button("Cambiar", action: cambiar).buttonStyle(BotonSimple())
                    Button("Borrar renglón") {
                        e.escrito = ""
                        cambiar()
                    }
                    .buttonStyle(BotonSimple())
                }
            } else {
                ayuda("Haz clic en el renglón que quieres cambiar.")
            }
        case .texto:
            Campo(nombre: tr("Texto")) { TextField("Escribe y después haz clic en la página", text: $e.escrito, axis: .vertical).lineLimit(3...6) }
            numero(tr("Tamaño"), $e.tamano, 4...200)
            color($e.color)
        case .resaltar:
            color($e.resaltador)
            ayuda("Arrastra sobre el texto que quieres resaltar.")
        case .lapiz, .linea:
            color($e.color)
            numero(tr("Grosor"), $e.grosor, 0.5...30)
            ayuda(e.herramienta == .linea ? "Arrastra de un extremo de la línea al otro." : "Dibuja sobre la página.")
        case .rectangulo, .ovalo:
            color($e.color)
            Toggle("Relleno", isOn: $e.rellena)
            if !e.rellena { numero(tr("Grosor"), $e.grosor, 0.5...30) }
            ayuda("Arrastra en la página el espacio que ocupa.")
        case .imagen:
            HStack {
                Button(e.imagen == nil ? "Escoger imagen…" : "Cambiar…") {
                    let p = NSOpenPanel()
                    p.allowedContentTypes = [.image]
                    if p.runModal() == .OK { e.imagen = p.url }
                }
                .buttonStyle(BotonSimple())
                Text(e.imagen?.lastPathComponent ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(Estilo.suave)
            }
            ayuda("Arrastra en la página el espacio que ocupa.")
        }
        HStack {
            Text(e.hechos.isEmpty ? "Sin cambios" : e.hechos.count == 1 ? "1 cambio" : "\(e.hechos.count) cambios").monospacedDigit()
            Spacer()
            Button("Deshacer el último") {
                e.hechos.removeLast()
                actualizar()
            }
            .buttonStyle(BotonSimple()).disabled(e.hechos.isEmpty)
        }
        Text(e.nota).font(.letra(12)).foregroundStyle(Estilo.suave)
    }

    private func cambiar() {
        e.cambiar()
        actualizar()
    }

    private func ayuda(_ s: LocalizedStringKey) -> some View { Text(s).foregroundStyle(Estilo.suave) }

    private func color(_ c: Binding<Color>) -> some View {
        Campo(nombre: tr("Color")) { ColorPicker("Color", selection: c, supportsOpacity: false).labelsHidden() }
    }

    private func numero(_ nombre: String, _ v: Binding<Double>, _ rango: ClosedRange<Double>) -> some View {
        Campo(nombre: nombre) {
            HStack(spacing: 6) {
                TextField("", value: v, format: .number).multilineTextAlignment(.trailing).frame(width: 60)
                Stepper("", value: v, in: rango, step: rango.lowerBound < 1 ? 0.5 : 1).labelsHidden()
                Text("puntos").foregroundStyle(Estilo.suave)
            }
        }
    }
}
