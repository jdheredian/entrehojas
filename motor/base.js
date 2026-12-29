// Lo que el conversor de GenOffice espera de Node y que JavaScriptCore no trae. Las funciones de "nativo"
// las pone Sources/Nucleo/Motor.swift. Este archivo va al comienzo de Recursos/Motor/motor.js.
(() => {
  const g = globalThis, nativo = g.nativo
  // Los bytes se pasan en su propia memoria, porque Swift fija el bloque completo mientras los lee.
  const propio = (b) => b.byteLength === b.buffer.byteLength ? b : Uint8Array.prototype.slice.call(b)
  const codigos = { utf8: 'utf-8', 'utf-8': 'utf-8', utf16le: 'utf-16le', 'utf-16le': 'utf-16le', ucs2: 'utf-16le', latin1: 'latin1', binary: 'latin1', ascii: 'latin1', 'iso-8859-1': 'latin1', 'windows-1252': 'latin1' }
  const codigo = (n) => {
    const c = codigos[String(n ?? 'utf-8').toLowerCase()]
    if (!c) throw new RangeError(`Codificación desconocida: ${n}`)
    return c
  }
  const latin1 = (b) => {
    let s = ''
    for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode.apply(null, b.subarray(i, i + 8192))
    return s
  }
  const deLatin1 = (s) => {
    const b = new Uint8Array(s.length)
    for (let i = 0; i < s.length; i++) b[i] = s.charCodeAt(i)
    return b
  }
  const leer = (b, n) => codigo(n) === 'latin1' ? latin1(b) : nativo.texto(propio(b), codigo(n))
  const escribir = (s, n) => codigo(n) === 'latin1' ? deLatin1(s) : nativo.bytes(s, codigo(n))

  g.TextEncoder = class { get encoding() { return 'utf-8' } encode(s = '') { return escribir(String(s), 'utf-8') } }
  g.TextDecoder = class {
    constructor(n = 'utf-8', o = {}) { this.encoding = codigo(n); this.fatal = !!o.fatal; this.ignoreBOM = !!o.ignoreBOM }
    decode(d) {
      if (d === undefined) return ''
      const b = d instanceof ArrayBuffer ? new Uint8Array(d) : new Uint8Array(d.buffer, d.byteOffset, d.byteLength)
      const s = leer(b, this.encoding)
      if (this.fatal && s.includes('\ufffd') && this.encoding === 'utf-8') throw new TypeError('El texto no es UTF-8.')
      return !this.ignoreBOM && s.charCodeAt(0) === 0xfeff ? s.slice(1) : s
    }
  }
  g.btoa = (s) => {
    for (let i = 0; i < s.length; i++) if (s.charCodeAt(i) > 255) throw new Error('btoa solo acepta bytes.')
    return nativo.aBase64(deLatin1(s))
  }
  g.atob = (s) => latin1(nativo.deBase64(s))

  class Buffer extends Uint8Array {
    static from(x, a, n) {
      if (typeof x === 'string') {
        const b = a === 'base64' ? nativo.deBase64(x) : a === 'hex' ? Uint8Array.from(x.match(/../g) ?? [], (h) => parseInt(h, 16)) : escribir(x, a)
        return new Buffer(b.buffer, b.byteOffset, b.byteLength)
      }
      if (x instanceof ArrayBuffer) return new Buffer(x, a ?? 0, n ?? x.byteLength - (a ?? 0))
      const b = new Buffer(x.length)
      b.set(x)
      return b
    }
    static alloc(n) { return new Buffer(n) }
    static allocUnsafe(n) { return new Buffer(n) }
    static isBuffer(x) { return x instanceof Buffer }
    static byteLength(x, n) { return typeof x === 'string' ? Buffer.from(x, n).length : x.byteLength }
    static concat(l, total = l.reduce((s, b) => s + b.length, 0)) {
      const r = new Buffer(total)
      let i = 0
      for (const b of l) {
        r.set(b, i)
        i += b.length
      }
      return r
    }
    toString(n, a = 0, z = this.length) {
      const b = new Uint8Array(this.buffer, this.byteOffset + a, Math.max(0, Math.min(z, this.length) - a))
      if (n === 'base64') return nativo.aBase64(propio(b))
      if (n === 'hex') return Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('')
      return leer(b, n)
    }
    slice(a, z) { return this.subarray(a, z) }
    copy(d, en = 0, a = 0, z = this.length) {
      const b = this.subarray(a, Math.min(z, a + d.length - en))
      d.set(b, en)
      return b.length
    }
    equals(o) { return this.length === o.length && this.every((x, i) => x === o[i]) }
  }
  const vista = (b) => new DataView(b.buffer, b.byteOffset, b.byteLength)
  for (const [n, m, t] of [['UInt8', 'Uint8', 1], ['Int8', 'Int8', 1], ['UInt16', 'Uint16', 2], ['Int16', 'Int16', 2], ['UInt32', 'Uint32', 4], ['Int32', 'Int32', 4]]) {
    for (const orden of t === 1 ? [''] : ['BE', 'LE']) {
      Buffer.prototype[`read${n}${orden}`] = function (i = 0) { return vista(this)[`get${m}`](i, orden === 'LE') }
      Buffer.prototype[`write${n}${orden}`] = function (v, i = 0) {
        vista(this)[`set${m}`](i, v, orden === 'LE')
        return i + t
      }
    }
  }
  g.Buffer = Buffer

  // Sin reloj propio, los temporizadores se atienden en orden cuando Swift pide el siguiente turno.
  let turnos = [], cuenta = 0
  g.setTimeout = (f, ms = 0, ...a) => {
    turnos.push({ id: ++cuenta, en: ms, f: () => f(...a) })
    return cuenta
  }
  g.setImmediate = (f, ...a) => g.setTimeout(f, 0, ...a)
  g.clearTimeout = g.clearImmediate = (id) => { turnos = turnos.filter((t) => t.id !== id) }
  g.siguienteTurno = () => {
    if (!turnos.length) return false
    const k = turnos.reduce((m, t, i) => t.en < turnos[m].en ? i : m, 0)
    turnos.splice(k, 1)[0].f()
    return true
  }
  g.queueMicrotask ??= (f) => { Promise.resolve().then(f) }
  g.performance ??= { now: () => nativo.reloj() }
  g.console = { log() {}, info() {}, debug() {}, warn: (...a) => nativo.aviso(a.join(' ')), error: (...a) => nativo.aviso(a.join(' ')) }
  g.crypto = {
    getRandomValues(b) {
      new Uint8Array(b.buffer, b.byteOffset, b.byteLength).set(nativo.azar(b.byteLength))
      return b
    },
    randomUUID: () => nativo.uuid(),
  }
  g.process = { env: {}, platform: 'darwin', versions: {} }

  const falta = (r) => { throw Object.assign(new Error(`No se puede leer ${r}`), { code: 'ENOENT' }) }
  const abiertos = new Map()
  const tipo = (e) => ({ ...e, isDirectory: () => e.carpeta, isFile: () => !e.carpeta && !e.enlace, isSymbolicLink: () => !!e.enlace })
  const soloLectura = () => { throw new Error('El motor no escribe archivos.') }
  const fs = {
    statSync: (r) => tipo(nativo.estado(r) ?? falta(r)),
    existsSync: (r) => !!nativo.estado(r),
    readdirSync(r, o) {
      const l = nativo.listar(r) ?? falta(r)
      return o?.withFileTypes ? l.map(tipo) : l.map((e) => e.name)
    },
    openSync(r) {
      if (!nativo.estado(r)) falta(r)
      abiertos.set(++cuenta, r)
      return cuenta
    },
    closeSync(d) { abiertos.delete(d) },
    readSync(d, b, en, n, desde) {
      const t = nativo.leer(abiertos.get(d), desde, n) ?? falta(abiertos.get(d))
      b.set(t, en)
      return t.length
    },
    readFileSync(r, o) {
      const t = nativo.leer(r, 0, -1) ?? falta(r), b = new Buffer(t.buffer, t.byteOffset, t.byteLength)
      return o ? b.toString(o.encoding ?? o) : b
    },
    mkdirSync: soloLectura, writeFileSync: soloLectura, createWriteStream: soloLectura,
  }
  const cambiar = (como) => (b, o) => {
    const r = nativo.zlib(como, propio(b), o?.maxOutputLength ?? -1)
    if (!r) throw new Error('Los datos comprimidos están dañados.')
    return new Buffer(r.buffer, r.byteOffset, r.byteLength)
  }
  // El motor solo usa estas dos clases para medir partes de un ZIP que ya está en memoria.
  g.DecompressionStream = class {
    constructor(formato) { this.como = { 'deflate-raw': 'inflarCrudo', deflate: 'inflar', gzip: 'gzip' }[formato] }
  }
  g.ReadableStream = class {
    constructor(fuente) { this.fuente = fuente }
    bytes() {
      const partes = []
      let fin = false
      while (!fin) this.fuente.pull({ enqueue: (b) => partes.push(b), close: () => { fin = true } })
      return Buffer.concat(partes)
    }
    pipeThrough(t) {
      return { getReader: () => {
        let falta = true
        return {
          async read() {
            const value = falta ? new Uint8Array(cambiar(t.como)(this.bytes())) : undefined
            falta = false
            return { done: value === undefined, value }
          },
          bytes: () => this.bytes(),
          async cancel() { falta = false },
        }
      } }
    }
  }
  const unir = (...p) => {
    const r = []
    for (const x of p.join('/').split('/')) if (x === '..') r.pop(); else if (x && x !== '.') r.push(x)
    return (String(p[0]).startsWith('/') ? '/' : '') + r.join('/')
  }
  g.nodo = {
    fs,
    zlib: { inflateRawSync: cambiar('inflarCrudo'), inflateSync: cambiar('inflar'), deflateSync: cambiar('comprimir'), brotliDecompressSync: cambiar('brotli') },
    os: { homedir: () => nativo.casa() },
    path: { join: unir, dirname: (r) => unir(r, '..') },
    crypto: {
      randomUUID: () => nativo.uuid(),
      createHash() {
        const partes = []
        return {
          update(b) { partes.push(typeof b === 'string' ? Buffer.from(b) : b); return this },
          digest: () => nativo.sha256(propio(Buffer.concat(partes))),
        }
      },
    },
    'stream/promises': { pipeline: soloLectura },
  }
})()
