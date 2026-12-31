import CoreText
import Foundation
import PDFKit
import Testing
@testable import Nucleo

@Suite struct EstructuraTests {
    static func mezcla(_ t: Taller) throws -> URL {
        try t.pdf("mezcla.pdf", [{ ctx in
            Taller.texto("Cuenta 0123 a nombre de Persona Ficticia", 72, 700)(ctx)
            Taller.texto("Este renglón se queda", 72, 680, 12, "Times New Roman")(ctx)
            ctx.draw(Taller.foto(900, 900), in: CGRect(x: 72, y: 200, width: 300, height: 300))
        }])
    }

    @Test(arguments: [true, false]) func leerYEscribirDejaTodoIgual(compacto: Bool) throws {
        let t = try Taller(), a = try Self.mezcla(t)
        let b = try t.escribir("b.pdf", try DocPDF(Data(contentsOf: a)).escribir(compacto: compacto))
        #expect(textos(b) == textos(a))
        #expect(try DocPDF(Data(contentsOf: b)).paginas().count == 1)
        let i = try #require(Imagenes.pagina(PDFDocument(url: a)!.page(at: 0)!, ppp: 72)), j = try #require(Imagenes.pagina(PDFDocument(url: b)!.page(at: 0)!, ppp: 72))
        #expect(DocPDF.pixeles(i, gris: false) == DocPDF.pixeles(j, gris: false))
    }

    @Test func censurarBorraElTexto() throws {
        let t = try Taller(), a = try Self.mezcla(t)
        let zonas = try Censurar.buscar("persona ficticia", en: a)
        #expect(zonas[0]?.count == 1)
        let r = try Censurar.aplicar(a, zonas, en: nil), s = textos(r.archivos[0])[0]
        #expect(!s.contains("Persona") && !s.contains("Ficticia"))
        #expect(s.contains("Cuenta 0123 a nombre de") && s.contains("Este renglón se queda"))
        #expect(r.avisos.count == 1, "No debía hacer falta volver la página una imagen")
    }

    @Test func censurarBorraLosPuntosDeLaImagen() throws {
        let t = try Taller(), a = try Self.mezcla(t)
        let r = try Censurar.aplicar(a, [0: [CGRect(x: 72, y: 200, width: 150, height: 300)]], en: nil)
        let doc = try DocPDF(Data(contentsOf: r.archivos[0]))
        let fotos = doc.numeros.compactMap { doc.obtener($0).comoFlujo }.filter { $0.dic["Subtype"]?.comoNombre == "Image" }
        #expect(fotos.count == 1, "La foto original no puede seguir en el archivo")
        let p = [UInt8](DocPDF.pixeles(try #require(doc.imagen(fotos[0])), gris: true)!)
        #expect((0..<900).allSatisfy { p[$0 * 900 + 200] < 12 })
        #expect(p[450 * 900 + 800] > 60)
    }

    /// Lo que esconde un recorte se borra aunque no se haya marcado, también en las páginas donde no se marcó nada.
    @Test func censurarBorraLoQueEscondeUnRecorte() throws {
        let t = try Taller()
        func hoja(_ i: Int) -> (CGContext) -> Void {
            { ctx in
                Taller.texto("Se ve la hoja \(i) con el dato marcado", 72, 600)(ctx)
                Taller.texto("Escondido arriba \(i)", 72, 760)(ctx)
                Taller.texto("Escondido abajo \(i)", 72, 40)(ctx)
                Taller.texto("Media palabra", 72, 98, 12)(ctx)
                ctx.fill(CGRect(x: 300, y: 740, width: 40, height: 40))
                ctx.stroke(CGRect(x: 150, y: 250, width: 100, height: 0.1))
                ctx.draw(Taller.foto(400, 400), in: CGRect(x: 350, y: 20, width: 160, height: 160))
            }
        }
        let a = try t.pdf("a.pdf", [hoja(1), hoja(2)]), conNota = PDFDocument(url: a)!
        for (y, texto) in [(745.0, "Nota escondida"), (400, "Nota a la vista")] {
            let n = PDFAnnotation(bounds: CGRect(x: 400, y: y, width: 100, height: 20), forType: .freeText, withProperties: nil)
            n.contents = texto
            conNota.page(at: 1)!.addAnnotation(n)
        }
        #expect(conNota.write(to: a))
        // Se ve de 100 a 700 puntos de alto.
        let b = try Paginas.recortar(a, CGRect(x: 0, y: 100.0 / 792, width: 1, height: 600.0 / 792), solo: nil, en: nil).archivos[0]
        #expect(try Censurar.buscar("escondido", en: b).isEmpty)
        let r = try Censurar.aplicar(b, try Censurar.buscar("dato", en: b), en: nil)
        #expect(r.avisos.count == 2 && r.avisos[1].contains("por fuera"), "\(r.avisos)")

        // Se abre el resultado con la página completa, que es como lo lee otro programa.
        let doc = try DocPDF(Data(contentsOf: r.archivos[0]))
        for p in doc.paginas() { doc.editarDic(p) { $0["CropBox"] = nil } }
        let entero = try t.escribir("entero.pdf", doc.escribir()), s = textos(entero)
        for (i, x) in s.enumerated() {
            #expect(!x.contains("Escondido") && x.contains("Se ve la hoja \(i + 1) con el") && x.contains("Media palabra"), "\(x)")
        }
        let completo = PDFDocument(url: entero)!, antes = PDFDocument(url: b)!, despues = PDFDocument(url: r.archivos[0])!
        #expect(completo.page(at: 1)!.annotations.compactMap(\.contents) == ["Nota a la vista"])
        #expect(!String(decoding: try DocPDF(Data(contentsOf: r.archivos[0])).escribir(compacto: false), as: UTF8.self).contains("Nota escondida"))
        // De la foto solo quedan los puntos que se ven, y el cuadro de arriba ya no está.
        let img = try #require(Imagenes.pagina(completo.page(at: 1)!, ppp: 72)), p = [UInt8](DocPDF.pixeles(img, gris: true)!)
        func punto(_ x: Int, _ y: Int) -> UInt8 { p[(791 - y) * img.width + x] }
        #expect(punto(430, 60) > 250 && punto(430, 140) < 240 && punto(320, 760) > 250)
        // Lo que se ve queda igual, salvo lo censurado.
        let x = [UInt8](DocPDF.pixeles(Imagenes.pagina(antes.page(at: 1)!, ppp: 72)!, gris: true)!), y = [UInt8](DocPDF.pixeles(Imagenes.pagina(despues.page(at: 1)!, ppp: 72)!, gris: true)!)
        let distintos = x.indices.filter { abs(Int(x[$0]) - Int(y[$0])) > 24 && !(90...110).contains($0 / 612) }.count
        #expect(x.count == y.count && distintos < 20, "Cambian \(distintos) puntos")
    }

    /// Una página sin nada por fuera queda como estaba.
    @Test func censurarNoTocaLasDemasPaginas() throws {
        let t = try Taller(), a = try t.numerado("a", 3)
        let r = try Censurar.aplicar(a, [1: [CGRect(x: 70, y: 695, width: 40, height: 20)]], en: nil), antes = try DocPDF(Data(contentsOf: a)), despues = try DocPDF(Data(contentsOf: r.archivos[0]))
        for i in [0, 2] { #expect(antes.contenido(antes.paginas()[i]) == despues.contenido(despues.paginas()[i])) }
        #expect(r.avisos.count == 1 && textos(r.archivos[0]) == ["Hoja 1 de a", "de a", "Hoja 3 de a"], "\(textos(r.archivos[0]))")
    }

    @Test func editarCambiaSoloEseRenglon() throws {
        let t = try Taller(), a = try Self.mezcla(t), rs = try EditarTexto.renglones(a, pagina: 0)
        #expect(rs.map(\.texto) == ["Cuenta 0123 a nombre de Persona Ficticia", "Este renglón se queda"])
        let r = try EditarTexto.aplicar(a, [.init(pagina: 0, renglon: rs[0], nuevo: "Cuenta cerrada en 2026")], [.init(pagina: 0, punto: CGPoint(x: 72, y: 100), texto: "Nota nueva", tamano: 12)], en: nil)
        let s = textos(r.archivos[0])[0]
        #expect(s.contains("Cuenta cerrada en 2026") && s.contains("Este renglón se queda") && s.contains("Nota nueva") && !s.contains("0123"))
        #expect(r.avisos.isEmpty)
    }

    @Test func comprimirReduceLasFotos() throws {
        let t = try Taller()
        // Una foto de 1800 puntos en 3 pulgadas va a 600 por pulgada, así que sobran puntos.
        let a = try t.pdf("foto.pdf", [{ ctx in
            Taller.texto("Pie de foto", 72, 700)(ctx)
            ctx.draw(Taller.foto(1800, 1800), in: CGRect(x: 72, y: 200, width: 216, height: 216))
        }])
        let antes = try Data(contentsOf: a).count
        var pesos: [Int] = []
        for c in [Opciones.Compresion.baja, .media, .alta] {
            var o = Opciones()
            o.compresion = c
            let r = try Comprimir.comprimir(a, o, en: nil, Progreso()).archivos[0]
            #expect(textos(r) == ["Pie de foto"])
            pesos.append(try Data(contentsOf: r).count)
        }
        #expect(pesos[0] < antes / 4 && pesos[1] < pesos[0] && pesos[2] < pesos[1])
    }

    @Test func repararSinTablaYCortado() throws {
        let t = try Taller(), a = try t.numerado("a", 4)
        var d = try DocPDF(Data(contentsOf: a)).escribir(compacto: false)
        // Se borra desde la tabla de objetos hasta el final.
        d = d.prefix(upTo: d.range(of: Data("xref\n".utf8))!.lowerBound)
        let cortado = try t.escribir("cortado.pdf", d)
        let r = try Reparar.reparar(cortado, en: nil)
        #expect(textos(r.archivos[0]) == textos(a))
        #expect(r.avisos[0].contains("Páginas recuperadas: 4"))
        // Con bytes de más al comienzo, ninguna posición coincide.
        let corrido = try t.escribir("corrido.pdf", Data(repeating: 32, count: 37) + (try DocPDF(Data(contentsOf: a)).escribir(compacto: false)))
        #expect(textos(try Reparar.reparar(corrido, en: nil).archivos[0]) == textos(a))
        #expect(throws: ErrorPDF.self) { try Reparar.reparar(try t.escribir("nada.pdf", Data(repeating: 65, count: 500)), en: nil) }
    }

    @Test func ocrDejaTextoSeleccionableEnSuSitio() throws {
        let t = try Taller()
        let limpio = try t.pdf("limpio.pdf", [Taller.texto("Acta de la reunión del 14 de marzo", 72, 600, 18)])
        let img = Imagenes.pagina(PDFDocument(url: limpio)!.page(at: 0)!, ppp: 200)!
        let escaneado = try t.pdf("escaneado.pdf", [{ $0.draw(img, in: CGRect(x: 0, y: 0, width: 612, height: 792)) }])
        #expect(textos(escaneado) == [""])
        let r = PDFDocument(url: try Ocr.reconocer(escaneado, Opciones(), en: nil, Progreso()).archivos[0])!
        #expect(r.string?.contains("Acta de la reunión del 14 de marzo") == true)
        let caja = r.findString("marzo", withOptions: [])[0].bounds(for: r.page(at: 0)!)
        let real = PDFDocument(url: limpio)!.findString("marzo", withOptions: [])[0]
        let esperado = real.bounds(for: real.pages[0])
        #expect(abs(caja.midX - esperado.midX) < 8 && abs(caja.midY - esperado.midY) < 8)
        #expect(throws: ErrorPDF.self) { try Ocr.reconocer(limpio, Opciones(), en: nil, Progreso()) }
    }

    @Test func imagenesDeIdaYVuelta() throws {
        let t = try Taller(), foto = Taller.foto(400, 300)
        let jpg = try t.escribir("foto.jpg", Imagenes.codificar(foto, .jpeg, calidad: 0.9)!), png = try t.escribir("otra.png", Imagenes.codificar(foto, .png)!)
        var o = Opciones()
        o.hoja = .carta
        let pdf = try Imagenes.aPdf([jpg, png], o, en: nil, Progreso()).archivos[0], d = PDFDocument(url: pdf)!
        #expect(d.pageCount == 2 && d.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 792, height: 612))
        #expect(try Imagenes.dePdf(pdf, o, en: nil, Progreso()).archivos.map(\.pathExtension) == ["jpg", "jpg"])
        o.soloImagenesDentro = true
        #expect(try Imagenes.dePdf(pdf, o, en: nil, Progreso()).archivos.count == 2)
    }
}
