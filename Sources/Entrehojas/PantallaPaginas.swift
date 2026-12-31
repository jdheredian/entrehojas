import Nucleo
import PDFKit
import SwiftUI

/// Ordenar, girar, quitar y extraer páginas, viéndolas.
struct PantallaPaginas: View {
    @Environment(Modelo.self) private var modelo
    @State private var url: URL?
    @State private var doc: PDFDocument?
    @State private var falla: String?
    @State private var orden: [PaginaPuesta] = []
    @State private var anteriores: [[PaginaPuesta]] = []
    @State private var elegidas: Set<UUID> = []
    @State private var ultima: UUID?
    @State private var destino: UUID?
    @FocusState private var enPaginas: Bool

    private var sePuedeQuitar: Bool { !elegidas.isEmpty && elegidas.count < orden.count }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Encabezado(titulo: Funcion.organizar.nombre, texto: Funcion.organizar.explicacion)
                if modelo.utiles.isEmpty {
                    ListaArchivos()
                } else {
                    HStack(spacing: 8) {
                        SelectorArchivo(url: $url)
                        Spacer()
                        Button("Extraer a un PDF aparte", action: extraer).buttonStyle(BotonSimple()).disabled(elegidas.isEmpty)
                        Text(doc == nil ? "" : elegidas.isEmpty ? (orden.count == 1 ? "1 página" : "\(orden.count) páginas") : "\(elegidas.count) de \(orden.count) escogidas").monospacedDigit().foregroundStyle(Estilo.suave)
                    }
                    HStack(spacing: 8) {
                        Button("Escoger todas") { elegidas = Set(orden.map(\.id)) }.keyboardShortcut("a")
                        Button("Girar a la izquierda") { girar(-90) }.disabled(elegidas.isEmpty)
                        Button("Girar a la derecha") { girar(90) }.disabled(elegidas.isEmpty)
                        Button("Mover antes") { mover(-1) }.disabled(elegidas.isEmpty)
                        Button("Mover después") { mover(1) }.disabled(elegidas.isEmpty)
                        Button("Quitar", action: quitar).disabled(!sePuedeQuitar)
                        Button("Deshacer") { orden = anteriores.removeLast() }.disabled(anteriores.isEmpty).keyboardShortcut("z")
                    }
                    .buttonStyle(BotonSimple())
                    cuadricula
                }
            }
            .padding(24)
            BarraAccion(verbo: tr("Guardar"), activo: !anteriores.isEmpty) {
                guard let url else { return }
                let (o, d) = (orden, modelo.destino)
                modelo.trabajo.correr { _ in try Paginas.organizar(url, o, en: d) }
            }
        }
        .onChange(of: modelo.utiles, initial: true) { if url == nil || !modelo.utiles.contains(url!) { url = modelo.utiles.first } }
        .onChange(of: url, initial: true) { (orden, anteriores, elegidas, falla, doc) = ([], [], [], nil, nil) }
        .task(id: url) { await abrir() }
    }

    private var cuadricula: some View {
        ScrollView {
            if let falla { Text(falla).foregroundStyle(Estilo.error).padding(24) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                ForEach(Array(orden.enumerated()), id: \.element.id) { i, p in
                    if let pagina = doc?.page(at: p.indice) {
                        Miniatura(pagina: pagina, giro: p.giro, rotulo: p.indice == i ? "\(i + 1)" : tr("\(i + 1), antes \(p.indice + 1)"), elegida: elegidas.contains(p.id), destino: destino == p.id)
                            .onTapGesture { escoger(p.id) }
                            .accessibilityAddTraits(elegidas.contains(p.id) ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { escoger(p.id) }
                            .draggable(p.id.uuidString)
                            .dropDestination(for: String.self) { ids, _ in
                                soltar(ids.first.flatMap(UUID.init), antesDe: p.id)
                                return true
                            } isTargeted: { destino = $0 ? p.id : destino == p.id ? nil : destino }
                    }
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if doc == nil, falla == nil { Espera(leyendo: url).id(url) } }
        .focusable(interactions: .edit)
        .focused($enPaginas)
        .focusEffectDisabled()
        .onKeyPress(keys: [.delete, .deleteForward, "\u{7F}"]) { _ in
            if sePuedeQuitar { quitar() }
            return .handled
        }
        .background(Estilo.superficie, in: RoundedRectangle(cornerRadius: Estilo.radio))
        .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(Estilo.linea))
    }

    private func abrir() async {
        guard let url else { return }
        do {
            let d = try await abrirAparte(url)
            // Mientras se leía, la persona pudo escoger otro.
            if !Task.isCancelled, self.url == url { (doc, orden) = (d, (0..<d.pageCount).map { PaginaPuesta(indice: $0) }) }
        } catch { if !Task.isCancelled, self.url == url { falla = error.localizedDescription } }
    }

    /// Un clic escoge o suelta una página. Con mayúsculas escoge todas las que hay en medio.
    private func escoger(_ id: UUID) {
        enPaginas = true
        if NSEvent.modifierFlags.contains(.shift), let u = ultima, let a = orden.firstIndex(where: { $0.id == u }), let b = orden.firstIndex(where: { $0.id == id }) {
            elegidas.formUnion(orden[min(a, b)...max(a, b)].map(\.id))
        } else if elegidas.contains(id) {
            elegidas.remove(id)
        } else {
            elegidas.insert(id)
        }
        ultima = id
    }

    private func cambiar(_ nuevo: [PaginaPuesta]) {
        guard nuevo != orden else { return }
        anteriores.append(orden)
        orden = nuevo
    }

    private func girar(_ g: Int) {
        cambiar(orden.map { p in
            var q = p
            if elegidas.contains(p.id) { q.giro = (p.giro + g + 360) % 360 }
            return q
        })
    }

    private func mover(_ paso: Int) {
        var o = orden
        for i in paso < 0 ? Array(o.indices) : o.indices.reversed() where elegidas.contains(o[i].id) {
            let j = i + paso
            if o.indices.contains(j), !elegidas.contains(o[j].id) { o.swapAt(i, j) }
        }
        cambiar(o)
    }

    private func soltar(_ id: UUID?, antesDe otro: UUID) {
        guard let id, id != otro else { return }
        // Si la página arrastrada está escogida, se mueven todas las escogidas.
        let mueve = elegidas.contains(id) ? elegidas : [id]
        guard !mueve.contains(otro) else { return }
        let van = orden.filter { mueve.contains($0.id) }, quedan = orden.filter { !mueve.contains($0.id) }
        let hacia = orden.firstIndex { $0.id == otro }! > orden.firstIndex { $0.id == id }! ? 1 : 0
        let i = quedan.firstIndex { $0.id == otro }! + hacia
        cambiar(Array(quedan[..<i]) + van + Array(quedan[i...]))
    }

    private func quitar() {
        cambiar(orden.filter { !elegidas.contains($0.id) })
        elegidas = []
    }

    private func extraer() {
        guard let url else { return }
        let (o, d) = (orden.filter { elegidas.contains($0.id) }, modelo.destino)
        modelo.trabajo.correr { _ in try Paginas.extraer(url, o, en: d) }
    }
}

struct Miniatura: View {
    let pagina: PDFPage
    let giro: Int
    let rotulo: String
    let elegida: Bool
    let destino: Bool
    @State private var imagen: NSImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let imagen { Image(nsImage: imagen).resizable().scaledToFit().rotationEffect(.degrees(Double(giro))).border(Estilo.linea) }
            }
            .frame(width: 118, height: 118)
            Text(rotulo).font(.letra(12)).monospacedDigit().foregroundStyle(elegida ? Estilo.acento : Estilo.suave)
        }
        .padding(8)
        .background(elegida || destino ? Estilo.acentoSuave : Color.clear, in: RoundedRectangle(cornerRadius: Estilo.radio))
        .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(elegida || destino ? Estilo.acento : Color.clear))
        .contentShape(Rectangle())
        .task(id: ObjectIdentifier(pagina)) { imagen = pagina.thumbnail(of: NSSize(width: 236, height: 236), for: .cropBox) }
    }
}
