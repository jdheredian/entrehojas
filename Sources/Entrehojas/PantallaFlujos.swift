import Nucleo
import SwiftUI

/// Varios pasos seguidos sobre los mismos archivos, guardados con un nombre.
struct PantallaFlujos: View {
    @Environment(Modelo.self) private var modelo
    @State private var elegido: UUID?
    @State private var clave = ""
    @State private var porBorrar = false

    var body: some View {
        let i = modelo.flujos.firstIndex { $0.id == elegido }
        VStack(spacing: 0) {
            if modelo.utiles.isEmpty {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 16) {
                        encabezado
                        ListaArchivos(ordenable: true)
                    }
                    pasos(i).frame(width: 330)
                }
                .padding(24)
            } else {
                ConVistaPrevia(pedido: pedido(i)) {
                    encabezado.fixedSize(horizontal: false, vertical: true)
                    ListaArchivos(ordenable: true).frame(height: 190)
                    pasos(i)
                }
            }
            BarraAccion(verbo: tr("Correr flujo"), activo: i != nil && !modelo.flujos[i!].pasos.isEmpty && !modelo.utiles.isEmpty) {
                guard let i else { return }
                let (f, u, k, d) = (modelo.flujos[i], modelo.utiles, clave, modelo.destino)
                for p in f.pasos { if let e = Programas.app.falta(p.funcion) { return modelo.trabajo.terminar(.falta(p.funcion, e)) } }
                modelo.trabajo.correr { try await Ejecutor.correr(f, u, clave: k, en: d, $0) }
            }
        }
        .onAppear { if elegido == nil { elegido = modelo.flujos.first?.id } }
        .onChange(of: elegido) { porBorrar = false }
    }

    private var encabezado: some View { Encabezado(titulo: tr("Flujos de trabajo"), texto: tr("Hace varios pasos seguidos con un solo clic. Por ejemplo, unir, numerar y comprimir.")) }

    private func pedido(_ i: Int?) -> Muestra.Pedido {
        let f = i.map { modelo.flujos[$0] }, juntos = f?.pasos.contains { $0.funcion.junta } ?? false
        var p = Muestra.Pedido(flujo: f, urls: juntos ? modelo.utiles : [modelo.alaVista].compactMap { $0 })
        p.opciones.clave = clave
        return p
    }

    private func pasos(_ i: Int?) -> some View {
        @Bindable var modelo = modelo
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Picker("Flujo", selection: $elegido) {
                        if modelo.flujos.isEmpty { Text("Sin flujos").tag(UUID?.none) }
                        ForEach(modelo.flujos) { Text($0.nombre).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    Button("Nuevo") {
                        let f = Flujograma(nombre: tr("Flujo \(modelo.flujos.count + 1)"), pasos: [])
                        modelo.flujos.append(f)
                        elegido = f.id
                    }
                    .buttonStyle(BotonSimple())
                }
                if let aviso = modelo.avisoFlujos { Text(aviso).foregroundStyle(Estilo.error) }
                if let i { editor($modelo.flujos[i]) } else { Text("Crea un flujo con Nuevo y agrégale los pasos.").foregroundStyle(Estilo.suave) }
            }
            .padding(.vertical, 2)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func editor(_ f: Binding<Flujograma>) -> some View {
        Campo(nombre: tr("Nombre"), ayuda: tr("También se agrega al nombre del archivo.")) { TextField("", text: f.nombre).textFieldStyle(.roundedBorder) }
        ForEach(f.pasos) { p in
            let n = f.wrappedValue.pasos.firstIndex { $0.id == p.wrappedValue.id } ?? 0
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text("\(n + 1). \(p.wrappedValue.funcion.nombre)").font(.letra(13, .medium))
                    Spacer()
                    Button("Subir") { f.wrappedValue.pasos.swapAt(n, n - 1) }.disabled(n == 0)
                    Button("Quitar") { f.wrappedValue.pasos.remove(at: n) }
                }
                .buttonStyle(BotonSimple())
                if let e = Programas.app.falta(p.wrappedValue.funcion) { InstalarPrograma(e: e) }
                if FormularioOpciones.tiene(p.wrappedValue.funcion, enFlujo: true) { FormularioOpciones(funcion: p.wrappedValue.funcion, o: p.opciones, enFlujo: true) }
            }
            .padding(12)
            .background(Estilo.superficie, in: RoundedRectangle(cornerRadius: Estilo.radio))
            .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(Estilo.linea))
        }
        Menu("Agregar paso") {
            ForEach(Funcion.encadenables) { x in Button(x.nombre) { f.wrappedValue.pasos.append(Paso(x)) } }
        }
        .fixedSize()
        if f.wrappedValue.pasos.contains(where: { [.proteger, .desbloquear].contains($0.funcion) }) {
            Campo(nombre: tr("Contraseña"), ayuda: tr("Se pide cada vez y no se guarda.")) { SecureField("", text: $clave).textFieldStyle(.roundedBorder) }
        }
        HStack {
            if porBorrar {
                Text("¿Borrar \(f.wrappedValue.nombre)?").lineLimit(1)
                Button("Cancelar") { porBorrar = false }.keyboardShortcut(.cancelAction)
                Button("Borrar") {
                    let id = f.wrappedValue.id
                    elegido = modelo.flujos.first { $0.id != id }?.id
                    modelo.flujos.removeAll { $0.id == id }
                }
            } else {
                Button("Borrar flujo") { porBorrar = true }
            }
        }
        .buttonStyle(BotonSimple())
    }
}
