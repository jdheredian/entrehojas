// Junta el conversor de GenOffice, sus librerías y base.js en Recursos/Motor. Se corre así, desde motor/:
//   npm ci
//   node empacar.mjs
import { build } from 'esbuild'
import { copyFileSync, mkdirSync, readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'

const aqui = fileURLToPath(new URL('.', import.meta.url)), salida = `${aqui}../Recursos/Motor`
const paquetes = `${aqui}genoffice/packages`
mkdirSync(salida, { recursive: true })

const r = await build({
  entryPoints: [`${aqui}entrada.ts`],
  outfile: `${salida}/motor.js`,
  bundle: true,
  minify: true,
  keepNames: true,
  format: 'iife',
  platform: 'browser',
  target: 'es2022',
  legalComments: 'eof',
  charset: 'utf8',
  metafile: true,
  banner: { js: `${readFileSync(`${aqui}base.js`, 'utf8')};` },
  // El código apagado que carga módulos con import.meta no se usa dentro de la app.
  define: { 'import.meta.url': '"file:///motor.js"' },
  plugins: [{
    name: 'genoffice',
    setup(b) {
      // Los módulos de Node los reemplaza base.js.
      b.onResolve({ filter: /^node:|^(fs|path|crypto|url|module)$/ }, (a) => ({ path: a.path.replace('node:', ''), namespace: 'nodo' }))
      b.onLoad({ filter: /.*/, namespace: 'nodo' }, (a) => ({ contents: `module.exports = globalThis.nodo[${JSON.stringify(a.path)}] ?? {}` }))
      b.onResolve({ filter: /^@genoffice\// }, (a) => {
        const [, nombre, ...resto] = a.path.split('/')
        const { exports } = JSON.parse(readFileSync(`${paquetes}/${nombre}/package.json`, 'utf8'))
        const e = exports[resto.length ? `./${resto.join('/')}` : '.']
        return { path: `${paquetes}/${nombre}/${typeof e === 'string' ? e : (e.import ?? e.default)}` }
      })
    },
  }],
})
copyFileSync(createRequire(import.meta.url).resolve('@embedpdf/pdfium/pdfium.wasm'), `${salida}/pdfium.wasm`)
for (const w of r.warnings) console.warn(w.text)

// Las licencias de lo que quedó dentro de motor.js y de pdfium.wasm. La app las muestra en el menú Ayuda.
const leer = (f) => readFileSync(`${aqui}${f}`, 'utf8').trim()
const usados = new Set(Object.values(r.metafile.outputs).flatMap((o) => Object.entries(o.inputs))
  .filter(([, x]) => x.bytesInOutput > 0).map(([f]) => f.match(/node_modules\/((?:@[^/]+\/)?[^/]+)/)?.[1]).filter(Boolean))
usados.add('@embedpdf/pdfium')
// Un paquete ya armado, como el de jszip, trae sus dependencias adentro, así que se cuentan también.
const datos = (n) => JSON.parse(readFileSync(`${aqui}node_modules/${n}/package.json`, 'utf8'))
for (const n of usados) for (const d of Object.keys(datos(n).dependencies ?? {})) usados.add(d)
const partes = [
  ['GenOffice, Apache 2.0. Se usa su conversor de PDF, con cambios señalados en el encabezado de cada archivo.', `${leer('genoffice/NOTICE')}\n\n${leer('genoffice/LICENSE')}`],
  ['mtx, incluido en GenOffice', leer('genoffice/packages/pptx-engine/src/vendor/mtx/LICENSE')],
]
for (const n of [...usados].sort()) {
  const { version, license, author } = datos(n), autor = typeof author === 'string' ? author : author?.name
  const textos = readdirSync(`${aqui}node_modules/${n}`).filter((f) => /^(licen[sc]e|copying|notice)/i.test(f)).map((f) => leer(`node_modules/${n}/${f}`))
  partes.push([`${n} ${version}, ${license}`, textos.join('\n\n') || `Licencia ${license}. Autor: ${autor ?? 'sin indicar'}.`])
}
writeFileSync(`${aqui}../Recursos/Licencias.txt`, `Programas de otras personas que van dentro de Entrehojas\n\n${partes.map(([t, l]) => `${'='.repeat(72)}\n${t}\n${'='.repeat(72)}\n\n${l}\n`).join('\n')}`)
for (const f of ['motor.js', 'pdfium.wasm']) console.log(f, `${(statSync(`${salida}/${f}`).size / 1e6).toFixed(1)} MB`)
