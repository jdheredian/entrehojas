import AppKit
import Nucleo
import SwiftUI

/// La ventana que se abre al terminar un trabajo: el resultado para mirarlo, lo que falló o lo que falta instalar.
struct VentanaResultado: View {
    let fin: Trabajo.Fin
    @Environment(Modelo.self) private var modelo

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch fin {
            case .bien(let r): Terminado(r: r)
            case .mal(let s):
                titulo(tr("No se pudo terminar"))
                ScrollView { Text(s).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
                pie { EmptyView() }
            case .falta(let f, let e):
                if Programas.app.ruta(e) == nil {
                    titulo(tr("\(f.nombre) todavía no sirve en este Mac"))
                    InstalarPrograma(e: e, principal: true)
                } else {
                    titulo(tr("\(e.nombre) ya está instalado"))
                    Text("Ya puedes usar \(f.nombre).").frame(maxWidth: .infinity, alignment: .leading)
                }
                pie { EmptyView() }
            case .faltaModelo:
                @Bindable var modelo = modelo
                titulo(tr("Falta un modelo para resumir"))
                Text("Resumir usa un modelo que corre en este Mac. Escoge uno y actívalo aquí.").fixedSize(horizontal: false, vertical: true)
                ModeloResumen(o: $modelo.opciones)
                pie { EmptyView() }
            case .cancelado: EmptyView()
            }
        }
        .padding(24)
        .frame(width: ancho)
        .font(.letra(13))
        .foregroundStyle(Estilo.tinta)
        .tint(Estilo.acento)
        .background(Estilo.fondo)
        .background(DejaSalir())
        .transaction { $0.animation = nil }
    }

    private var ancho: Double { if case .bien = fin { 760 } else { 480 } }

    private func titulo(_ s: String) -> some View { Text(s).font(.letra(17, .semibold)).fixedSize(horizontal: false, vertical: true) }

    private func pie(@ViewBuilder _ otros: () -> some View) -> some View {
        HStack(spacing: 8) {
            otros()
            Spacer()
            Button("Cerrar") { modelo.trabajo.mostrando = false }.buttonStyle(BotonSimple()).keyboardShortcut(.cancelAction)
        }
    }
}

/// Sin esto, macOS no deja salir de la app con Comando Q mientras la ventana está abierta.
private struct DejaSalir: NSViewRepresentable {
    final class Vista: NSView {
        override func viewDidMoveToWindow() { window?.preventsApplicationTerminationWhenModal = false }
    }
    func makeNSView(context: Context) -> Vista { Vista() }
    func updateNSView(_: Vista, context: Context) {}
}

/// Lo que se hizo, con el archivo a la vista.
private struct Terminado: View {
    let r: Resultado
    @Environment(Modelo.self) private var modelo
    @State private var cual = 0

    private var elegido: URL { r.archivos[min(cual, r.archivos.count - 1)] }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titulo).font(.letra(17, .semibold)).lineLimit(1).truncationMode(.middle)
            Text(donde).foregroundStyle(Estilo.suave).lineLimit(1).truncationMode(.middle).help(elegido.deletingLastPathComponent().path)
        }
        if !r.avisos.isEmpty || !r.fallas.isEmpty { avisos }
        VStack(spacing: 0) {
            if r.archivos.count > 1 {
                HStack(spacing: 12) {
                    Text(elegido.lastPathComponent).font(.letra(12.5)).foregroundStyle(Estilo.suave).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Pasar(cual: $cual, total: r.archivos.count)
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .overlay(alignment: .bottom) { Rectangle().fill(Estilo.linea).frame(height: 1) }
            }
            if let texto = r.texto {
                ScrollView { Text(texto).textSelection(.enabled).lineSpacing(3).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                Hoja(url: elegido, paginaEntera: true)
            }
        }
        .frame(height: 400)
        .background(Estilo.superficie)
        .clipShape(RoundedRectangle(cornerRadius: Estilo.radio))
        .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(Estilo.linea))
        HStack(spacing: 8) {
            Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting(r.archivos) }.buttonStyle(BotonSimple())
            if let texto = r.texto {
                Button("Copiar el texto") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(texto, forType: .string)
                }
                .buttonStyle(BotonSimple())
            }
            if !r.fallas.isEmpty {
                Button("Dejar en la lista los que faltan") { seguir(r.fallas.map(\.archivo)) }.buttonStyle(BotonSimple())
                    .help("Quita de la lista los que ya se hicieron, por ejemplo para probar otra contraseña en los demás")
            } else if r.archivos.allSatisfy({ $0.pathExtension == "pdf" }), !r.archivos.allSatisfy(modelo.archivos.contains) {
                Button("Seguir con el resultado") { seguir(r.archivos) }.buttonStyle(BotonSimple())
                    .help("Pone el resultado en la lista, para hacerle otro cambio")
            }
            Spacer()
            Button("Cerrar") { modelo.trabajo.mostrando = false }.buttonStyle(BotonSimple()).keyboardShortcut(.cancelAction)
            Button("Abrir") { NSWorkspace.shared.open(elegido) }.buttonStyle(BotonPrincipal()).keyboardShortcut(.defaultAction)
        }
    }

    private var titulo: String {
        r.archivos.count == 1 ? elegido.lastPathComponent : tr("Quedaron \(r.archivos.count) archivos")
    }

    private var donde: String {
        let carpetas = Set(r.archivos.map { $0.deletingLastPathComponent() })
        return carpetas.count == 1 ? tr("Guardado en \(carpetas.first!.lastPathComponent)") : tr("Guardados en \(carpetas.count) carpetas")
    }

    private var avisos: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                // Si algo falló, el primer aviso dice cuántos archivos fueron y por qué.
                ForEach(Array(r.avisos.enumerated()), id: \.offset) { i, s in Text(s).foregroundStyle(i == 0 && !r.fallas.isEmpty ? Estilo.error : Estilo.suave) }
                ForEach(r.fallas, id: \.archivo) { Text(verbatim: "\($0.archivo.lastPathComponent): \($0.mensaje)").foregroundStyle(Estilo.suave) }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 92)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func seguir(_ urls: [URL]) {
        modelo.archivos = urls
        modelo.trabajo.olvidar()
    }
}
