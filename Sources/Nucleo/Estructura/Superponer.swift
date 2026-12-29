import CoreGraphics
import Foundation

extension DocPDF {
    /// Dibuja encima o debajo del contenido de cada página sin tocar lo que ya tiene.
    ///
    /// Así se conservan los enlaces, los formularios y el texto. `dibujar` recibe el tamaño de la página
    /// como se ve, con el origen abajo a la izquierda, y la posición de la página en la lista.
    func superponer(en paginas: [Int], debajo: Bool = false, dibujar: (CGContext, CGSize, Int) throws -> Void) throws {
        guard !paginas.isEmpty else { return }
        let datos = NSMutableData()
        guard let consumidor = CGDataConsumer(data: datos), let ctx = CGContext(consumer: consumidor, mediaBox: nil, nil) else {
            throw ErrorPDF("No se pudo preparar el dibujo.")
        }
        for (i, p) in paginas.enumerated() {
            let t = tamanoVisible(p)
            var caja = CGRect(origin: .zero, size: t)
            ctx.beginPage(mediaBox: &caja)
            try dibujar(ctx, t, i)
            ctx.endPage()
        }
        ctx.closePDF()

        let capa = try DocPDF(datos as Data), capas = capa.paginas()
        var mapa: [Int: Int] = [:]
        for (i, p) in paginas.enumerated() {
            let t = tamanoVisible(p)
            let recursos = importar(capa.obtener(capas[i]).diccionario?["Resources"] ?? .dic([:]), de: capa, mapa: &mapa)
            let forma = agregar(DocPDF.flujoComprimido([
                "Type": .nombre("XObject"), "Subtype": .nombre("Form"), "BBox": .rect(CGRect(origin: .zero, size: t)),
                "Matrix": .matriz(deVistaAPagina(p)), "Resources": recursos,
            ], capa.contenido(capas[i])))
            let nombre = agregarRecurso(p, "XObject", .ref(forma), prefijo: "Capa")
            agregarContenido(p, Data("q /\(nombre) Do Q\n".utf8), debajo: debajo)
        }
    }

    /// Pone un objeto en los recursos de la página y devuelve el nombre con el que se usa.
    func agregarRecurso(_ pagina: Int, _ clase: String, _ o: Obj, prefijo: String) -> String {
        var recursos = resolver(obtener(pagina).diccionario?["Resources"]).diccionario ?? [:]
        var grupo = resolver(recursos[clase]).diccionario ?? [:], i = 1
        while grupo["\(prefijo)\(i)"] != nil { i += 1 }
        grupo["\(prefijo)\(i)"] = o
        recursos[clase] = .dic(grupo)
        editarDic(pagina) { $0["Resources"] = .dic(recursos) }
        return "\(prefijo)\(i)"
    }

    func agregarContenido(_ pagina: Int, _ nuevo: Data, debajo: Bool = false) {
        let actual = obtener(pagina).diccionario?["Contents"]
        var partes = resolver(actual).lista ?? []
        if partes.isEmpty, let actual, resolver(actual).comoFlujo != nil { partes = [actual] }
        let pieza = Obj.ref(agregar(DocPDF.flujoComprimido([:], nuevo)))
        if debajo {
            partes.insert(pieza, at: 0)
        } else {
            // El contenido original puede dejar abiertos cambios de posición o de color: se cierran antes de seguir.
            var abiertos = 0
            for op in Contenido.leer(contenido(pagina)) {
                if op.nombre == "q" { abiertos += 1 } else if op.nombre == "Q" { abiertos = max(0, abiertos - 1) }
            }
            let cierre = String(repeating: "Q ", count: abiertos + 1)
            partes.insert(.ref(agregar(.flujo(Flujo(dic: [:], datos: Data("q\n".utf8))))), at: 0)
            partes.append(.ref(agregar(.flujo(Flujo(dic: [:], datos: Data("\n\(cierre)\n".utf8))))))
            partes.append(pieza)
        }
        editarDic(pagina) { $0["Contents"] = .arreglo(partes) }
    }

    /// Cambia todo el contenido de una página.
    func reemplazarContenido(_ pagina: Int, _ datos: Data) {
        let n = agregar(DocPDF.flujoComprimido([:], datos))
        editarDic(pagina) { $0["Contents"] = .ref(n) }
    }
}
