// Junta el conversor de GenOffice, sus librerías y base.js en Recursos/Motor. Se corre así, desde motor/:
//   npm ci
//   node empacar.mjs
import { build } from 'esbuild'
import { copyFileSync, mkdirSync, readFileSync, statSync } from 'node:fs'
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
for (const f of ['motor.js', 'pdfium.wasm']) console.log(f, `${(statSync(`${salida}/${f}`).size / 1e6).toFixed(1)} MB`)
