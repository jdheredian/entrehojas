// Lo único que la app le pide al conversor. Swift llama a convertir() y recibe el archivo y cómo quedó cada página.
import { init } from '@embedpdf/pdfium'
import {
  convertPdfToDocx,
  convertPdfToPptx,
  convertPdfToXlsx,
  type OcrEngine,
  type PageResult,
  type PdfiumModule,
} from './genoffice/packages/pdf2docx/src/index'

interface Nativo {
  /** Avisa por cuál página va y dice si hay que seguir. */
  progreso(pagina: number, total: number): boolean
  /** Lee el texto de la imagen de una página. */
  ocr(png: Uint8Array): ReturnType<OcrEngine>
}
declare const nativo: Nativo

let pdfium: Promise<PdfiumModule> | undefined

function cargar(wasmBinary: ArrayBuffer): Promise<PdfiumModule> {
  pdfium ??= (async () => {
    const envuelto = (await init({
      wasmBinary,
      // JavaScriptCore termina las cargas en segundo plano en otro hilo, que aquí no se atiende. Se carga de una vez.
      instantiateWasm(imports: WebAssembly.Imports, listo: (i: WebAssembly.Instance, m: WebAssembly.Module) => void) {
        const modulo = new WebAssembly.Module(wasmBinary)
        const instancia = new WebAssembly.Instance(modulo, imports)
        listo(instancia, modulo)
        return instancia.exports
      },
    } as never)) as unknown as { pdfium?: unknown }
    const m = (envuelto.pdfium ?? envuelto) as PdfiumModule & { _PDFiumExt_Init(): void }
    m._PDFiumExt_Init()
    return m
  })()
  return pdfium
}

async function convertir(formato: 'docx' | 'xlsx' | 'pptx', pdf: Uint8Array, wasm: () => ArrayBuffer, idioma: 'es' | 'en') {
  const opciones = {
    pdfium: await cargar(wasm()),
    ocr: ((png) => nativo.ocr(png)) as OcrEngine,
    onProgress(pagina: number, total: number) {
      if (!nativo.progreso(pagina, total)) throw new Error('cancelado')
    },
  }
  let archivo: Uint8Array
  let paginas: PageResult[]
  if (formato === 'docx') ({ docx: archivo, pageResults: paginas } = await convertPdfToDocx(pdf, opciones))
  else if (formato === 'xlsx') ({ xlsx: archivo, pageResults: paginas } = await convertPdfToXlsx(pdf, { ...opciones, decimalMark: idioma === 'en' ? 'dot' : 'comma' }))
  else ({ pptx: archivo, pageResults: paginas } = await convertPdfToPptx(pdf, opciones))
  return { archivo, paginas: JSON.stringify(paginas) }
}

Object.assign(globalThis, { convertir })
