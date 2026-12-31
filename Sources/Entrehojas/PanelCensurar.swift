import Nucleo
import PDFKit
import SwiftUI

/// Lo que va marcado para censurar: lo que la persona marcó y lo que la app encontró.
struct CensuraEnCurso {
    var aMano: [Marca] = []
    /// Nulo mientras no se haya buscado.
    var hallazgos: [Hallazgo]?
    var quitados: Set<Hallazgo.Lugar> = []

    func quedan(_ h: Hallazgo) -> [Hallazgo.Lugar] { h.lugares.filter { !quitados.contains($0) } }

    var zonas: [Marca] {
        aMano + (hallazgos ?? []).flatMap(quedan).map { Marca(pagina: $0.pagina, rect: $0.rect, clase: .censuraDeTexto) }
    }

    var porPagina: [Int: [CGRect]] { Dictionary(grouping: zonas, by: \.pagina).mapValues { $0.map(\.rect) } }

    /// Quita lo que esté marcado en un punto.
    mutating func quitar(_ pagina: Int, _ p: CGPoint) {
        if let i = aMano.lastIndex(where: { $0.pagina == pagina && $0.rect.contains(p) }) {
            aMano.remove(at: i)
        } else {
            quitados.formUnion((hallazgos ?? []).flatMap(\.lugares).filter { $0.pagina == pagina && $0.rect.contains(p) })
        }
    }
}

/// Lo marcado en cada archivo de la lista. Con varios archivos, solo se censuran los que la persona revisó.
struct CensuraPorArchivo {
    private var cada: [URL: CensuraEnCurso] = [:]
    var clases = Set(DatoPersonal.allCases)
    var enTodos = false
    var revisados: Set<URL> = []
    /// Los que no se pudieron leer al buscar, por ejemplo porque tienen contraseña.
    var noAbren: Set<URL> = []

    subscript(u: URL?) -> CensuraEnCurso {
        get { u.flatMap { cada[$0] } ?? CensuraEnCurso() }
        set { if let u { cada[u] = newValue } }
    }
}

struct PanelCensurar: View {
    @Binding var t: CensuraPorArchivo
    @Binding var url: URL?
    let doc: PDFDocument?
    let urls: [URL]
    let irA: (Int) -> Void
    @State private var buscado = ""
    @State private var nota = ""
    @State private var busqueda: Task<Void, Never>?
    @State private var va = 0

    private var c: CensuraEnCurso {
        get { t[url] }
        nonmutating set { t[url] = newValue }
    }

    var body: some View {
        if urls.count > 1 {
            Campo(nombre: tr("Qué se censura"), ayuda: t.enTodos ? tr("Busca en todos a la vez. Después revisa cada uno, porque solo se censuran los revisados.") : nil) {
                Picker("", selection: $t.enTodos) {
                    Text("Solo este PDF").tag(false)
                    Text("Los \(urls.count) PDF de la lista").tag(true)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
            .disabled(busqueda != nil)
            // Va arriba para que el botón no se mueva al pasar de un archivo a otro.
            if t.enTodos, let url { revision(url) }
        }
        Campo(nombre: tr("Buscar datos personales"), ayuda: resumen) {
            LazyVGrid(columns: [GridItem(.fixed(142), spacing: 4, alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(DatoPersonal.allCases, id: \.self) { d in
                    Toggle(d.nombre, isOn: Binding { t.clases.contains(d) } set: { if $0 { t.clases.insert(d) } else { t.clases.remove(d) } })
                }
            }
            if busqueda != nil, donde.count > 1 {
                HStack(spacing: 8) {
                    Button("Cancelar") { busqueda?.cancel() }.buttonStyle(BotonSimple())
                    Text("Buscando, \(va) de \(donde.count)").monospacedDigit().foregroundStyle(Estilo.suave)
                }
            } else {
                Button(busqueda != nil ? tr("Buscando") : t.enTodos ? tr("Buscar en todos") : tr("Buscar"), action: buscarDatos).buttonStyle(BotonSimple()).disabled(busqueda != nil || t.clases.isEmpty)
            }
        }
        if let h = c.hallazgos, !h.isEmpty { lista(h) }
        Campo(nombre: t.enTodos ? tr("Marcar un texto en todos los PDF") : tr("Marcar un texto en todo el documento"), ayuda: nota) {
            HStack {
                TextField("Nombre, número o frase", text: $buscado).onSubmit(buscar)
                Button("Marcar", action: buscar).buttonStyle(BotonSimple()).disabled(buscado.isEmpty || busqueda != nil)
            }
        }
        Text("También puedes arrastrar sobre la página para marcar una zona. Un clic en una zona marcada la quita.").foregroundStyle(Estilo.suave)
        HStack {
            Text(c.zonas.isEmpty ? "Sin zonas marcadas" : c.zonas.count == 1 ? "1 zona marcada" : "\(c.zonas.count) zonas marcadas").monospacedDigit()
            Spacer()
            Button("Quitar todas") { c = CensuraEnCurso() }.buttonStyle(BotonSimple()).disabled(c.zonas.isEmpty)
        }
        Text("La copia pierde también lo que está por fuera de la parte visible de las páginas, los metadatos, los adjuntos y las etiquetas de accesibilidad, porque pueden repetir lo censurado.").font(.letra(12)).foregroundStyle(Estilo.suave)
            .onDisappear { busqueda?.cancel() }
    }

    private var resumen: String? {
        guard let h = c.hallazgos else { return nil }
        return h.isEmpty ? tr("No se encontró ninguno. Si es un escaneado, usa primero Reconocer texto.")
            : tr("Quita la marca de los que no quieras censurar. La búsqueda puede dejar pasar alguno, así que revisa las páginas.")
    }

    private func lista(_ h: [Hallazgo]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(DatoPersonal.allCases.filter { d in h.contains { $0.clase == d } }, id: \.self) { d in
                    Text(d.nombre).font(.letra(11.5, .medium)).foregroundStyle(Estilo.suave).padding(.top, 8).padding(.bottom, 2)
                    ForEach(h.filter { $0.clase == d }) { x in fila(x) }
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 8)
        }
        .frame(height: min(260, Double(h.count) * 26 + Double(Set(h.map(\.clase)).count) * 26 + 8))
        .background(Estilo.superficie, in: RoundedRectangle(cornerRadius: Estilo.radio))
        .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(Estilo.linea))
    }

    private func fila(_ x: Hallazgo) -> some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding { !c.quedan(x).isEmpty } set: { if $0 { c.quitados.subtract(x.lugares) } else { c.quitados.formUnion(x.lugares) } }) {
                Text(x.texto).lineLimit(1).truncationMode(.middle).help(x.texto)
            }
            Spacer(minLength: 4)
            Button { irA(x.lugares[0].pagina) } label: {
                Text(x.lugares.count == 1 ? "pág. \(x.lugares[0].pagina + 1)" : "pág. \(x.lugares[0].pagina + 1), \(x.lugares.count) veces").font(.letra(11.5)).monospacedDigit().foregroundStyle(Estilo.acento)
            }
            .buttonStyle(.plain)
        }
        .frame(height: 26)
    }

    private func revision(_ url: URL) -> some View {
        let ya = t.revisados.contains(url)
        return Campo(nombre: tr("Revisión"), ayuda: cuenta) {
            Button(ya ? "Marcar como no revisado" : siguiente == nil ? "Revisado" : "Revisado, ver el siguiente") {
                if ya { t.revisados.remove(url) } else {
                    t.revisados.insert(url)
                    if let siguiente { self.url = siguiente }
                }
            }
            .buttonStyle(BotonSimple()).disabled(busqueda != nil || doc == nil)
        }
    }

    /// El que sigue en la lista sin revisar, y si ya no hay más abajo, el primero que falte.
    private var siguiente: URL? {
        guard let url, let i = urls.firstIndex(of: url) else { return nil }
        return (urls[(i + 1)...] + urls[..<i]).first { !t.revisados.contains($0) && !t.noAbren.contains($0) }
    }

    private var cuenta: String {
        let r = tr("Revisados \(urls.filter(t.revisados.contains).count) de \(urls.count)."), no = urls.filter(t.noAbren.contains)
        return no.isEmpty ? r : r + " " + tr("No se pudieron leer: \(no.map(\.lastPathComponent).joined(separator: ", ")).")
    }

    /// Dónde se busca: en el archivo abierto o en todos los de la lista.
    private var donde: [URL] { t.enTodos ? urls : [url].compactMap { $0 } }

    /// Busca en cada archivo sin detener la ventana. Lo que se encuentra en un archivo ya revisado obliga a revisarlo otra vez.
    private func enCada<T: Sendable>(_ leer: @escaping @Sendable (URL) throws -> T, _ poner: @escaping (URL, T) -> Void, alFinal: @escaping () -> Void = {}) {
        let todos = donde
        va = 0
        busqueda = Task {
            for u in todos {
                if Task.isCancelled { break }
                do {
                    poner(u, try await Task.detached { try autoreleasepool { try leer(u) } }.value)
                    t.noAbren.remove(u)
                } catch { t.noAbren.insert(u) }
                va += 1
            }
            busqueda = nil
            alFinal()
        }
    }

    private func buscarDatos() {
        let clases = t.clases
        enCada({ try DatosPersonales.buscar($0, clases) }) { u, h in
            (t[u].hallazgos, t[u].quitados) = (h, [])
            t.revisados.remove(u)
        }
    }

    private func buscar() {
        guard !t.enTodos else { return buscarEnTodos() }
        let texto = buscado
        nota = ""
        enCada({ try Censurar.buscar(texto, en: $0) }) { u, r in
            let nuevas = agregar(r, a: u)
            nota = nuevas.isEmpty ? (r.isEmpty ? tr("No aparece en el texto. Si es un escaneado, márcalo a mano.") : tr("Ya estaba marcado.")) : tr("Zonas nuevas: \(nuevas.count). Páginas donde aparece: \(r.count).")
        }
    }

    /// Marca en un archivo lo que no estaba marcado.
    private func agregar(_ r: [Int: [CGRect]], a u: URL?) -> [Marca] {
        let puestas = t[u].zonas
        let nuevas = r.sorted { $0.key < $1.key }.flatMap { i, rects in rects.map { Marca(pagina: i, rect: $0, clase: .censuraDeTexto) } }.filter { !puestas.contains($0) }
        t[u].aMano += nuevas
        return nuevas
    }

    private func buscarEnTodos() {
        let texto = buscado
        var zonas = 0, archivos = 0
        nota = ""
        enCada({ try Censurar.buscar(texto, en: $0) }) { u, r in
            let n = agregar(r, a: u).count
            guard n > 0 else { return }
            (zonas, archivos) = (zonas + n, archivos + 1)
            t.revisados.remove(u)
        } alFinal: {
            nota = zonas == 0 ? tr("No hay nada nuevo que marcar. En un escaneado, usa primero Reconocer texto.") : tr("Zonas nuevas: \(zonas). Archivos donde aparece: \(archivos).")
        }
    }
}
