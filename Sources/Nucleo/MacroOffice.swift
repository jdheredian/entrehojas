import Foundation

/// Lo que LibreOffice hace con cada documento, escrito en su propio lenguaje, Basic. Va en un perfil temporal y no
/// cambia nada en el LibreOffice de la persona. La conversión normal no ajusta el ancho ni dice si hay cambios sin aceptar.
enum MacroOffice {
    static let orden = "macro:///Standard.Pasar.Main"

    static func preparar(_ perfil: URL, entra: URL, sale: URL, nota: URL, csv: String?, ajustar: Bool) throws {
        let basic = perfil.appendingPathComponent("user/basic/Standard")
        try FileManager.default.createDirectory(at: basic, withIntermediateDirectories: true)
        func escribir(_ texto: String, _ ruta: String) throws {
            try ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" + texto).write(to: perfil.appendingPathComponent("user/\(ruta)"), atomically: true, encoding: .utf8)
        }
        // Sin esto, LibreOffice cree que el perfil es nuevo y reemplaza las instrucciones por las suyas.
        try escribir("""
        <oor:items xmlns:oor="http://openoffice.org/2001/registry" xmlns:xs="http://www.w3.org/2001/XMLSchema">
        <item oor:path="/org.openoffice.Setup/Office"><prop oor:name="ooSetupInstCompleted" oor:op="fuse"><value>true</value></prop></item>
        </oor:items>
        """, "registrymodifications.xcu")
        try escribir("""
        <!DOCTYPE library:libraries PUBLIC "-//OpenOffice.org//DTD OfficeDocument 1.0//EN" "libraries.dtd">
        <library:libraries xmlns:library="http://openoffice.org/2000/library" xmlns:xlink="http://www.w3.org/1999/xlink">
        <library:library library:name="Standard" xlink:href="$(USER)/basic/Standard/script.xlb/" xlink:type="simple" library:link="false"/>
        </library:libraries>
        """, "basic/script.xlc")
        try escribir("""
        <!DOCTYPE library:library PUBLIC "-//OpenOffice.org//DTD OfficeDocument 1.0//EN" "library.dtd">
        <library:library xmlns:library="http://openoffice.org/2000/library" library:name="Standard" library:readonly="false" library:passwordprotected="false">
        <library:element library:name="Pasar"/>
        </library:library>
        """, "basic/Standard/script.xlb")
        let programa = programa(entra: entra, sale: sale, nota: nota, csv: csv, ajustar: ajustar)
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        try escribir("""
        <!DOCTYPE script:module PUBLIC "-//OpenOffice.org//DTD OfficeDocument 1.0//EN" "module.dtd">
        <script:module xmlns:script="http://openoffice.org/2000/script" script:name="Pasar" script:language="StarBasic">
        \(programa)
        </script:module>
        """, "basic/Standard/Pasar.xba")
    }

    /// Las rutas van como direcciones file:, que no llevan comillas ni tildes.
    private static func programa(entra: URL, sale: URL, nota: URL, csv: String?, ajustar: Bool) -> String {
        """
        Sub Main
            Dim doc As Object, abrir(4) As New com.sun.star.beans.PropertyValue, guardar(0) As New com.sun.star.beans.PropertyValue
            On Error GoTo NoAbre
            abrir(0).Name = "Hidden" : abrir(0).Value = True
            ' No corre las macros del documento ni actualiza sus enlaces.
            abrir(1).Name = "MacroExecutionMode" : abrir(1).Value = 0
            abrir(2).Name = "UpdateDocMode" : abrir(2).Value = 0
            \(csv.map { """
        abrir(3).Name = "FilterName" : abrir(3).Value = "Text - txt - csv (StarCalc)"
                abrir(4).Name = "FilterOptions" : abrir(4).Value = "\($0)"
        """ } ?? "")
            doc = StarDesktop.loadComponentFromURL("\(entra.absoluteString)", "_blank", 0, abrir())
            If IsNull(doc) Then GoTo NoAbre
            On Error GoTo Falla
            guardar(0).Name = "FilterName"
            If doc.supportsService("com.sun.star.sheet.SpreadsheetDocument") Then
                guardar(0).Value = "calc_pdf_Export"
                QuitarEncabezado(doc)
                If \(ajustar ? "True" : "False") Then AjustarAncho(doc)
            ElseIf doc.supportsService("com.sun.star.presentation.PresentationDocument") Then
                guardar(0).Value = "impress_pdf_Export"
            ElseIf doc.supportsService("com.sun.star.drawing.DrawingDocument") Then
                guardar(0).Value = "draw_pdf_Export"
            ElseIf doc.supportsService("com.sun.star.text.WebDocument") Then
                guardar(0).Value = "writer_web_pdf_Export"
            Else
                guardar(0).Value = "writer_pdf_Export"
                If doc.ShowChanges Then
                    If doc.getRedlines().createEnumeration().hasMoreElements() Then Anotar("cambios")
                End If
            End If
            doc.storeToURL("\(sale.absoluteString)", guardar())
            doc.close(True)
            StarDesktop.terminate()
            Exit Sub
        NoAbre:
            Anotar("no abre")
            StarDesktop.terminate()
            Exit Sub
        Falla:
            Anotar("falla " & Err & " en " & Erl & " " & Error$)
            StarDesktop.terminate()
        End Sub

        ' Un CSV o una página web no traen encabezado, y LibreOffice les pone el nombre de la hoja y "Page 1".
        Sub QuitarEncabezado(doc As Object)
            Dim i, estilo, filtro
            For i = 0 To UBound(doc.Args)
                If doc.Args(i).Name = "FilterName" Then filtro = LCase(doc.Args(i).Value)
            Next
            If InStr(filtro, "csv") = 0 And InStr(filtro, "html") = 0 Then Exit Sub
            For i = 0 To doc.Sheets.Count - 1
                estilo = doc.StyleFamilies.getByName("PageStyles").getByName(doc.Sheets.getByIndex(i).PageStyle)
                estilo.HeaderIsOn = False
                estilo.FooterIsOn = False
            Next
        End Sub

        ' Solo toca las hojas que se partirían a lo ancho.
        Sub AjustarAncho(doc As Object)
            Dim i, j, hoja, estilo, zonas, zona, cursor, ancho, cabe, escala, alto, ultima, antes
            For i = 0 To doc.Sheets.Count - 1
                hoja = doc.Sheets.getByIndex(i)
                estilo = doc.StyleFamilies.getByName("PageStyles").getByName(hoja.PageStyle)
                If estilo.ScaleToPagesX <> 1 Then
                    ancho = 0
                    zonas = hoja.getPrintAreas()
                    If UBound(zonas) >= 0 Then
                        For j = 0 To UBound(zonas)
                            zona = zonas(j)
                            zona = hoja.getCellRangeByPosition(zona.StartColumn, zona.StartRow, zona.EndColumn, zona.EndRow)
                            If zona.Size.Width > ancho Then ancho = zona.Size.Width
                        Next
                    Else
                        cursor = hoja.createCursor()
                        cursor.gotoEndOfUsedArea(True)
                        ancho = cursor.Position.X + cursor.Size.Width
                        ' El texto de la última columna puede seguir más allá de su celda.
                        ultima = hoja.Columns.getByIndex(cursor.RangeAddress.EndColumn)
                        antes = ultima.Width
                        ultima.OptimalWidth = True
                        If ultima.Width > antes Then ancho = ancho + ultima.Width - antes
                        ultima.Width = antes
                        For j = 0 To hoja.DrawPage.Count - 1
                            zona = hoja.DrawPage.getByIndex(j)
                            If zona.Position.X + zona.Size.Width > ancho Then ancho = zona.Position.X + zona.Size.Width
                        Next
                    End If
                    escala = estilo.PageScale
                    If escala = 0 Then escala = 100
                    cabe = estilo.Width - estilo.LeftMargin - estilo.RightMargin
                    If ancho * escala / 100 > cabe Then
                        If Not estilo.IsLandscape Then
                            alto = estilo.Height
                            estilo.IsLandscape = True
                            estilo.Height = estilo.Width
                            estilo.Width = alto
                        End If
                        estilo.ScaleToPagesX = 1
                        estilo.ScaleToPagesY = 0
                    End If
                End If
            Next
        End Sub

        Sub Anotar(texto As String)
            Dim f As Integer
            f = FreeFile
            Open "\(nota.absoluteString)" For Append As #f
            Print #f, texto
            Close #f
        End Sub
        """
    }
}
