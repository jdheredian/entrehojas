import Foundation

/// Un PDF listo para dar sus páginas a otro. Aquí queda leído una sola vez lo que conecta unas páginas con otras.
struct Fuente {
    /// Un título del índice, con la página a la que lleva y los títulos que tiene adentro.
    struct Titulo {
        var dic: [String: Obj]
        var pagina: Int?
        var hijos: [Titulo]
    }

    let doc: DocPDF
    let paginas: [Int]
    let raiz: [String: Obj]
    /// Los sitios del documento que tienen nombre, como "capitulo.2".
    private(set) var destinos: [(nombre: Data, lugar: Obj)] = []
    private(set) var indice: [Titulo] = []
    /// Cómo se llama cada página, por ejemplo "iv", si el documento lo dice.
    private(set) var rotulos: [[String: Obj]] = []

    init(_ doc: DocPDF) {
        self.doc = doc
        paginas = doc.paginas()
        raiz = doc.obtener(doc.raiz).diccionario ?? [:]
        let propias = Set(paginas)

        // Un enlace puede decir "capitulo.2" en vez de la página. Se escribe la página, porque el nombre puede repetirse en otro PDF.
        func escrito(_ o: Obj?) -> Obj? {
            let x = doc.resolver(o)
            guard var a = (x.diccionario.map { doc.resolver($0["D"]) } ?? x).lista, let p = a.first else { return nil }
            if let i = p.comoEntero, paginas.indices.contains(i) {
                a[0] = .ref(paginas[i])
            } else if p.referencia.map(propias.contains) != true {
                return nil
            }
            return .arreglo(a)
        }
        for (k, v) in doc.resolver(raiz["Dests"]).diccionario ?? [:] {
            if let l = escrito(v) { destinos.append((Data(k.utf8), l)) }
        }
        for (k, v) in doc.parejas(doc.resolver(raiz["Names"]).diccionario?["Dests"], "Names") {
            if case .cadena(let d) = k, let l = escrito(v) { destinos.append((d, l)) }
        }
        let porNombre = Dictionary(destinos.map { ($0.nombre, $0.lugar) }) { a, _ in a }
        func lugar(_ o: Obj?) -> Obj? {
            switch doc.resolver(o) {
            case .cadena(let d): return porNombre[d]
            case .nombre(let n): return porNombre[Data(n.utf8)]
            default: return escrito(o)
            }
        }
        func fijar(_ d: [String: Obj]) -> [String: Obj] {
            var d = d
            if let x = d["Dest"] { d["Dest"] = lugar(x) }
            if var a = doc.resolver(d["A"]).diccionario, doc.resolver(a["S"]).comoNombre == "GoTo" {
                a["D"] = lugar(a["D"])
                a["SD"] = nil
                d["A"] = a["D"] == nil ? nil : .dic(a)
            }
            return d
        }

        for p in paginas {
            guard let notas = doc.resolver(doc.obtener(p).diccionario?["Annots"]).lista else { continue }
            let numeros = notas.filter { doc.resolver($0).diccionario != nil }.map { $0.referencia ?? doc.agregar($0) }
            doc.editarDic(p) { $0["Annots"] = .arreglo(numeros.map { .ref($0) }) }
            for n in numeros {
                doc.editarDic(n) {
                    $0 = fijar($0)
                    $0["P"] = .ref(p)
                }
            }
        }

        var vistos: Set<Int> = []
        func titulos(_ padre: [String: Obj]) -> [Titulo] {
            var r: [Titulo] = [], sigue = padre["First"]
            while let n = sigue?.referencia, vistos.insert(n).inserted, let d = doc.obtener(n).diccionario {
                let f = fijar(d)
                r.append(Titulo(dic: f.filter { ["Title", "C", "F", "Dest", "A", "Count"].contains($0.key) },
                                pagina: doc.llegada(f), hijos: titulos(d)))
                sigue = d["Next"]
            }
            return r
        }
        indice = titulos(doc.resolver(raiz["Outlines"]).diccionario ?? [:])

        let tramos = doc.parejas(raiz["PageLabels"], "Nums").compactMap { k, v in
            k.comoEntero.flatMap { n in doc.resolver(v).diccionario.map { (desde: n, dic: $0) } }
        }.sorted { $0.desde < $1.desde }
        if !tramos.isEmpty {
            rotulos = paginas.indices.map { i in
                guard let t = tramos.last(where: { $0.desde <= i }) else { return ["S": .nombre("D"), "St": .entero(i + 1)] }
                var d = t.dic.mapValues(doc.resolver)
                d["St"] = d["S"] == nil ? nil : .entero((d["St"]?.comoEntero ?? 1) + i - t.desde)
                return d
            }
        }
    }
}

/// Unir, quitar y ordenar páginas sin dañar lo que las conecta: los enlaces, el índice, los formularios y las capas.
extension DocPDF {
    /// Agrega al final las páginas dadas de otro PDF. Lo que llevaba a una página que no viene se queda por fuera.
    ///
    /// Con `adjuntos` trae los archivos que el PDF lleva adentro. Con `ficha` trae lo que lo describe, como su título y su autor.
    func sumar(_ f: Fuente, _ orden: [PaginaPuesta], adjuntos: Bool, ficha: Bool) {
        // Una página que no viene queda en 0, que en un PDF es un objeto vacío. Así nada de ella pasa al archivo nuevo.
        var mapa = Dictionary(uniqueKeysWithValues: f.paginas.map { ($0, 0) })
        let nuevas = orden.map { p in
            let n = agregar(.nulo)
            mapa[f.paginas[p.indice]] = n
            return n
        }
        func traer(_ o: Obj) -> Obj { importar(o, de: f.doc, mapa: &mapa) }

        for (p, n) in zip(orden, nuevas) {
            var d = f.doc.obtener(f.paginas[p.indice]).diccionario ?? [:]
            (d["Parent"], d["B"]) = (nil, nil)
            d["Rotate"] = .entero(((f.doc.resolver(d["Rotate"]).comoEntero ?? 0) + p.giro + 720) % 360)
            d = traer(.dic(d)).diccionario!
            d["Parent"] = .ref(arbol)
            cambiar(n, .dic(d))
            // Un enlace a una página que no viene deja de llevar a algún lado.
            for nota in lista(d["Annots"]).compactMap(\.referencia) where llegada(obtener(nota).diccionario ?? [:]) == 0 {
                editarDic(nota) { ($0["Dest"], $0["A"]) = (nil, nil) }
            }
        }
        editarDic(arbol) {
            $0["Kids"] = .arreglo(self.lista($0["Kids"]) + nuevas.map { .ref($0) })
            $0["Count"] = .entero(self.lista($0["Kids"]).count)
        }

        let acro = f.doc.resolver(f.raiz["AcroForm"]).diccionario?.filter { !["Fields", "XFA"].contains($0.key) }
        sumarCampos(acro.flatMap { traer(.dic($0)).diccionario }, nuevas)
        if let capas = traer(f.doc.resolver(f.raiz["OCProperties"])).diccionario { sumarCapas(capas) }
        sumarNombres("Dests", f.destinos.filter { mapa[$0.lugar.lista![0].referencia!] != 0 }.map { ($0.nombre, traer($0.lugar)) }, repetidos: false)
        if adjuntos {
            for clase in ["EmbeddedFiles", "JavaScript"] {
                let xs = f.doc.parejas(f.doc.resolver(f.raiz["Names"]).diccionario?[clase], "Names")
                sumarNombres(clase, xs.compactMap { k, v in if case .cadena(let d) = k { (d, traer(v)) } else { nil } }, repetidos: true)
            }
        }

        let completo = Set(orden.map(\.indice)).count == f.paginas.count
        func poner(_ xs: [Fuente.Titulo]) -> [Int] {
            xs.compactMap { t in
                let n = agregar(.nulo), hijos = poner(t.hijos), viene = t.pagina.map { mapa[$0] != 0 }
                // Un título se queda si su página viene o si adentro tiene alguno que viene.
                guard viene ?? completo || !hijos.isEmpty else { return nil }
                var d = t.dic
                if viene == false { (d["Dest"], d["A"]) = (nil, nil) }
                d = traer(.dic(d)).diccionario!
                if viene == false, let primero = obtener(hijos[0]).diccionario { (d["Dest"], d["A"]) = (primero["Dest"], primero["A"]) }
                cambiar(n, .dic(d))
                encadenar(hijos, en: n)
                return n
            }
        }
        let titulos = poner(f.indice)
        if !titulos.isEmpty {
            let indice = obtener(raiz).diccionario?["Outlines"]?.referencia ?? agregar(.dic(["Type": .nombre("Outlines"), "Count": .entero(1)]))
            editarDic(raiz) { $0["Outlines"] = .ref(indice) }
            encadenar(hermanos(indice) + titulos, en: indice)
        }

        guard ficha else { return }
        // Las etiquetas de accesibilidad repiten el texto de las páginas, así que solo pasan si no se quitó ninguna.
        let claves = ["Lang", "Metadata", "OutputIntents", "PageLayout", "PageMode", "ViewerPreferences"]
            + (completo ? ["MarkInfo", "StructTreeRoot"] : []) + (adjuntos ? ["AF"] : [])
        for k in claves { if let v = f.raiz[k].map(traer) { editarDic(raiz) { $0[k] = v } } }
        if let info = f.doc.trailer["Info"].map(traer) { editarTrailer { $0["Info"] = info } }
        if !f.rotulos.isEmpty {
            var tramos: [Obj] = [], previo: [String: Obj]?
            for (i, p) in orden.enumerated() {
                let d = f.rotulos[p.indice]
                var sigue = previo
                if let n = previo?["St"]?.comoEntero { sigue?["St"] = .entero(n + 1) }
                if sigue != d { tramos += [.entero(i), traer(.dic(d))] }
                previo = d
            }
            editarDic(raiz) { $0["PageLabels"] = .dic(["Nums": .arreglo(tramos)]) }
        }
    }

    // MARK: Partes del catálogo

    private var arbol: Int { obtener(raiz).diccionario!["Pages"]!.referencia! }

    private func lista(_ o: Obj?) -> [Obj] { resolver(o).lista ?? [] }

    /// La página a la que lleva un enlace o un título, que ya la tiene escrita. Es 0 si la página no vino.
    func llegada(_ d: [String: Obj]) -> Int? {
        let a = resolver(d["A"]).diccionario
        return lista(d["Dest"] ?? (a?["S"]?.comoNombre == "GoTo" ? a?["D"] : nil)).first?.referencia
    }

    /// Las parejas de un árbol de nombres o de números, en su orden.
    func parejas(_ arbol: Obj?, _ clase: String) -> [(Obj, Obj)] {
        var r: [(Obj, Obj)] = [], vistos: Set<Int> = []
        func bajar(_ o: Obj) {
            if let n = o.referencia, !vistos.insert(n).inserted { return }
            let d = resolver(o).diccionario ?? [:], xs = lista(d[clase])
            for i in stride(from: 0, to: xs.count - 1, by: 2) { r.append((resolver(xs[i]), xs[i + 1])) }
            lista(d["Kids"]).forEach(bajar)
        }
        if let arbol { bajar(arbol) }
        return r
    }

    private func hermanos(_ padre: Int) -> [Int] {
        var r: [Int] = [], sigue = obtener(padre).diccionario?["First"]?.referencia
        while let n = sigue {
            r.append(n)
            sigue = obtener(n).diccionario?["Next"]?.referencia
        }
        return r
    }

    /// Escribe el orden de los títulos de un mismo nivel. El que estaba cerrado sigue cerrado.
    private func encadenar(_ hijos: [Int], en padre: Int) {
        var visibles = 0
        for (i, n) in hijos.enumerated() {
            editarDic(n) {
                $0["Parent"] = .ref(padre)
                $0["Prev"] = i > 0 ? .ref(hijos[i - 1]) : nil
                $0["Next"] = i + 1 < hijos.count ? .ref(hijos[i + 1]) : nil
                visibles += 1 + max(0, $0["Count"]?.comoEntero ?? 0)
            }
        }
        editarDic(padre) {
            $0["First"] = hijos.first.map { .ref($0) }
            $0["Last"] = hijos.last.map { .ref($0) }
            $0["Count"] = hijos.isEmpty ? nil : .entero(($0["Count"]?.comoEntero ?? 1) > 0 ? visibles : -visibles)
        }
    }

    /// Agrega nombres a la lista del documento. Con `repetidos`, el que ya existe entra con un número al final.
    private func sumarNombres(_ clase: String, _ nuevos: [(Data, Obj)], repetidos: Bool) {
        guard !nuevos.isEmpty else { return }
        var todos = resolver(obtener(raiz).diccionario?["Names"]).diccionario ?? [:], xs: [Data: Obj] = [:]
        for (k, v) in parejas(todos[clase], "Names") { if case .cadena(let d) = k { xs[d] = v } }
        for (k, v) in nuevos {
            var nombre = k, i = 2
            while repetidos, xs[nombre] != nil, case .cadena(let d) = Obj.texto("\(Obj.cadena(k).texto ?? "") (\(i))") { (nombre, i) = (d, i + 1) }
            if xs[nombre] == nil { xs[nombre] = v }
        }
        let orden = xs.keys.sorted { $0.lexicographicallyPrecedes($1) }
        todos[clase] = .dic(["Names": .arreglo(orden.flatMap { [.cadena($0), xs[$0]!] })])
        editarDic(raiz) { $0["Names"] = .dic(todos) }
    }

    /// Deja en el formulario solo los campos que se ven en las páginas nuevas.
    private func sumarCampos(_ acro: [String: Obj]?, _ nuevas: [Int]) {
        var visibles: Set<Int> = [], superiores: [Int] = [], vistos: Set<Int> = [], vivos: Set<Int> = []
        for n in nuevas.flatMap({ lista(obtener($0).diccionario?["Annots"]) }).compactMap(\.referencia) {
            guard var d = obtener(n).diccionario, d["Subtype"]?.comoNombre == "Widget" else { continue }
            visibles.insert(n)
            var arriba = n, vueltas = 0
            while let p = d["Parent"]?.referencia, let padre = obtener(p).diccionario, vueltas < 50 { (arriba, d, vueltas) = (p, padre, vueltas + 1) }
            if vistos.insert(arriba).inserted { superiores.append(arriba) }
        }
        func podar(_ n: Int, _ nivel: Int) -> Bool {
            let hijos = lista(obtener(n).diccionario?["Kids"]).compactMap(\.referencia)
            let quedan = nivel < 50 ? hijos.filter { podar($0, nivel + 1) } : []
            if quedan.count < hijos.count { editarDic(n) { $0["Kids"] = .arreglo(quedan.map { .ref($0) }) } }
            guard visibles.contains(n) || !quedan.isEmpty else { return false }
            vivos.insert(n)
            return true
        }
        for n in superiores { _ = podar(n, 0) }
        guard let acro, !superiores.isEmpty else { return }

        var suma = resolver(obtener(raiz).diccionario?["AcroForm"]).diccionario ?? [:]
        // Dos campos con el mismo nombre comparten su valor, así que el segundo recibe otro nombre.
        var usados = Set(lista(suma["Fields"]).compactMap { resolver(resolver($0).diccionario?["T"]).texto })
        for n in superiores {
            editarDic(n) {
                for k in ["DA", "Q"] where $0[k] == nil { $0[k] = acro[k] }
                guard let t = self.resolver($0["T"]).texto else { return }
                var nombre = t, i = 2
                while usados.contains(nombre) { (nombre, i) = ("\(t) (\(i))", i + 1) }
                if nombre != t { $0["T"] = .texto(nombre) }
            }
        }
        for n in superiores { if let t = resolver(obtener(n).diccionario?["T"]).texto { usados.insert(t) } }

        suma["Fields"] = .arreglo(lista(suma["Fields"]) + superiores.map { .ref($0) })
        let calculos = lista(suma["CO"]) + lista(acro["CO"]).filter { $0.referencia.map(vivos.contains) ?? false }
        suma["CO"] = calculos.isEmpty ? nil : .arreglo(calculos)
        var recursos = resolver(suma["DR"]).diccionario ?? [:]
        for (clase, v) in resolver(acro["DR"]).diccionario ?? [:] {
            guard let grupo = resolver(v).diccionario else { continue }
            recursos[clase] = .dic((resolver(recursos[clase]).diccionario ?? [:]).merging(grupo) { a, _ in a })
        }
        suma["DR"] = recursos.isEmpty ? nil : .dic(recursos)
        for k in ["DA", "SigFlags"] where suma[k] == nil { suma[k] = acro[k] }
        if resolver(acro["NeedAppearances"]) == .booleano(true) { suma["NeedAppearances"] = .booleano(true) }
        editarDic(raiz) { $0["AcroForm"] = .dic(suma) }
    }

    /// Junta las capas. Una capa apagada en su documento sigue apagada, para que no aparezca algo que no se veía.
    private func sumarCapas(_ x: [String: Obj]) {
        let capas = lista(x["OCGs"])
        guard !capas.isEmpty, var d = resolver(x["D"]).diccionario else { return }
        if resolver(d["BaseState"]).comoNombre == "OFF" {
            let encendidas = lista(d["ON"])
            d["OFF"] = .arreglo(capas.filter { !encendidas.contains($0) })
        }
        (d["BaseState"], d["ON"]) = (nil, nil)
        let suma = resolver(obtener(raiz).diccionario?["OCProperties"]).diccionario ?? [:], previo = resolver(suma["D"]).diccionario ?? [:]
        for k in ["OFF", "Order", "AS", "RBGroups", "Locked"] {
            let xs = lista(previo[k]) + lista(d[k])
            d[k] = xs.isEmpty ? nil : .arreglo(xs)
        }
        editarDic(raiz) { $0["OCProperties"] = .dic(["OCGs": .arreglo(self.lista(suma["OCGs"]) + capas), "D": .dic(d)]) }
    }
}
