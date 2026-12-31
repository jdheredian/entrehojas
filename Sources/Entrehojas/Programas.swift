import Nucleo
import Observation
import SwiftUI

/// Los programas que se instalan aparte: cuáles hay, cuál se está instalando y qué falló. Lo comparten la ventana y Ajustes.
@MainActor @Observable
final class Programas {
    static let app = Programas()

    struct EnCurso {
        var avance: Instalador.Avance
        var inicio = Date()
        /// Cuándo empezó lo que se está bajando, para calcular cuánto falta.
        var desde = Date()
    }

    var enCurso: [Externo: EnCurso] = [:]
    private(set) var fallas: [Externo: String] = [:]
    private var tareas: [Externo: Task<Void, Never>] = [:]
    /// Cambia cada vez que se instala, se quita o se escoge un programa, para volver a buscarlos.
    private var cambios = 0

    /// Mientras hay un trabajo en curso no se desinstala nada, porque puede estar usándolo.
    var ocupado = false

    /// El programa que le falta a una función en este Mac.
    func falta(_ f: Funcion) -> Externo? { f.programa.flatMap { ruta($0) == nil ? $0 : nil } }

    private init() {
        Instalador.app.mudar()
        // Lo que quedó a medias si la app se cerró mientras instalaba.
        Task.detached {
            Instalador.app.limpiar()
            Muestra.limpiar()
            Resumir.borrarCopias()
        }
    }

    func ruta(_ e: Externo) -> URL? {
        _ = cambios
        return e.ruta
    }

    func fijar(_ e: Externo, _ u: URL) {
        e.fijar(u)
        fallas[e] = nil
        cambios += 1
    }

    func instalar(_ e: Externo) {
        correr(e) { avisar in
            try await Instalador.app.instalar(e, avisar)
            // Ollama no sirve sin un modelo, así que se baja de una vez.
            guard e == .ollama else { return }
            try await Resumir.abrirOllama()
            try await Resumir.bajarModelo(avisar)
        }
    }

    func bajarModelo() { correr(.ollama) { try await Resumir.bajarModelo($0) } }

    func cancelar(_ e: Externo) { tareas[e]?.cancel() }

    /// Quitar puede tardar, porque Docling tiene miles de archivos.
    func desinstalar(_ e: Externo) async {
        do {
            try await Task.detached { try Instalador.app.quitar(e) }.value
            fallas[e] = nil
        } catch { fallas[e] = error.localizedDescription }
        cambios += 1
    }

    private func correr(_ e: Externo, _ accion: @escaping @Sendable (@escaping Instalador.Avisar) async throws -> Void) {
        guard enCurso[e] == nil else { return }
        fallas[e] = nil
        enCurso[e] = EnCurso(avance: .init(paso: .bajando))
        let avisar: Instalador.Avisar = { a in
            Task { @MainActor in
                guard let antes = self.enCurso[e] else { return }
                if a.paso != antes.avance.paso { self.enCurso[e]?.desde = Date() }
                self.enCurso[e]?.avance = a
            }
        }
        tareas[e] = Task {
            do {
                try await Task.detached { try await accion(avisar) }.valorCancelable()
            } catch is CancellationError {
            } catch { fallas[e] = error.localizedDescription }
            (enCurso[e], tareas[e]) = (nil, nil)
            cambios += 1
        }
    }
}

extension Programas.EnCurso {
    func texto(_ ahora: Date) -> String {
        let s = max(0, Int(ahora.timeIntervalSince(desde)))
        switch avance.paso {
        case .comprobando: return tr("Comprobando lo que se bajó")
        case .instalando: return tr("Instalando, \(Self.tiempo(s))")
        case .bajando, .bajandoModelo:
            let (h, t) = (avance.hecho, avance.total)
            guard t > 0 else { return avance.paso == .bajando ? tr("Bajando, \(Self.tiempo(s))") : tr("Bajando los modelos, \(Self.tiempo(s))") }
            let va = Self.peso(min(h, t)), todo = Self.peso(t)
            return s > 10 && h > 0 && h < t ? tr("Bajando \(va) de \(todo), faltan unos \(Self.tiempo(max(1, Int(Double(s) * Double(t - h) / Double(h)))))") : tr("Bajando \(va) de \(todo), \(Self.tiempo(s))")
        }
    }

    /// En megas enteros, o en gigas con un decimal o dos.
    static func peso(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: (n + 500_000) / 1_000_000 * 1_000_000, countStyle: .file) }
    private static func tiempo(_ s: Int) -> String { s < 100 ? tr("\(s) s") : tr("\((s + 30) / 60) min") }
}

/// El botón para instalar un programa que falta, con lo que lleva la descarga o por qué no se pudo.
struct InstalarPrograma: View {
    enum Forma { case columna, fila, ajustes }
    let e: Externo
    /// Los botones van debajo del texto o al lado.
    var forma = Forma.columna
    /// Ollama está instalado y solo le falta el modelo.
    var soloModelo = false
    /// En la ventana que avisa, instalar es lo principal.
    var principal = false

    var body: some View {
        let p = Programas.app, c = p.enCurso[e]
        let orden = forma == .columna ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: forma == .fila ? .center : .top, spacing: 12))
        orden {
            ZStack(alignment: forma == .fila ? .leading : .topLeading) {
                // Guarda el espacio del texto más largo, para que nada se mueva cuando empieza la descarga.
                Text(loQueFalta).hidden()
                if let c {
                    TimelineView(.periodic(from: c.inicio, by: 1)) { Text(c.texto($0.date)).monospacedDigit().foregroundStyle(Estilo.suave) }
                } else {
                    Text(p.fallas[e] ?? loQueFalta).foregroundStyle(p.fallas[e] == nil ? Estilo.suave : Estilo.error).textSelection(.enabled)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: forma == .fila ? .leading : .topLeading)
            HStack(spacing: 8) {
                if c != nil {
                    Button("Cancelar") { p.cancelar(e) }
                } else if soloModelo {
                    Button("Bajar el modelo") { p.bajarModelo() }
                } else {
                    let b = Button(forma == .ajustes ? tr("Instalar") : tr("Instalar \(e.nombre)")) { p.instalar(e) }
                    if principal { b.buttonStyle(BotonPrincipal()) } else { b }
                }
                if forma == .ajustes { EscogerPrograma(e: e).disabled(c != nil) }
            }
            .buttonStyle(BotonSimple())
        }
    }

    private var loQueFalta: String {
        let peso = Programas.EnCurso.peso(soloModelo ? Resumir.modeloSugerido.bytes : e.descarga)
        if soloModelo { return tr("Falta un modelo. Se baja \(Resumir.modeloSugerido.nombre), de \(peso), una sola vez.") }
        let baja = e == .ollama ? tr("Se bajan unos \(peso) de \(e.origen), con su modelo.") : tr("Se bajan unos \(peso) de \(e.origen).")
        return forma == .ajustes ? tr("No está instalado. \(baja)") : tr("Falta instalar \(e.nombre), que es gratis. \(baja) No se envía ningún archivo. También se instala en Ajustes.")
    }
}

/// Le dice a quien no tiene el programa que la función todavía no le sirve, y le deja instalarlo ahí mismo.
struct AvisoFalta: View {
    let e: Externo
    var forma = InstalarPrograma.Forma.columna

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Esta función todavía no sirve en este Mac").font(.letra(13, .semibold))
            InstalarPrograma(e: e, forma: forma)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Estilo.superficie, in: RoundedRectangle(cornerRadius: Estilo.radio))
        .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(Estilo.error))
    }
}

/// Para quien ya tiene el programa en otra carpeta.
private struct EscogerPrograma: View {
    let e: Externo

    var body: some View {
        Button("Escoger…") {
            let p = NSOpenPanel()
            p.treatsFilePackagesAsDirectories = true
            p.showsHiddenFiles = true
            p.message = tr("Escoge el programa de \(e.nombre)")
            if p.runModal() == .OK, let u = p.url { Programas.app.fijar(e, u) }
        }
        .help("Si ya lo tienes en otra carpeta")
    }
}

/// Un programa en Ajustes: dónde está, o cómo instalarlo. Solo se desinstala el que instaló la app.
struct FilaPrograma: View {
    let e: Externo
    @State private var peso: Int64?
    @State private var preguntando = false
    @State private var quitando = false
    @FocusState private var enCancelar: Bool

    var body: some View {
        let ruta = Programas.app.ruta(e), falla = Programas.app.fallas[e]
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(e.nombre).font(.letra(13, .medium))
                Text(e.paraQue).font(.letra(12)).foregroundStyle(Estilo.suave).fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 200, alignment: .leading)
            if ruta == nil || Programas.app.enCurso[e] != nil {
                InstalarPrograma(e: e, forma: .ajustes)
            } else if e.esDeLaApp {
                Text(falla ?? texto).foregroundStyle(falla == nil ? Estilo.suave : Estilo.error).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    if preguntando {
                        Button("Cancelar") { preguntando = false }.keyboardShortcut(.cancelAction).focused($enCancelar)
                        Button("Desinstalar", action: quitar)
                    } else {
                        Button(quitando ? "Desinstalando" : "Desinstalar") { (preguntando, enCancelar) = (true, true) }.disabled(quitando || Programas.app.ocupado)
                            .help(Programas.app.ocupado ? tr("Espera a que termine el trabajo en curso") : "")
                    }
                }
                .buttonStyle(BotonSimple())
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lo instalaste tú, así que la app lo usa y no lo quita.").foregroundStyle(Estilo.suave)
                    Text(ruta?.path ?? "").font(.letra(12)).foregroundStyle(Estilo.suave).textSelection(.enabled).lineLimit(1).truncationMode(.middle).help(ruta?.path ?? "")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                EscogerPrograma(e: e).buttonStyle(BotonSimple())
            }
        }
        .padding(.vertical, 12)
        .frame(minHeight: 64, alignment: .top)
        .task(id: ruta) { peso = e.esDeLaApp ? await Task.detached { Instalador.app.peso(e) }.value : nil }
    }

    private var texto: String {
        let p = peso.map(Programas.EnCurso.peso)
        if preguntando { return p.map { tr("¿Desinstalar \(e.nombre)? Se liberan \($0).") } ?? tr("¿Desinstalar \(e.nombre)?") }
        return p.map { tr("Instalado por la app. Ocupa \($0).") } ?? tr("Instalado por la app.")
    }

    private func quitar() {
        (preguntando, quitando) = (false, true)
        Task {
            await Programas.app.desinstalar(e)
            quitando = false
        }
    }
}
