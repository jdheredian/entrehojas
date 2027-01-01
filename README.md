![Entrehojas. Une, convierte, firma y censura archivos PDF en tu Mac, sin subirlos a internet](docs/caratula.png)

# Entrehojas

App de Mac para trabajar con archivos PDF sin subirlos a internet. Hace en el equipo lo que hacen páginas como iLovePDF y no pide cuenta ni tiene límite de archivos.

[English version below](#english)

![La función Censurar con los datos personales que encontró](docs/censurar.png)

## Qué hace

| Grupo | Funciones |
|---|---|
| Páginas | Unir, dividir, organizar, girar, quitar, recortar, numerar y poner marca de agua. Se puede dividir cada tantas páginas, por rangos, donde aparece un texto, por los capítulos del índice o en cada página en blanco |
| Contenido | Cambiar el texto, agregar texto, imágenes y formas, resaltar, llenar y crear formularios, reconocer el texto de un escaneado, comparar dos versiones, traducir y resumir |
| Convertir a PDF | Imágenes, páginas HTML guardadas y documentos de Word, Excel y PowerPoint |
| Convertir desde PDF | Word, Excel, PowerPoint, imágenes, Markdown y PDF/A |
| Archivo | Comprimir y reparar |
| Seguridad | Firmar con un trazo o con un certificado, censurar y poner, cambiar o quitar la contraseña |
| Varios pasos | Flujos de trabajo que hacen varias funciones seguidas |

Antes de guardar, la app muestra la página como va a quedar, por ejemplo con la marca de agua o la firma puestas. Al terminar abre una ventana con el resultado y dice dónde lo guardó. Cuando a una función le falta un programa, la app dice cuál es, cuánto pesa y lo instala con un botón.

La mayoría de las funciones hacen el mismo cambio en muchos archivos a la vez, por ejemplo quitarles la contraseña a todos los PDF de una carpeta. Si uno falla, la app sigue con los demás y dice cuáles faltaron. Al recortar se marca una página y el mismo recorte se puede hacer en todos los PDF de la lista. Si unos archivos tienen una contraseña y otros tienen otra, se escriben todas y la app prueba cuál abre cada uno. Organizar y editar se hacen de a un documento, porque lo que se marca cambia de un archivo a otro.

Con varios archivos también se puede hacer esto.

- Unir cada carpeta en su propio PDF, con el nombre de la carpeta. Al arrastrar una carpeta se leen también sus subcarpetas.
- Poner a cada archivo una contraseña distinta, tomada de un Excel o CSV con el nombre del archivo en la primera columna y su contraseña en la segunda.
- Llenar un formulario con un Excel o CSV. Sale un PDF por cada renglón.
- Firmar todos los PDF de la lista en el mismo sitio.
- Buscar datos personales o un texto en todos los PDF y censurarlos. La app solo censura los que ya se revisaron.

La app está en español y en inglés. El idioma se cambia en Ajustes y también decide cómo se leen las cifras de una tabla. En español 1.322 es mil trescientos veintidós y en inglés es uno con decimales.

## Instalar

Hace falta un Mac con chip M1 o posterior y macOS 26.

1. Baja el archivo `Entrehojas-0.1.8.zip` de la página de [versiones](https://github.com/jdheredian/entrehojas/releases) y ábrelo.
2. Pasa Entrehojas a la carpeta Aplicaciones y ábrela. macOS la bloquea la primera vez, porque la app no tiene la firma de pago de Apple.
3. Abre Ajustes del Sistema, entra a Privacidad y seguridad, baja hasta el aviso sobre Entrehojas y escoge Abrir de todos modos.

El tercer paso se hace una sola vez.

## Programas opcionales

La app funciona sin instalar nada más. Estas funciones usan un programa que no viene incluido, por su licencia o por su tamaño. La app los instala con un botón, en la pantalla de cada función o en Ajustes, y también los desinstala.

| Función | Programa | Lo que se baja |
|---|---|---|
| Word, Excel y PowerPoint a PDF | LibreOffice | 302 MB |
| PDF a PDF/A | Ghostscript | 76 MB |
| PDF a Markdown | Docling | Cerca de 1 GB, con sus modelos |
| Resumir, si no se usa Apple Intelligence | Ollama | 4,9 GB, con su modelo |

Cada programa queda en su propia carpeta dentro de `~/Library/Application Support/Entrehojas/programas`, y desinstalarlo es borrar esa carpeta. La app comprueba que cada archivo llegue igual a como lo publicaron. Si el programa ya está en el Mac, la app usa ese y nunca lo quita. Para resumir con Ollama no hay que abrirlo antes. La app lo abre y lo cierra al salir, y si ya estaba abierto lo deja abierto.

También se pueden instalar a mano en la Terminal, con [Homebrew](https://brew.sh). El modelo de Ollama lo baja la app con un botón la primera vez que se resume.

```bash
brew install --cask libreoffice
brew install ghostscript
brew install ollama
pip install docling ocrmac && docling-tools models download
```

## Privacidad

La app no envía ningún archivo. Solo se conecta a internet para bajar un programa opcional o su modelo, cuando se pide con el botón de instalar. Esos programas también trabajan en el equipo. Traducir y resumir con Apple Intelligence usan modelos que macOS baja de Apple una vez.

La app nunca escribe sobre el archivo original. Cada resultado es un archivo nuevo. Lo que muestra antes de guardar está en una carpeta temporal del Mac, que la app borra sola.

## Límites conocidos

- Una conversión a Word, Excel o PowerPoint se parece al original, pero no queda idéntica. Las cifras de un documento importante se revisan contra el PDF.
- Las fórmulas en su propio renglón quedan como imagen en Word y PowerPoint. Las que van dentro de un párrafo pueden perder símbolos, y una tabla con dos bloques lado a lado puede juntar columnas. En una tabla sin líneas entre las filas, cada renglón de una celda puede quedar como una fila aparte. Una tabla con frases en casi todas las celdas puede salir como columnas de texto, y en una tabla ancha puede aparecer alguna fila repetida.
- Pasar de Word, Excel o PowerPoint a PDF usa las letras instaladas en el Mac. Si el documento pide otra, sale en Helvetica Neue y el texto puede correrse. Una hoja de Excel más ancha que la página se reduce para que quepa, así que con muchas columnas la letra queda pequeña. Se puede apagar, y entonces sale partida en varias páginas, como al imprimirla. Un Word con cambios sin aceptar sale con ellos a la vista, también el texto borrado, y la app lo avisa.
- La búsqueda de datos personales para censurar puede dejar pasar alguno. Lo que se marca sí se borra del archivo, y también lo que está por fuera de la parte visible de las páginas, como lo que esconde un recorte. Recortar solo lo esconde.
- La firma con certificado no incluye un sello de tiempo, porque ese sello lo da un servicio en internet.
- El texto de un escaneado se reconoce en español y en inglés.

## Construir la app

Hacen falta las herramientas de desarrollo de Apple, que se instalan con `xcode-select --install`. No hace falta Xcode.

```bash
git clone https://github.com/jdheredian/entrehojas.git
cd entrehojas
bash scripts/construir.sh --instalar
```

| Comando | Qué hace |
|---|---|
| `bash scripts/construir.sh` | Deja la app en `build/` |
| `bash scripts/construir.sh --instalar` | La deja en Aplicaciones |
| `bash scripts/construir.sh --zip` | Arma el archivo para descargar |
| `bash scripts/probar.sh` | Corre las pruebas |
| `bash scripts/textos.sh` | Revisa que todos los textos estén en inglés |
| `bash scripts/programas.sh` | Dice si hay una versión más nueva de los programas que instala la app |

El conversor a Word, Excel y PowerPoint ya viene armado en `Recursos/Motor`. Solo si se cambia algo de `motor/` hay que volver a armarlo, con Node 22 o posterior.

```bash
cd motor
npm ci
npm run probar
npm run empacar
```

## Cómo está organizado

| Carpeta | Qué tiene |
|---|---|
| `Sources/Nucleo` | Las funciones sobre los PDF, sin ventana |
| `Sources/Entrehojas` | La ventana |
| `Recursos` | El conversor armado, el ícono, la traducción al inglés y las licencias |
| `motor` | El código del conversor |
| `Tests` | Las pruebas y los PDF ficticios que usan |

## Tecnologías

| Tecnología | Para qué se usa |
|---|---|
| Swift y SwiftUI | La app y su ventana |
| PDFKit y Core Graphics | Leer, dibujar y guardar los PDF |
| Vision | Reconocer el texto de un escaneado |
| Natural Language | Encontrar nombres de personas para censurarlos |
| Translation y Foundation Models | Traducir y resumir en el equipo |
| WebKit | HTML a PDF, con la conexión bloqueada |
| Security | La firma con certificado |
| JavaScriptCore | Correr el conversor dentro de la app |
| [GenOffice](https://github.com/genspark-ai/genoffice) y PDFium | El conversor de PDF a Word, Excel y PowerPoint. Los archivos que cambiaron lo dicen en su encabezado |

## Licencia

El código de Entrehojas tiene licencia [MIT](LICENSE). La carpeta `motor/genoffice` viene de GenOffice y conserva su [licencia Apache 2.0](motor/genoffice/LICENSE). Las licencias de todo lo que va dentro de la app están en [Recursos/Licencias.txt](Recursos/Licencias.txt) y en el menú Ayuda.

## English

Entrehojas merges, converts, signs and redacts PDFs on your Mac, without uploading them. The name is Spanish for "between pages" and sounds like en-treh-OH-hahs.

It does on your Mac what sites like iLovePDF do, with no account and no file limits. The app is available in English and Spanish.

It merges, splits, organizes, rotates, removes, crops, numbers and watermarks pages. It edits text, adds images and shapes, highlights, fills and creates forms, recognizes scanned text, compares two versions, translates and summarizes. It converts to and from Word, Excel, PowerPoint and images. It also compresses, repairs, signs, redacts and protects files.

Before saving, the app shows how the page will look, for example with the watermark or the signature in place. When it finishes, a window shows the result and says where it was saved.

Most tools make the same change to many files at once, such as removing the password from every PDF in a folder. If one fails, the app finishes the others and tells you which ones are left. To crop, you mark one page and can apply the same crop to every PDF in the list. If some files have one password and others have a different one, you enter them all and the app finds which one opens each file.

With several files you can also merge each folder into its own PDF, give each file its own password from an Excel or CSV list, fill a form once per row of a list, sign every PDF in the same place, and search all of them for personal data to redact. The app only redacts the ones you have reviewed.

### Install

You need a Mac with an M1 chip or later and macOS 26.

1. Download `Entrehojas-0.1.8.zip` from the [releases page](https://github.com/jdheredian/entrehojas/releases) and open it.
2. Move Entrehojas to Applications and open it. macOS blocks it the first time, because the app does not have Apple's paid signature.
3. Open System Settings, go to Privacy & Security, scroll down to the notice about Entrehojas and choose Open Anyway.

Some tools need a program that is not included. Office to PDF uses LibreOffice, PDF/A uses Ghostscript, PDF to Markdown uses Docling, and summaries can use Ollama instead of Apple Intelligence. When a tool needs one, the app tells you which one and how big the download is, from 76 MB for Ghostscript to 4.9 GB for Ollama with its model. The app installs and uninstalls each one with a button, and that is the only time it connects to the internet. If you already have the program, the app uses yours and never removes it. You don't need to open Ollama before summarizing. The app opens it and closes it when you quit, and if it was already open, it stays open.

### Build

Install Apple's command line tools with `xcode-select --install`, then run this.

```bash
git clone https://github.com/jdheredian/entrehojas.git
cd entrehojas
bash scripts/construir.sh --instalar
```

### License

Entrehojas is released under the [MIT license](LICENSE). The code in `motor/genoffice` comes from GenOffice and keeps its [Apache 2.0 license](motor/genoffice/LICENSE).
