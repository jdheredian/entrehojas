import Foundation
import PDFKit
import Testing
@testable import Nucleo

/// Lo que se hace por grupos de archivos o con una lista de Excel.
@Suite struct GruposTests {
    /// Un Excel como los que guarda Excel, con las celdas vacías por fuera y los textos en su lista aparte.
    static func excel(_ t: Taller, _ nombre: String, celdas: String, textos: [String], formatos: String = "", estilos: String = "<xf numFmtId=\"0\"/>") async throws -> URL {
        let d = t.carpeta.appendingPathComponent("dentro-\(nombre)"), fm = FileManager.default, x = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\""
        try fm.createDirectory(at: d.appendingPathComponent("xl/worksheets"), withIntermediateDirectories: true)
        try fm.createDirectory(at: d.appendingPathComponent("xl/_rels"), withIntermediateDirectories: true)
        for (ruta, s) in [
            ("workbook.xml", "<workbook \(x) xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Datos\" sheetId=\"4\" r:id=\"rId7\"/></sheets></workbook>"),
            ("_rels/workbook.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId7\" Target=\"worksheets/sheet4.xml\"/></Relationships>"),
            ("sharedStrings.xml", "<sst \(x)>\(textos.map { "<si>\($0)</si>" }.joined())</sst>"),
            ("styles.xml", "<styleSheet \(x)><numFmts>\(formatos)</numFmts><cellXfs>\(estilos)</cellXfs></styleSheet>"),
            ("worksheets/sheet4.xml", "<worksheet \(x)><sheetData>\(celdas)</sheetData></worksheet>"),
        ] { try s.write(to: d.appendingPathComponent("xl/\(ruta)"), atomically: true, encoding: .utf8) }
        let u = t.carpeta.appendingPathComponent(nombre), p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        (p.arguments, p.currentDirectoryURL) = (["-q", "-r", u.path, "xl"], d)
        try p.run()
        p.waitUntilExit()
        return u
    }

    @Test func leerListas() async throws {
        let t = try Taller()
        #expect(Tabla.csv(Data("\u{FEFF}Nombre;Ciudad\r\n\"Pérez; Ana\";\"dijo \"\"hola\"\"\"\r\n\r\nLuis;Cali".utf8)) == [["Nombre", "Ciudad"], ["Pérez; Ana", "dijo \"hola\""], [""], ["Luis", "Cali"]])
        let antiguo = try t.escribir("viejo.csv", "a,ñ\n1,2".data(using: .windowsCP1252)!)
        #expect(try await Tabla.leer(antiguo) == [["a", "ñ"], ["1", "2"]])
        await #expect(throws: ErrorPDF("nada.csv está vacío.")) { try await Tabla.leer(try t.escribir("nada.csv", Data(" \n;\n".utf8))) }

        let x = try await Self.excel(t, "datos [1].xlsx", celdas: """
        <row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c><c r="D1" t="inlineStr"><is><t>Valor</t></is></c></row>
        <row r="3"><c r="A3"><v>1.023456789E9</v></c><c r="B3" s="1"><v>46387</v></c><c r="C3" s="2"><v>42</v></c><c r="D3" s="3"><v>1491000</v></c><c r="E3" s="4"><v>0.125</v></c><c r="F3" t="b"><v>1</v></c><c r="G3"><v>1.5</v></c></row>
        """, textos: ["<t>Cédula</t>", "<r><t>Có</t></r><r><t>digo</t></r>"], formatos: "<numFmt numFmtId=\"170\" formatCode=\"00000\"/>",
        estilos: "<xf numFmtId=\"0\"/><xf numFmtId=\"14\"/><xf numFmtId=\"170\"/><xf numFmtId=\"3\"/><xf numFmtId=\"10\"/>")
        let es = Idioma.deLaApp == .es
        #expect(try await Tabla.leer(x) == [["Cédula", "", "Código", "Valor", "", "", ""], ["1023456789", es ? "31/12/2026" : "12/31/2026", "00042", es ? "1.491.000" : "1,491,000", es ? "12,50%" : "12.50%", tr("Sí"), es ? "1,5" : "1.5"]])
        await #expect(throws: ErrorPDF.self) { try await Tabla.leer(try t.escribir("falso.xlsx", Data("no es un zip".utf8))) }
    }

    @Test func unirPorCarpetas() async throws {
        let t = try Taller(), fm = FileManager.default
        var urls: [URL] = []
        for (c, hojas) in [("Cliente A", ["uno", "dos"]), ("Cliente B", ["tres"])] {
            let d = t.carpeta.appendingPathComponent(c)
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            for h in hojas {
                let u = d.appendingPathComponent("\(h).pdf")
                try fm.moveItem(at: try t.numerado(h, 1), to: u)
                urls.append(u)
            }
        }
        var o = Opciones()
        o.unirPorCarpeta = true
        // El orden es el de la lista, aunque los archivos de una carpeta no estén seguidos.
        let r = try await Ejecutor.correr(.unir, [urls[1], urls[2], urls[0]], o, en: nil)
        #expect(r.archivos.map(\.lastPathComponent) == ["Cliente A (unido).pdf", "Cliente B (unido).pdf"])
        #expect(r.archivos.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == t.carpeta.standardizedFileURL })
        #expect(r.archivos.map(textos) == [["Hoja 1 de dos", "Hoja 1 de uno"], ["Hoja 1 de tres"]])
        // Si un PDF no abre, su carpeta no sale incompleta y las demás sí salen.
        try Data("no soy un pdf, solo texto suelto".utf8).write(to: urls[0].deletingLastPathComponent().appendingPathComponent("malo.pdf"))
        let s = try await Ejecutor.correr(.unir, urls + [urls[0].deletingLastPathComponent().appendingPathComponent("malo.pdf")], o, en: nil)
        #expect(s.archivos.map(\.lastPathComponent) == ["Cliente B (unido) 2.pdf"] && s.fallas.count == 1 && s.avisos[0].contains("malo.pdf"))
    }

    @Test func unaClavePorArchivo() async throws {
        let t = try Taller(), xs = try ["Ana Pérez", "LUIS", "c", "d"].map { try t.numerado($0, 1) }, claves = ["1023", "abc 9", "igual", "otra"]
        var o = Opciones()
        o.listaClaves = try t.escribir("claves.csv", Data("Archivo,Contraseña\nana pérez.pdf,\(claves[0])\nluis,\(claves[1])\nd,\(claves[2])\nd,\(claves[3])\nsobra,x\n".utf8))
        #expect(try await Contrasena.sinClave(xs, en: o.listaClaves!) == [xs[2], xs[3]])
        let r = try await Ejecutor.correr(.proteger, xs, o, en: nil)
        #expect(r.archivos.count == 2 && zip(r.archivos, claves).allSatisfy { PDFDocument(url: $0)!.unlock(withPassword: $1) && !PDFDocument(url: $0)!.unlock(withPassword: claves[3]) })
        #expect(r.fallas == [Falla(archivo: xs[2], mensaje: "c.pdf no está en la lista de contraseñas."), Falla(archivo: xs[3], mensaje: "d.pdf está en la lista con dos contraseñas distintas.")])
        o.listaClaves = try t.escribir("sola.csv", Data("ana\nluis\n".utf8))
        await #expect(throws: ErrorPDF.self) { try await Ejecutor.correr(.proteger, xs, o, en: nil) }
    }

    @Test func censurarVarios() async throws {
        let t = try Taller(), xs = try ["a", "b"].map { n in try t.pdf("\(n).pdf", [Taller.texto("Secreto de \(n)", 72, 700), Taller.texto("Queda \(n)", 72, 700)]) }
        let zonas = xs.map { u in (url: u, zonas: Censurar.buscar("secreto", en: PDFDocument(url: u)!)) }
        let r = try await Ejecutor.censurar(zonas, en: nil)
        #expect(r.archivos.map(\.lastPathComponent) == ["a (censurado).pdf", "b (censurado).pdf"] && r.avisos.count == 1)
        for (u, n) in zip(r.archivos, ["a", "b"]) {
            #expect(!textos(u).joined().contains("Secreto") && textos(u)[1] == "Queda \(n)")
        }
        // Los que falta revisar no se tocan y quedan en la lista de los que faltan.
        let s = try await Ejecutor.censurar([zonas[0]], sinRevisar: [xs[1]], en: nil)
        #expect(s.archivos.map(\.lastPathComponent) == ["a (censurado) 2.pdf"] && s.fallas.map(\.archivo) == [xs[1]] && s.avisos.count == 2)
    }

    @Test func leerSubcarpetas() throws {
        let t = try Taller(), fm = FileManager.default
        for r in ["b.pdf", "a 10.PDF", "a 2.pdf", "nota.txt", ".oculto.pdf", "Mes 10/x.pdf", "Mes 2/y.pdf", "Mes 2/Anexos/z.pdf", "App.app/dentro.pdf", "carpeta.pdf/w.pdf"] {
            let u = t.carpeta.appendingPathComponent(r)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: u)
        }
        #expect(Archivos.dentro(de: t.carpeta, ["pdf"]).map(\.lastPathComponent) == ["a 2.pdf", "a 10.PDF", "b.pdf", "w.pdf", "y.pdf", "z.pdf", "x.pdf"])
        #expect(Archivos.dentro(de: t.carpeta.appendingPathComponent("no está"), ["pdf"]).isEmpty)
    }

    @Test func firmarVarios() async throws {
        let t = try Taller(), a = try t.numerado("a", 3), b = try t.numerado("b", 1), doc = PDFDocument(url: b)!
        doc.page(at: 0)!.setBounds(CGRect(x: 0, y: 0, width: 306, height: 396), for: .mediaBox)
        let chico = try t.escribir("chico.pdf", doc.dataRepresentation()!), zona = CGRect(x: 300, y: 100, width: 200, height: 60)
        /// La parte de la página donde quedó tinta, de 0 a 1.
        func tinta(_ u: URL, _ i: Int, antes: URL) -> CGRect {
            let firmado = PDFDocument(url: u)!, limpio = PDFDocument(url: antes)!
            let x = Imagenes.pagina(firmado.page(at: i)!, ppp: 72)!, y = Imagenes.pagina(limpio.page(at: i)!, ppp: 72)!
            let m = DocPDF.pixeles(x, gris: true)!, n = DocPDF.pixeles(y, gris: true)!
            let k = m.indices.filter { abs(Int(m[$0]) - Int(n[$0])) > 40 }
            guard !k.isEmpty else { return .null }
            let xs = k.map { Double($0 % x.width) / Double(x.width) }, ys = k.map { 1 - Double($0 / x.width) / Double(x.height) }
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }
        let r = try await Ejecutor.firmar([a, chico], zona: zona, en: 2, de: a, enLaUltima: true, .nombre("Ana"), certificado: nil, carpeta: nil)
        #expect(r.archivos.count == 2 && tinta(r.archivos[0], 0, antes: a).isNull)
        let parte = CGRect(x: 300.0 / 612, y: 100.0 / 792, width: 200.0 / 612, height: 60.0 / 792).insetBy(dx: -0.01, dy: -0.01)
        let (x, y) = (tinta(r.archivos[0], 2, antes: a), tinta(r.archivos[1], 0, antes: chico))
        #expect(!x.isNull && !y.isNull)
        #expect(parte.contains(x) && parte.contains(y), "\(parte) \(x) \(y)")
        #expect(abs(x.midX - y.midX) < 0.01 && abs(x.midY - y.midY) < 0.01, "\(x) \(y)")
        let s = try await Ejecutor.firmar([a, chico], zona: zona, en: 2, de: a, enLaUltima: false, .nombre("Ana"), certificado: nil, carpeta: nil)
        #expect(s.archivos.count == 1 && s.fallas == [Falla(archivo: chico, mensaje: "chico.pdf no tiene la página 3.")])
    }

    @Test func llenarConUnaLista() async throws {
        let t = try Taller(), a = try t.numerado("Acta", 1), doc = PDFDocument(url: a)!
        for (i, n) in ["Nombre", "Cédula", "Nota"].enumerated() { Formularios.agregar(.texto, a: doc, pagina: 0, zona: CGRect(x: 72, y: 600 - Double(i) * 40, width: 200, height: 20), nombre: n) }
        Formularios.agregar(.casilla, a: doc, pagina: 0, zona: CGRect(x: 72, y: 460, width: 14, height: 14), nombre: "Acepta")
        Formularios.campos(doc).first { $0.fieldName == "Nota" }!.maximumLength = 5
        Formularios.campos(doc).first { $0.fieldName == "Nota" }!.widgetStringValue = "fija"
        let campos = LlenarConLista.campos(doc), tabla = try await Tabla.leer(try t.escribir("lista.csv", Data("NOMBRE;cedula;acepta;Texto\nAna Pérez;52.123;sí;larguísimo\nLuis/Gil;79;no;\n;80;quizás;ok\n".utf8)))
        #expect(campos.map(\.nombre) == ["Nombre", "Cédula", "Nota", "Acepta"])
        var mapa = LlenarConLista.emparejar(campos, tabla[0])
        #expect(mapa == ["Nombre": 0, "Cédula": 1, "Acepta": 2])
        mapa["Nota"] = 3
        let r = try LlenarConLista.crear(doc.dataRepresentation()!, tabla, mapa, nombre: 0, aplanar: false, origen: a, en: nil)
        #expect(r.archivos.map(\.lastPathComponent) == ["Acta Ana Pérez.pdf", "Acta Luis-Gil.pdf", "Acta 3.pdf"])
        #expect(r.archivos[0].deletingLastPathComponent().lastPathComponent == "Acta (llenos)")
        let leidos = r.archivos.map { u in Dictionary(uniqueKeysWithValues: Formularios.campos(PDFDocument(url: u)!).map { ($0.fieldName!, $0.widgetFieldType == .button ? "\($0.buttonWidgetState == .onState)" : $0.widgetStringValue ?? "") }) }
        #expect(leidos[0]["Nombre"] == "Ana Pérez" && leidos[0]["Cédula"] == "52.123" && leidos[0]["Acepta"] == "true")
        #expect(leidos[1]["Nota"] == "fija" && leidos[1]["Acepta"] == "false")
        #expect(r.avisos.count == 1 && r.avisos[0].contains("2, 4 de la lista"))
        let planos = try LlenarConLista.crear(doc.dataRepresentation()!, tabla, mapa, nombre: nil, aplanar: true, origen: a, en: nil)
        #expect(planos.archivos.map(\.lastPathComponent) == ["Acta 1.pdf", "Acta 2.pdf", "Acta 3.pdf"] && textos(planos.archivos[1])[0].contains("Luis/Gil"))
        #expect(throws: ErrorPDF.self) { try LlenarConLista.crear(doc.dataRepresentation()!, [tabla[0]], mapa, nombre: nil, aplanar: true, origen: a, en: nil) }
    }

    /// Un listado de 80 letras por renglón, relleno con espacios. Con una letra alta y los renglones pegados, PDFKit junta un renglón lleno con el que sigue.
    private func listado(_ t: Taller, _ renglones: [String]) throws -> URL {
        try t.pdf("listado.pdf", [{ c in
            for (i, r) in renglones.enumerated() { Taller.texto(r.padding(toLength: 80, withPad: " ", startingAt: 0), 16.6, 763 - 12 * Double(i), 12, "Monaco")(c) }
        }])
    }

    @Test func unDatoPartidoEnDosRenglonesSeCensuraCompleto() async throws {
        let t = try Taller()
        let a = try listado(t, ["Extracto del mes de noviembre", "Para confirmar la entrega de los paquetes llame antes del viernes al 310 555 010", "2", "", "en horas de oficina. Los datos vecinos se quedan.",
                                "Correo ana.prueba@ejemplo.org y nada más"])
        let h = try DatosPersonales.buscar(a, Set(DatoPersonal.allCases))
        let tel = try #require(h.first { $0.clase == .telefonos })
        #expect(tel.texto.filter(\.isNumber) == "3105550102", "\(tel.texto)")
        let porDato = Dictionary(grouping: h.flatMap(\.lugares), by: \.pagina).mapValues { $0.map(\.rect) }
        let escrito = Censurar.buscar("310 555 010 2", en: PDFDocument(url: a)!)
        for zonas in [porDato, escrito] {
            let r = try Censurar.aplicar(a, zonas, en: t.carpeta), s = textos(r.archivos[0])[0], letras = s.filter { !$0.isWhitespace }
            #expect(!letras.contains("310555010") && letras.contains("viernesalenhoras"), "\(s)")
            // Tampoco se borra lo que está al lado.
            for x in ["enhorasdeoficina.Losdatosvecinossequedan.", "Extractodelmesdenoviembre"] { #expect(letras.contains(x), "\(x) en \(s)") }
        }
    }
}
