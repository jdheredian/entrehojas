import Nucleo
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// El título de cada pantalla y una frase que dice qué hace.
struct Encabezado: View {
    let titulo: String
    let texto: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titulo).font(.letra(20, .semibold))
            Text(texto).foregroundStyle(Estilo.suave)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)
    }
}

extension Funcion {
    var explicacion: String {
        switch self {
        case .unir: tr("Junta varios PDF en uno, en el orden de la lista. Arrastra los archivos para cambiarlo.")
        case .dividir: tr("Separa un PDF en varios. Los archivos quedan juntos en una carpeta nueva.")
        case .organizar: tr("Arrastra las páginas para ordenarlas. Escoge una o varias para girarlas, quitarlas o sacarlas aparte.")
        case .girar: tr("Gira las mismas páginas en uno o en muchos PDF.")
        case .quitarPaginas: tr("Quita las mismas páginas en uno o en muchos PDF. También encuentra las que están en blanco.")
        case .recortar: tr("Marca en la página lo que quieres conservar.")
        case .editarTexto: tr("Cambia un renglón, o agrega texto, imágenes, formas y resaltados.")
        case .numerar: tr("Escribe el número en cada página.")
        case .marcaDeAgua: tr("Pone un texto o una imagen en todas las páginas.")
        case .formularios: tr("Llena los campos con un clic o agrega campos nuevos.")
        case .comparar: tr("Muestra qué texto cambió entre dos versiones de un documento.")
        case .imagenesAPdf: tr("Junta las imágenes en un PDF, una por página, en el orden de la lista.")
        case .officeAPdf: tr("Convierte documentos de Office. Usa LibreOffice, que se instala aparte.")
        case .htmlAPdf: tr("Convierte páginas guardadas en el equipo. No carga nada de internet.")
        case .pdfAWord: tr("Crea un documento de Word que se puede editar.")
        case .pdfAExcel: tr("Pasa las tablas del PDF a una hoja de cálculo.")
        case .pdfAPowerPoint: tr("Crea una presentación con una lámina por página.")
        case .pdfAImagenes: tr("Guarda cada página como imagen, o saca las imágenes que trae el PDF.")
        case .pdfAMarkdown: tr("Saca el texto con sus títulos y tablas. Usa Docling, que se instala aparte.")
        case .pdfAPdfA: tr("Crea una copia para archivo, con las fuentes incluidas. Usa Ghostscript, que se instala aparte.")
        case .comprimir: tr("Reduce el peso del PDF, sobre todo el de sus imágenes.")
        case .reparar: tr("Recupera un PDF que no abre o que perdió páginas.")
        case .ocr: tr("Deja buscar y copiar el texto de un documento escaneado.")
        case .proteger: tr("Pide una contraseña para abrir el PDF.")
        case .cambiarClave: tr("Guarda una copia con otra contraseña. Hay que saber la actual.")
        case .desbloquear: tr("Guarda una copia sin contraseña. Hay que saber la contraseña.")
        case .firmar: tr("Pon tu firma en la página. Con un certificado, la firma se puede verificar.")
        case .censurar: tr("Borra del archivo lo que marques. No se puede recuperar en la copia.")
        case .traducir: tr("Traduce el texto y conserva el diseño. La traducción la hace macOS en este equipo.")
        case .resumir: tr("Escribe un resumen con un modelo que corre en este equipo.")
        }
    }

    var verbo: String {
        switch self {
        case .unir: tr("Unir")
        case .dividir: tr("Dividir")
        case .girar: tr("Girar")
        case .quitarPaginas: tr("Quitar páginas")
        case .recortar: tr("Recortar")
        case .numerar: tr("Numerar")
        case .marcaDeAgua: tr("Poner marca")
        case .comprimir: tr("Comprimir")
        case .reparar: tr("Reparar")
        case .ocr: tr("Reconocer texto")
        case .proteger: tr("Poner contraseña")
        case .cambiarClave: tr("Cambiar contraseña")
        case .desbloquear: tr("Quitar contraseña")
        case .firmar: tr("Firmar")
        case .censurar: tr("Censurar")
        case .traducir: tr("Traducir")
        case .resumir: tr("Resumir")
        case .comparar: tr("Comparar")
        case .organizar, .editarTexto, .formularios: tr("Guardar")
        default: tr("Convertir")
        }
    }
}

/// La pantalla de las funciones que reciben archivos y no piden marcar nada en la página.
struct PantallaArchivos: View {
    let funcion: Funcion
    @Environment(Modelo.self) private var modelo

    private var motivo: String? {
        if [.pdfAWord, .pdfAExcel, .pdfAPowerPoint].contains(funcion), !Motor.incluido { return tr("Todavía no funciona. Falta incluir el motor de conversión en la app.") }
        return nil
    }

    /// El programa que le falta a esta función.
    private var falta: Externo? {
        let e: Externo? = switch funcion {
        case .officeAPdf: .libreOffice
        case .pdfAMarkdown: .docling
        case .pdfAPdfA: .ghostscript
        default: nil
        }
        return e.flatMap { Programas.app.ruta($0) == nil ? $0 : nil }
    }

    /// Al unir por carpetas basta con un archivo, porque cada carpeta da un PDF.
    private var minimo: Int { funcion == .unir && !modelo.opciones.unirPorCarpeta ? 2 : 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 16) {
                    Encabezado(titulo: funcion.nombre, texto: funcion.explicacion)
                    if let motivo {
                        Text(motivo).foregroundStyle(Estilo.error).textSelection(.enabled).layoutPriority(1)
                    }
                    if let falta { InstalarPrograma(e: falta, forma: .fila).layoutPriority(1) }
                    ListaArchivos(ordenable: funcion.junta, enTodos: !funcion.junta, porCarpeta: funcion == .unir && modelo.opciones.unirPorCarpeta)
                }
                if FormularioOpciones.tiene(funcion) {
                    ScrollView { FormularioOpciones(funcion: funcion, o: Bindable(modelo).opciones).padding(.vertical, 2) }
                        .frame(width: 270)
                        .scrollBounceBehavior(.basedOnSize)
                }
            }
            .padding(24)
            BarraAccion(verbo: funcion.verbo, activo: motivo == nil && falta == nil && modelo.utiles.count >= minimo) { modelo.correr(funcion) }
        }
    }
}

struct ListaArchivos: View {
    var ordenable = false
    /// La función hace lo mismo en cada archivo de la lista.
    var enTodos = false
    /// Los archivos de cada carpeta se numeran aparte.
    var porCarpeta = false
    @Environment(Modelo.self) private var modelo
    @State private var elegidos: Set<URL> = []
    @State private var encima = false

    var body: some View {
        @Bindable var modelo = modelo
        let utiles = modelo.utiles, sobran = modelo.archivos.count - utiles.count
        let puestos = lugares(utiles), carpetas = nombres(utiles)
        let fallas = if case .bien(let r) = modelo.trabajo.fin { r.fallas } else { [Falla]() }
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if utiles.isEmpty {
                    VStack(spacing: 10) {
                        Text("Arrastra aquí los archivos").font(.letra(15, .medium))
                        Text(enTodos ? "Con varios archivos o una carpeta, el cambio se hace en todos." : "También puedes arrastrar una carpeta. Se leen sus subcarpetas.").foregroundStyle(Estilo.suave)
                        Button("Escoger archivos…") { modelo.escogerArchivos() }.buttonStyle(BotonSimple())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(selection: $elegidos) {
                        ForEach(utiles, id: \.self) { u in
                            FilaArchivo(url: u, posicion: ordenable ? puestos[u] : nil, carpeta: carpetas[u.deletingLastPathComponent()], falla: fallas.first { $0.archivo == u }?.mensaje)
                        }
                            .onMove { de, a in
                                var x = utiles
                                x.move(fromOffsets: de, toOffset: a)
                                modelo.archivos = x + modelo.archivos.filter { !utiles.contains($0) }
                            }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .onDeleteCommand(perform: quitar)
                }
            }
            .background(encima ? Estilo.acentoSuave : Estilo.superficie, in: RoundedRectangle(cornerRadius: Estilo.radio))
            .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(encima ? Estilo.acento : Estilo.linea))
            .dropDestination(for: URL.self) { urls, _ in
                modelo.agregar(urls)
                return true
            } isTargeted: { encima = $0 }
            HStack(spacing: 8) {
                Button("Agregar…") { modelo.escogerArchivos() }.buttonStyle(BotonSimple())
                Button("Quitar", action: quitar).buttonStyle(BotonSimple()).disabled(elegidos.isEmpty)
                Button("Vaciar lista") { modelo.archivos = [] }.buttonStyle(BotonSimple()).disabled(utiles.isEmpty)
                Spacer()
                if modelo.leyendo {
                    Text("Leyendo la carpeta").foregroundStyle(Estilo.suave)
                } else if sobran > 0 {
                    Text(sobran == 1 ? "1 archivo no sirve para esta función" : "\(sobran) archivos no sirven para esta función").foregroundStyle(Estilo.suave)
                }
            }
            .disabled(modelo.trabajo.corriendo)
        }
    }

    /// El número de cada archivo en la lista, o dentro de su carpeta.
    private func lugares(_ urls: [URL]) -> [URL: Int] {
        let grupos = porCarpeta ? Ejecutor.porCarpeta(urls) : [urls]
        return grupos.reduce(into: [:]) { r, g in for (i, u) in g.enumerated() { r[u] = i + 1 } }
    }

    /// Cómo se dice cada carpeta cuando hay varias: desde donde empiezan a ser distintas, como "Cliente A/Anexos".
    private func nombres(_ urls: [URL]) -> [URL: String] {
        let todas = Set(urls.map { $0.deletingLastPathComponent() })
        guard todas.count > 1 else { return [:] }
        let partes = todas.map(\.pathComponents)
        let comun = partes.dropFirst().reduce(partes[0]) { a, b in zip(a, b).prefix { $0 == $1 }.map(\.0) }.count
        return Dictionary(uniqueKeysWithValues: todas.map { u in
            let resto = u.pathComponents.dropFirst(comun)
            return (u, resto.isEmpty ? u.lastPathComponent : resto.joined(separator: "/"))
        })
    }

    private func quitar() {
        modelo.archivos.removeAll { elegidos.contains($0) }
        elegidos = []
    }
}

struct FilaArchivo: View {
    let url: URL
    var posicion: Int?
    /// Se dice cuando la lista tiene archivos de varias carpetas.
    var carpeta: String?
    /// Por qué no se pudo procesar en el último trabajo.
    var falla: String?
    @State private var detalle = ""

    var body: some View {
        HStack(spacing: 10) {
            if let posicion { Text("\(posicion)").monospacedDigit().foregroundStyle(Estilo.suave).frame(width: 22, alignment: .trailing) }
            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if let carpeta { Text(carpeta).font(.letra(12)).foregroundStyle(Estilo.suave).lineLimit(1).truncationMode(.middle) }
            Spacer()
            Text(falla == nil ? detalle : tr("No se procesó")).font(.letra(12)).monospacedDigit().foregroundStyle(falla == nil ? Estilo.suave : Estilo.error).lineLimit(1).fixedSize()
        }
        .padding(.vertical, 3)
        .listRowBackground(Color.clear)
        .help(falla ?? url.path)
        .task(id: url) {
            let u = url
            detalle = await Task.detached {
                let peso = ((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize).map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                guard u.pathExtension.lowercased() == "pdf" else { return peso }
                guard let d = PDFDocument(url: u) else { return tr("No abre, \(peso)") }
                return d.isLocked ? tr("Con contraseña, \(peso)") : d.pageCount == 1 ? tr("1 página, \(peso)") : tr("\(d.pageCount) páginas, \(peso)")
            }.value
        }
    }
}

/// La franja de abajo: dónde se guarda, el botón principal y cómo va o cómo terminó el trabajo.
struct BarraAccion: View {
    let verbo: String
    let activo: Bool
    let accion: () -> Void
    @Environment(Modelo.self) private var modelo

    var body: some View {
        let t = modelo.trabajo
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if t.corriendo { EnCurso(trabajo: t) } else { fin(t.fin) }
            }
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .leading)
            Menu {
                Button("Junto al archivo original") { modelo.destino = nil }
                Button("Escoger carpeta…", action: escogerDestino)
            } label: {
                Text("Guardar en: \(modelo.destino?.lastPathComponent ?? tr("junto al original"))").font(.letra(12.5))
            }
            .fixedSize()
            .help(modelo.destino?.path ?? tr("Los resultados quedan en la carpeta de cada archivo"))
            Button(t.corriendo ? tr("Trabajando") : verbo, action: accion)
                .buttonStyle(BotonPrincipal())
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!activo || t.corriendo)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(Estilo.superficie)
        .overlay(alignment: .top) { Rectangle().fill(Estilo.linea).frame(height: 1) }
    }

    @ViewBuilder private func fin(_ fin: Trabajo.Fin?) -> some View {
        switch fin {
        case .bien(let r):
            HStack(spacing: 8) {
                Text(donde(r.archivos))
                    .font(.letra(13, .medium)).lineLimit(1).truncationMode(r.archivos.count == 1 ? .middle : .tail)
                if r.archivos.count == 1 { Button("Abrir") { NSWorkspace.shared.open(r.archivos[0]) }.buttonStyle(BotonSimple()) }
                Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting(r.archivos) }.buttonStyle(BotonSimple())
                if !r.fallas.isEmpty {
                    Button("Dejar solo los que faltan") {
                        modelo.archivos = r.fallas.map(\.archivo)
                        modelo.trabajo.fin = nil
                    }
                    .buttonStyle(BotonSimple())
                    .help("Quita de la lista los que ya se hicieron, por ejemplo para probar otra contraseña en los demás")
                } else if r.archivos.allSatisfy({ $0.pathExtension == "pdf" }) {
                    Button("Seguir con el resultado") {
                        modelo.archivos = r.archivos
                        modelo.trabajo.fin = nil
                    }
                    .buttonStyle(BotonSimple())
                }
            }
            if !r.avisos.isEmpty { Aviso(texto: r.avisos.joined(separator: " "), color: Estilo.suave) }
        case .mal(let s): Aviso(texto: s, color: Estilo.error)
        case nil: EmptyView()
        }
    }

    private func donde(_ archivos: [URL]) -> String {
        if archivos.count == 1 { return tr("Quedó en \(archivos[0].lastPathComponent)") }
        let carpetas = Set(archivos.map { $0.deletingLastPathComponent() })
        return carpetas.count == 1 ? tr("Quedaron \(archivos.count) archivos en \(carpetas.first!.lastPathComponent)") : tr("Quedaron \(archivos.count) archivos en \(carpetas.count) carpetas")
    }

    private func escogerDestino() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = tr("Guardar aquí")
        if p.runModal() == .OK { modelo.destino = p.url }
    }
}

/// Un mensaje que no cambia el tamaño de la franja. Si es largo, se lee completo con un clic.
struct Aviso: View {
    let texto: String
    let color: Color
    @State private var completo = false

    var body: some View {
        Button { completo = true } label: {
            Text(texto).font(.letra(12)).foregroundStyle(color).lineLimit(2).multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .help("Leer completo")
        .popover(isPresented: $completo) {
            ScrollView { Text(texto).font(.letra(13)).textSelection(.enabled).padding(16).frame(width: 420, alignment: .leading) }.frame(maxHeight: 300)
        }
    }
}

/// Menos de un segundo no dice nada. Después cuenta los segundos, y pasados diez dice cuánto falta.
struct EnCurso: View {
    let trabajo: Trabajo

    var body: some View {
        TimelineView(.periodic(from: trabajo.inicio, by: 1)) { c in
            let s = max(0, Int(c.date.timeIntervalSince(trabajo.inicio))), (h, t) = (trabajo.hecho, trabajo.total)
            HStack(spacing: 12) {
                if s >= 1 {
                    let falta = s > 10 && h > 0 && t > h ? max(1, s * (t - h) / h) : nil
                    Text(t <= 1 ? tr("Trabajando, \(s) s") : falta.map { tr("\(h) de \(t), \(s) s, faltan unos \($0) s") } ?? tr("\(h) de \(t), \(s) s")).monospacedDigit()
                    Button("Cancelar") { trabajo.cancelar() }.buttonStyle(BotonSimple())
                }
            }
        }
    }
}
