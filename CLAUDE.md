# App de PDF para Mac

## Objetivo

Hacer una app propia y nativa de Mac que cubra las funciones de iLovePDF sin subir ningún archivo a internet. La app será gratuita y no se va a vender.

## Entregable

Una app de macOS escrita en Swift, con ventana en SwiftUI, que se abre como cualquier otra app y procesa todo en el equipo.

## Decisiones ya tomadas por Juan Diego

- La app se llama Entrehojas en español y en inglés, y su logo son dos hojas con la esquina de la primera doblada.
- La app es nativa y propia, no una web empaquetada.
- Se escribe en Swift.
- PDF a Word, Excel y PowerPoint parte del motor de GenOffice, no de un motor nuevo.
- Quiere todas las funciones de iLovePDF, no una selección.
- No se vende y quiere dejarla gratis.

Estas decisiones están cerradas. Solo se reabren si aparece un dato nuevo, y en ese caso se le muestra.

## Funciones y con qué se hacen

| Función | Pieza | Nota |
|---|---|---|
| Unir, dividir, quitar, extraer, ordenar y rotar páginas | Lector propio | `Sources/Nucleo/Estructura/Reunir.swift`. PDFKit pierde el índice y daña los enlaces, así que solo muestra las páginas y revisa el resultado |
| Recortar, numerar y poner marca de agua | PDFKit y Core Graphics | |
| Poner, cambiar y quitar la contraseña | Lector propio | `Sources/Nucleo/Estructura/Cifrado.swift`. PDFKit pierde los adjuntos y las etiquetas de accesibilidad, así que solo revisa el resultado |
| Formularios | PDFKit | |
| JPG a PDF y PDF a JPG | PDFKit y Core Graphics | |
| HTML a PDF | WebKit | |
| OCR | Vision | GenOffice trae un ayudante en Swift, `packages/pdf2docx/ocr-helper/vision-ocr.swift` |
| PDF a Word, Excel y PowerPoint | Motor de GenOffice | `packages/pdf2docx` |
| Editar texto del PDF | GenOffice como referencia | `apps/pdf/src/main/text-edit.ts` |
| Firmar | GenOffice como referencia | `apps/pdf/src/main/pdf-sign.ts` |
| Censurar | GenOffice como referencia | `apps/pdf/src/main/redaction.ts` |
| Comprimir | GenOffice como referencia | `apps/pdf/src/main/pdf-shrink.ts` no toca las imágenes JPEG, así que hace falta otra solución para los escaneados |
| Reparar | Lector propio | `Sources/Nucleo/Estructura/DocPDF.swift`. No usa qpdf, para no incluir otro programa |
| Word, Excel y PowerPoint a PDF | LibreOffice | Lo instala la app con `Sources/Nucleo/Instalador.swift` |
| PDF a PDF/A | Ghostscript | Lo instala la app. Licencia AGPLv3, ver "Licencias" |
| Comparar dos PDF | Código propio | |
| PDF a Markdown | Docling | Lo instala la app con su propio Python |
| Traducir | Translation, de Apple | Procesa en el equipo, desde macOS 15 |
| Resumir | Foundation Models, de Apple, u Ollama | Foundation Models pide macOS 26 y chip M1 o posterior |

Unir varias funciones en un flujo de trabajo también está en iLovePDF.

La función de escanear a PDF usa en iLovePDF la cámara del teléfono.

## Orden de trabajo recomendado

Cada etapa termina con una app que se puede usar.

1. Ventana, arrastrar archivos, unir, dividir, ordenar, rotar, recortar, numerar, marca de agua, contraseña, imágenes y formularios.
2. PDF a Word con el motor de GenOffice. Primero se integra como está y se repiten las pruebas de este documento. Después se corrigen las tablas sin bordes.
3. PDF a Excel y PowerPoint, con la lectura de cifras corregida antes de mostrar la función.
4. OCR, comprimir, reparar y PDF/A.
5. Firmar, censurar, comparar y editar texto.
6. Office a PDF, HTML a PDF, PDF a Markdown, traducir, resumir y flujos de trabajo.

## Restricciones

- Ningún archivo sale del equipo. El conversor viene incluido. LibreOffice, Ghostscript, Docling y Ollama se descargan solo cuando la persona pulsa Instalar, cada uno queda en su propia carpeta y la app solo desinstala los que instaló ella. Juan Diego lo decidió el 30 de diciembre de 2026.
- La app nunca sobrescribe el PDF original.
- El motor de GenOffice está en TypeScript y usa PDFium compilado a WebAssembly (4,6 MB). Para usarlo desde Swift hay que incluir algo que ejecute JavaScript.
- La firma que exige Apple para distribuir puede bloquear apps que generan código al ejecutarse. Eso afecta al motor de GenOffice y se prueba en la etapa 2, no al final.
- El panel de IA de GenOffice envía datos por internet. Solo se usa su conversor.
- Censurar significa borrar el texto del archivo. Un rectángulo negro encima no sirve.
- No se reescribe el motor de GenOffice en Rust ni en Swift al comienzo. Son unas 21.000 líneas, más las librerías que usa, y la velocidad ya es suficiente.

## Lo encontrado en la prueba del 29 de diciembre de 2026

Se convirtieron tres PDF ficticios de una página, `factura.pdf`, `dos_columnas.pdf` y `contrato.pdf`, que vienen en `pruebas-pdf.zip` con una imagen que compara los resultados. La prueba se hizo en Linux y los Word se abrieron en LibreOffice, no en Microsoft Word.

Se usó GenOffice en el commit `605b491d8c0c45153c71aae523adcdd5eff529bf`, Node 22 y pdf2docx 0.5.13.

| Conversor | Factura | Boletín a dos columnas | Contrato |
|---|---|---|---|
| GenOffice | Tabla real de 6 filas y 5 columnas. Juntó en un renglón la fecha y el NIT, y perdió la alineación a la derecha | Conservó las dos columnas. Dañó la tabla sin bordes y movió el pie de la figura | Listas y nota al pie reales. Dañó la tabla sin bordes |
| pdf2docx | Ocupó 2 páginas en vez de 1 | Ocupó 3 páginas en vez de 1 | Cortó las cifras de la tabla |
| LibreOffice | Muy parecida, pero con 68 cuadros de texto sueltos y sin tabla | Muy parecido, con 180 cuadros sueltos | Muy parecido, con 60 cuadros sueltos |

GenOffice tardó en convertir a Word 227 ms la factura, 106 ms el boletín y 50 ms el contrato, sin contar el arranque.

No se probaron escaneados, documentos largos ni archivos reales.

## Errores de GenOffice que hay que corregir

### Cifras con punto de miles

En el Excel de la factura, "$450.000" quedó como 450, "$7.200" como 7,2 y "$1.491.000" como texto. La causa está en `packages/pdf2docx/src/rebuild-xlsx/numbers.ts`, que solo reconoce la coma como separador de miles y el punto como decimal.

Un número suelto como "1.322" es ambiguo. El formato se debe decidir con las demás cifras del documento, y si no alcanza para saberlo, la celda se deja como texto.

La corrección queda bien cuando el Excel de `factura.pdf` da estos valores:

| Código | Cantidad | Valor unitario | Total |
|---|---|---|---|
| A-01 | 1 | 450000 | 450000 |
| A-02 | 12 | 38000 | 456000 |
| B-07 | 250 | 900 | 225000 |
| C-11 | 50 | 7200 | 360000 |
| Total a pagar | | | 1491000 |

Los documentos con formato inglés, como "1,491,000.50", deben seguir funcionando.

### Tablas sin bordes

Las tablas que solo tienen una línea bajo el encabezado se rompen. La detección está en `packages/pdf2docx/src/analyze/table.ts`.

La corrección queda bien cuando `dos_columnas.pdf` da una tabla de 4 filas y 3 columnas, y `contrato.pdf` una de 3 filas y 3 columnas, sin mezclar texto vecino.

## Cómo se comprueba cada función

- Las conversiones se prueban con los tres PDF y se muestran junto al original.
- La censura se prueba extrayendo el texto del archivo guardado. Lo censurado no puede aparecer.
- Unir, dividir y ordenar se prueban contando páginas y comparando el texto de cada una, a dónde llevan sus enlaces y el índice.
- Todo se prueba una vez con el equipo sin internet.

## Licencias

- **GenOffice:** Apache 2.0. Se puede copiar, modificar y distribuir si se conservan la licencia y los avisos del archivo `NOTICE`, y se señalan los archivos cambiados. La carpeta `ee` tiene otra licencia y no se usa.
- **BentoPDF:** AGPL 3.0, o licencia comercial de 79 dólares. Sirve como lista de funciones. Si se copia código y se distribuye la app, hay que publicarla con esa licencia, aunque sea gratis.
- **Ghostscript:** AGPLv3. Incluirlo en la app trae la misma obligación, aunque sea gratis.
- **Docling:** el código es MIT, y cada modelo tiene su propia licencia.

## Distribución gratuita

- Para que otras personas abran la app sin saltarse un bloqueo de macOS hay que firmarla y pasarla por la revisión automática de Apple. Eso exige el Apple Developer Program, que cuesta 99 dólares al año.
- Sin esa cuenta se puede publicar el código o la app sin firmar, y cada persona tiene que autorizarla a mano.
- Para usarla solo en el Mac propio no hace falta pagar.

## Fuentes

- Funciones de iLovePDF: https://www.ilovepdf.com
- GenOffice: https://github.com/genspark-ai/genoffice
- Prueba de los autores de GenOffice: https://github.com/genspark-ai/genoffice/blob/main/scripts/pdf2docx-accuracy-scorecard.md
- BentoPDF: https://github.com/alam00000/bentopdf
- Vision, lectura de documentos y tablas desde macOS 26: https://developer.apple.com/documentation/vision/recognizedocumentsrequest
- Translation: https://developer.apple.com/documentation/translation/translationsession
- Foundation Models: https://developer.apple.com/documentation/foundationmodels
- Firma y distribución fuera de la App Store: https://developer.apple.com/support/developer-id
- Costo del programa y efecto de la firma en apps que generan código: https://flaviocopes.com/apple-developer-free-vs-paid/
- Docling: https://github.com/docling-project/docling
- Licencia de Ghostscript, mencionada por OCRmyPDF: https://ocrmypdf.readthedocs.io/en/v9.0.0/introduction.html
