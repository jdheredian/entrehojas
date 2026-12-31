import Nucleo
import PDFKit
import SwiftUI

struct PantallaComparar: View {
    @Environment(Modelo.self) private var modelo
    @State private var antes: URL?
    @State private var despues: URL?
    @State private var docs: (PDFDocument, PDFDocument)?
    @State private var c: Comparar.Comparacion?
    @State private var ir: (Int?, Int?) = (nil, nil)
    @State private var falla: String?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Encabezado(titulo: Funcion.comparar.nombre, texto: Funcion.comparar.explicacion)
                if modelo.utiles.count < 2 {
                    Text("Agrega los dos PDF que quieres comparar.").foregroundStyle(Estilo.suave)
                    ListaArchivos(ordenable: true)
                } else {
                    HStack(spacing: 16) {
                        Text("Antes")
                        SelectorArchivo(url: $antes)
                        Text("Después")
                        SelectorArchivo(url: $despues)
                    }
                    if let falla { Text(falla).foregroundStyle(Estilo.error) }
                    if let c, let docs {
                        HStack(spacing: 12) {
                            LienzoPDF(documento: docs.0, marcas: marcas(c.quitado, .quitado), irA: ir.0)
                            LienzoPDF(documento: docs.1, marcas: marcas(c.agregado, .agregado), irA: ir.1)
                            lista(c).frame(width: 280)
                        }
                    } else if falla == nil {
                        Espera { tr("Comparando, \($0) s") }.id([antes, despues])
                    } else {
                        Color.clear
                    }
                }
            }
            .padding(24)
            BarraAccion(verbo: tr("Guardar informe"), activo: c != nil) {
                guard let antes, let despues, let c else { return }
                let d = modelo.destino
                modelo.trabajo.correr { _ in try Comparar.informe(antes, despues, c, en: d) }
            }
        }
        .onChange(of: modelo.utiles, initial: true) {
            let u = modelo.utiles
            if antes == nil || !u.contains(antes!) { antes = u.first }
            if despues == nil || !u.contains(despues!) || despues == antes { despues = u.first { $0 != antes } }
        }
        .task(id: [antes, despues]) { await comparar() }
    }

    private func comparar() async {
        (c, docs, falla, ir) = (nil, nil, nil, (nil, nil))
        guard let antes, let despues, antes != despues else { return }
        do {
            async let a = abrirAparte(antes), b = abrirAparte(despues)
            let d = try await (a, b)
            let r = try await Task.detached { try Comparar.comparar(antes, despues) }.valorCancelable()
            // Mientras se leían, la persona pudo escoger otros.
            if !Task.isCancelled, (antes, despues) == (self.antes, self.despues) { (docs, c) = (d, r) }
        } catch { if !Task.isCancelled { falla = error.localizedDescription } }
    }

    private func marcas(_ z: [Int: [CGRect]], _ clase: Marca.Clase) -> [Marca] {
        z.sorted { $0.key < $1.key }.flatMap { i, rs in rs.map { Marca(pagina: i, rect: $0, clase: clase) } }
    }

    private func lista(_ c: Comparar.Comparacion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(c.diferencias.isEmpty ? "El texto es igual" : c.diferencias.count == 1 ? "1 cambio en el texto" : "\(c.diferencias.count) cambios en el texto").font(.letra(13, .medium)).monospacedDigit()
            if !c.visuales.isEmpty {
                Text("Se ven distintas aunque el texto es igual: \(c.visuales.map { String($0 + 1) }.joined(separator: ", ")).").foregroundStyle(Estilo.suave)
            }
            List(c.diferencias) { d in
                Button { ir = (d.paginaAntes ?? d.paginaDespues, d.paginaDespues ?? d.paginaAntes) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        if !d.antes.isEmpty { Text("Antes: \(d.antes)").lineLimit(3) }
                        if !d.despues.isEmpty { Text("Después: \(d.despues)").lineLimit(3) }
                        Text("Página \((d.paginaDespues ?? d.paginaAntes ?? 0) + 1)").font(.letra(12)).foregroundStyle(Estilo.suave)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
}
