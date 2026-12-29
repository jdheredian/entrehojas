import Nucleo
import SwiftUI

@main
struct AppPDF: App {
    @State private var modelo = Modelo()

    var body: some Scene {
        Window("App PDF", id: "principal") {
            Principal()
                .environment(modelo)
                .frame(minWidth: 900, minHeight: 600)
                .onOpenURL { modelo.agregar([$0]) }
                .importsItemProviders([.pdf, .image]) { p in
                    Task { await modelo.recibir(p) }
                    return true
                }
                #if DEBUG
                .task { await Captura.empezar(modelo) }
                #endif
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Agregar archivos…") { modelo.escogerArchivos() }.keyboardShortcut("o")
            }
            // Agrega al menú la opción de escanear con la cámara del iPhone.
            ImportFromDevicesCommands()
        }
        Settings { Ajustes() }
    }
}

struct Principal: View {
    @Environment(Modelo.self) private var modelo

    var body: some View {
        @Bindable var modelo = modelo
        NavigationSplitView {
            BarraLateral(seccion: $modelo.seccion)
                .navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 340)
        } detail: {
            Group {
                switch modelo.seccion {
                case .funcion(.organizar): PantallaPaginas()
                case .funcion(let f) where [.recortar, .censurar, .editarTexto, .firmar, .formularios].contains(f): PantallaPagina(funcion: f).id(f)
                case .funcion(.comparar): PantallaComparar()
                case .funcion(let f): PantallaArchivos(funcion: f).id(f)
                case .flujos: PantallaFlujos()
                case nil: Text("Escoge una función en la lista.").font(.fira(14)).foregroundStyle(Estilo.suave)
                }
            }
            .frame(minWidth: 640, maxWidth: .infinity, maxHeight: .infinity)
            .scrollEdgeEffectHidden()
            .background(Estilo.fondo)
        }
        .font(.fira(13))
        .foregroundStyle(Estilo.tinta)
        .tint(Estilo.acento)
        .transaction { $0.animation = nil }
    }
}

struct BarraLateral: View {
    @Binding var seccion: Seccion?
    @State private var busqueda = ""

    static let grupos: [(String, [Funcion])] = [
        ("Páginas", [.unir, .dividir, .organizar, .recortar, .numerar, .marcaDeAgua]),
        ("Contenido", [.editarTexto, .formularios, .ocr, .comparar, .traducir, .resumir]),
        ("Convertir a PDF", [.imagenesAPdf, .officeAPdf, .htmlAPdf]),
        ("Convertir desde PDF", [.pdfAWord, .pdfAExcel, .pdfAPowerPoint, .pdfAImagenes, .pdfAMarkdown, .pdfAPdfA]),
        ("Archivo", [.comprimir, .reparar]),
        ("Seguridad", [.firmar, .censurar, .proteger, .desbloquear]),
    ]

    private func coincide(_ s: String) -> Bool { busqueda.isEmpty || s.localizedStandardContains(busqueda) }

    var body: some View {
        List(selection: $seccion) {
            ForEach(Self.grupos, id: \.0) { nombre, funciones in
                let visibles = funciones.filter { coincide($0.nombre) || coincide($0.explicacion) }
                if !visibles.isEmpty {
                    Section(nombre) {
                        ForEach(visibles) { Text($0.nombre).font(.fira(13)).lineLimit(1).help($0.nombre).tag(Seccion.funcion($0)) }
                    }
                }
            }
            if coincide("Flujos de trabajo") {
                Section("Varios pasos") { Text("Flujos de trabajo").font(.fira(13)).tag(Seccion.flujos) }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $busqueda, placement: .sidebar, prompt: "Buscar función")
    }
}

struct Ajustes: View {
    @State private var cambio = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Programas que la app usa si están instalados").font(.fira(15, .semibold))
            Text("No vienen dentro de la app por su licencia o por su tamaño. Todos trabajan en este equipo.").foregroundStyle(Estilo.suave)
            ForEach(Externo.allCases, id: \.self) { e in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.nombre).font(.fira(13, .medium))
                        Text(e.paraQue).font(.fira(12)).foregroundStyle(Estilo.suave)
                    }
                    .frame(width: 210, alignment: .leading)
                    Text(e.ruta?.path ?? "No está. Se instala con: \(e.comoInstalar)")
                        .font(.fira(12)).foregroundStyle(Estilo.suave).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Escoger…") {
                        let p = NSOpenPanel()
                        p.treatsFilePackagesAsDirectories = true
                        p.showsHiddenFiles = true
                        p.message = "Escoge el programa de \(e.nombre)"
                        if p.runModal() == .OK { e.fijar(p.url) }
                        cambio += 1
                    }
                    .buttonStyle(BotonSimple())
                }
            }
            .id(cambio)
        }
        .font(.fira(13))
        .foregroundStyle(Estilo.tinta)
        .padding(24)
        .frame(width: 680)
        .background(Estilo.fondo)
    }
}
