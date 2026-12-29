import Nucleo
import PDFKit
import SwiftUI

/// Lo que va marcado para censurar: lo que la persona marcó y lo que la app encontró.
struct CensuraEnCurso {
    var aMano: [Marca] = []
    var clases = Set(DatoPersonal.allCases)
    /// Nulo mientras no se haya buscado.
    var hallazgos: [Hallazgo]?
    var quitados: Set<Hallazgo.Lugar> = []

    func quedan(_ h: Hallazgo) -> [Hallazgo.Lugar] { h.lugares.filter { !quitados.contains($0) } }

    var zonas: [Marca] {
        aMano + (hallazgos ?? []).flatMap(quedan).map { Marca(pagina: $0.pagina, rect: $0.rect, clase: .censuraDeTexto) }
    }

    /// Quita lo que esté marcado en un punto.
    mutating func quitar(_ pagina: Int, _ p: CGPoint) {
        if let i = aMano.lastIndex(where: { $0.pagina == pagina && $0.rect.contains(p) }) {
            aMano.remove(at: i)
        } else {
            quitados.formUnion((hallazgos ?? []).flatMap(\.lugares).filter { $0.pagina == pagina && $0.rect.contains(p) })
        }
    }
}

struct PanelCensurar: View {
    @Binding var c: CensuraEnCurso
    let url: URL?
    let doc: PDFDocument?
    let irA: (Int) -> Void
    @State private var buscado = ""
    @State private var nota = ""
    @State private var buscando = false

    var body: some View {
        Campo(nombre: tr("Buscar datos personales"), ayuda: resumen) {
            LazyVGrid(columns: [GridItem(.fixed(142), spacing: 4, alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(DatoPersonal.allCases, id: \.self) { d in
                    Toggle(d.nombre, isOn: Binding { c.clases.contains(d) } set: { if $0 { c.clases.insert(d) } else { c.clases.remove(d) } })
                }
            }
            Button(buscando ? "Buscando" : "Buscar", action: buscarDatos).buttonStyle(BotonSimple()).disabled(buscando || c.clases.isEmpty)
        }
        if let h = c.hallazgos, !h.isEmpty { lista(h) }
        Campo(nombre: tr("Marcar un texto en todo el documento"), ayuda: nota) {
            HStack {
                TextField("Nombre, número o frase", text: $buscado).onSubmit(buscar)
                Button("Marcar", action: buscar).buttonStyle(BotonSimple()).disabled(buscado.isEmpty)
            }
        }
        Text("También puedes arrastrar sobre la página para marcar una zona. Un clic en una zona marcada la quita.").foregroundStyle(Estilo.suave)
        HStack {
            Text(c.zonas.isEmpty ? "Sin zonas marcadas" : c.zonas.count == 1 ? "1 zona marcada" : "\(c.zonas.count) zonas marcadas").monospacedDigit()
            Spacer()
            Button("Quitar todas") { (c.aMano, c.hallazgos, c.quitados) = ([], nil, []) }.buttonStyle(BotonSimple()).disabled(c.zonas.isEmpty)
        }
        Text("La copia pierde también los metadatos, los adjuntos y las etiquetas de accesibilidad, porque pueden repetir lo censurado.").font(.letra(12)).foregroundStyle(Estilo.suave)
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

    private func buscarDatos() {
        guard let url else { return }
        let clases = c.clases
        buscando = true
        Task {
            let h = try? await Task.detached { try DatosPersonales.buscar(url, clases) }.value
            (c.hallazgos, c.quitados, buscando) = (h ?? [], [], false)
        }
    }

    private func buscar() {
        guard let doc else { return }
        let r = Censurar.buscar(buscado, en: doc), puestas = c.zonas
        let nuevas = r.sorted { $0.key < $1.key }.flatMap { i, rects in rects.map { Marca(pagina: i, rect: $0, clase: .censuraDeTexto) } }.filter { !puestas.contains($0) }
        c.aMano += nuevas
        nota = nuevas.isEmpty ? (r.isEmpty ? tr("No aparece en el texto. Si es un escaneado, márcalo a mano.") : tr("Ya estaba marcado.")) : tr("Zonas nuevas: \(nuevas.count). Páginas donde aparece: \(r.count).")
    }
}
