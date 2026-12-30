/**
 * Cell text → typed value classification (P26). The success criterion of a
 * spreadsheet export is that numeric-looking table cells become real numbers
 * the user can compute with — while codes, phone numbers, leading-zero
 * strings and dates stay text (mirrors apps/sheets csv-import's contract;
 * the plain-number regex is kept in sync with its isNumericCell).
 *
 * Archivo cambiado para Entrehojas. El original solo entiende la coma como
 * separador de miles y el punto como decimal, así que "$450.000" quedaba en
 * 450. Ahora el formato se decide con todas las cifras del documento
 * (detectDecimalMark). Si no alcanzan, decide el idioma que la persona escogió, y
 * si se contradicen, lo ambiguo se deja como texto.
 */

/** builtin numFmt ids (ECMA-376 §18.8.30); custom codes get ids ≥ 164 */
export const BUILTIN_NUM_FMTS: Record<string, number> = {
  General: 0,
  '#,##0': 3,
  '#,##0.00': 4,
  '0%': 9,
  '0.00%': 10,
}

export interface ParsedNumber {
  kind: 'number'
  value: number
  /** numFmt code; 'General' for plain numbers */
  numFmt: string
}

export interface ParsedText {
  kind: 'text'
  text: string
}

export type ParsedCell = ParsedNumber | ParsedText

/** plain decimal (csv-import's isNumericCell): leading zeros stay text */
const PLAIN_NUMBER = /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$/
/** comma-grouped decimal: groups of exactly three after the first 1–3 digits */
const GROUPED_NUMBER = /^-?[1-9][0-9]{0,2}(,[0-9]{3})+(\.[0-9]+)?$/
/** currency symbols accepted as a prefix (v1: $, ¥/￥, €, £); the minus may
 * sit on either side of the symbol ("-$45" and "$-45" both parse) */
const CURRENCY_PREFIX = /^(-?)([$¥￥€£])\s?(-?[0-9.,]+)$/
/** currency words/symbols accepted as a suffix (v1: CNY yuan character, euro, dollar) */
const CURRENCY_SUFFIX = /^(-?[0-9.,]+)\s?(元|€|\$)$/
/** percent: numeric part then '%' */
const PERCENT = /^(-?[0-9.,]+)\s?%$/

/**
 * integers longer than 15 significant digits lose precision as IEEE doubles
 * (serials, card numbers) — keep them text
 */
const MAX_INTEGER_DIGITS = 15

/** '¥' normalizes over the full-width '￥' (same currency, one style pool entry) */
const CURRENCY_FMT: Record<string, { int: string; dec: string }> = {
  $: { int: '"$"#,##0', dec: '"$"#,##0.00' },
  '¥': { int: '"¥"#,##0', dec: '"¥"#,##0.00' },
  '€': { int: '"€"#,##0', dec: '"€"#,##0.00' },
  '£': { int: '"£"#,##0', dec: '"£"#,##0.00' },
  元: { int: '#,##0"元"', dec: '#,##0.00"元"' },
}

/** El signo decimal del documento. 'unknown' cuando sus cifras no alcanzan para saberlo. */
export type DecimalMark = 'dot' | 'comma' | 'unknown'

/**
 * Qué dice una cifra sobre el signo decimal. Es segura si no admite otra lectura,
 * como "1.491.000" o "1,491,000.50". No es segura si solo parece decimal, como
 * "12,5". Las que admiten dos lecturas, como "1.322", y las que no son cifras,
 * como "01.02.2026", no dicen nada.
 */
function hintOf(digits: string): { mark: 'dot' | 'comma'; sure: boolean } | null {
  const marks = digits.replace(/[0-9]/g, '')
  const last = marks[marks.length - 1]
  if (last === undefined) return null
  const parts = digits.split(/[.,]/)
  // Una dirección de red como 192.168.100.200 tiene la forma de una cifra con miles, así que no cuenta.
  if (/^[0-9]+(?:\.[0-9]+){3}$/.test(digits) && parts.every((p) => Number(p) <= 255)) return null
  const groups = (from: string[]): boolean =>
    /^[1-9][0-9]{0,2}$/.test(from[0]!) && from.slice(1).every((g) => /^[0-9]{3}$/.test(g))
  const [own, other] = last === '.' ? (['dot', 'comma'] as const) : (['comma', 'dot'] as const)
  if (marks.length > 1 && marks.split('').every((c) => c === last)) {
    return groups(parts) ? { mark: other, sure: true } : null
  }
  if (marks.length > 1) {
    // Las dos marcas en la misma cifra: la última es la decimal y las demás agrupan miles.
    if (marks.indexOf(last) !== marks.length - 1) return null
    return groups(parts.slice(0, -1)) && parts.at(-1) !== '' ? { mark: own, sure: true } : null
  }
  if (parts[0] === '' || parts[1] === '' || groups(parts)) return null
  return { mark: own, sure: false }
}

/**
 * Decide el signo decimal del documento. Primero cuentan las cifras seguras de
 * todo el texto y, si no hay, las celdas que solo parecen decimales. Un "1.2" en
 * un párrafo no cuenta porque suele ser el número de una sección. Si no hay
 * ninguna señal decide `fallback`, que sale del idioma escogido, y si las señales
 * se contradicen el resultado es 'unknown'.
 */
export function detectDecimalMark(
  cells: Iterable<string>,
  prose: Iterable<string>,
  fallback: DecimalMark = 'unknown',
): DecimalMark {
  const sure = new Set<'dot' | 'comma'>()
  const likely = new Set<'dot' | 'comma'>()
  const read = (text: string, whole: boolean): void => {
    for (const digits of text.match(/[0-9]+(?:[.,][0-9]+)+/g) ?? []) {
      const hint = hintOf(digits)
      if (hint?.sure) sure.add(hint.mark)
      else if (hint && whole) likely.add(hint.mark)
    }
  }
  for (const c of cells) read(c, /^[-\s$¥￥€£元%0-9.,]+$/.test(c))
  for (const p of prose) read(p, false)
  const found = sure.size > 0 ? sure : likely
  if (found.size === 0) return fallback
  return found.size === 1 ? [...found][0]! : 'unknown'
}

/**
 * La cifra con coma de miles y punto decimal, que es como la leen las expresiones
 * de este archivo. Devuelve null si no se puede saber cuánto vale.
 */
function toDotDecimal(text: string, mark: DecimalMark): string | null {
  const digits = /^-?([0-9][0-9.,]*)$/.exec(text)?.[1]
  if (digits === undefined || !/[.,]/.test(digits)) return text
  const hint = hintOf(digits)
  // Una cifra que solo parece decimal no se impone sobre el formato del documento.
  const own = hint?.sure ? hint.mark : mark === 'unknown' ? hint?.mark : mark
  if (own === undefined) return null
  return own === 'dot' ? text : text.replace(/[.,]/g, (c) => (c === '.' ? ',' : '.'))
}

/** digits after the decimal point in the source text (0 = integer) */
function decimalDigits(text: string): number {
  const dot = text.indexOf('.')
  return dot < 0 ? 0 : text.length - dot - 1
}

function significantIntegerDigits(text: string): number {
  return text.replace(/[-,.]/g, '').replace(/^0+/, '').length
}

/**
 * the bare numeric part: plain or comma-grouped decimal. Returns null for
 * anything else — leading zeros, misplaced groups, dates, exponents-with-
 * commas all fall through to text.
 */
function parseBareNumber(
  source: string,
  mark: DecimalMark,
): { value: number; grouped: boolean; text: string } | null {
  const text = toDotDecimal(source, mark)
  if (text === null) return null
  if (PLAIN_NUMBER.test(text)) {
    // >15-digit integers (phone-adjacent serials) would silently round
    if (!text.includes('.') && !/[eE]/.test(text)) {
      if (significantIntegerDigits(text) > MAX_INTEGER_DIGITS) return null
    }
    const value = Number(text)
    return Number.isFinite(value) ? { value, grouped: false, text } : null
  }
  if (GROUPED_NUMBER.test(text)) {
    if (!text.includes('.')) {
      if (significantIntegerDigits(text) > MAX_INTEGER_DIGITS) return null
    }
    const value = Number(text.replaceAll(',', ''))
    return Number.isFinite(value) ? { value, grouped: true, text } : null
  }
  return null
}

/** percent format code matching the source's decimal places, e.g. "45.3%" → "0.0%" */
function percentFmt(digits: number): string {
  return digits === 0 ? '0%' : `0.${'0'.repeat(digits)}%`
}

/**
 * Classify one cell's text. Whitespace is trimmed for detection but the
 * returned text (when it stays text) is the caller's original string —
 * classification never rewrites content.
 */
export function parseCellValue(raw: string, mark: DecimalMark = 'dot'): ParsedCell {
  const text = raw.trim()
  const asText: ParsedText = { kind: 'text', text: raw }
  if (text === '') return asText

  const bare = parseBareNumber(text, mark)
  if (bare) {
    // a trailing decimal zero is authored precision ("31.10"): keep the
    // display faithful with a fixed-decimal format, or the sheet shows 31.1
    const dec = /\.([0-9]*0)$/.exec(bare.text)
    return {
      kind: 'number',
      value: bare.value,
      numFmt: bare.grouped
        ? bare.text.includes('.')
          ? '#,##0.00'
          : '#,##0'
        : dec
          ? `0.${'0'.repeat(dec[1]!.length)}`
          : 'General',
    }
  }

  const percent = PERCENT.exec(text)
  if (percent) {
    const num = parseBareNumber(percent[1]!, mark)
    if (num) {
      // ×100 sources are exact decimals; /100 reintroduces float noise
      // (45.3 / 100 = 0.45299999…) → round to the source's precision
      // toFixed() accepts 0-100 only, and a source may carry more decimals
      const digits = Math.min(decimalDigits(num.text) + 2, 100)
      return {
        kind: 'number',
        value: Number((num.value / 100).toFixed(digits)),
        numFmt: percentFmt(decimalDigits(num.text)),
      }
    }
    return asText
  }

  const prefix = CURRENCY_PREFIX.exec(text)
  if (prefix) {
    // a minus on both sides ("-$-45") is noise, not a number
    if (prefix[1] === '-' && prefix[3]!.startsWith('-')) return asText
    const num = parseBareNumber(prefix[3]!, mark)
    if (num) {
      const fmt = CURRENCY_FMT[prefix[2] === '￥' ? '¥' : prefix[2]!]!
      return {
        kind: 'number',
        value: prefix[1] === '-' ? -num.value : num.value,
        numFmt: decimalDigits(num.text) > 0 ? fmt.dec : fmt.int,
      }
    }
    return asText
  }

  const suffix = CURRENCY_SUFFIX.exec(text)
  if (suffix) {
    const num = parseBareNumber(suffix[1]!, mark)
    if (num) {
      const fmt = CURRENCY_FMT[suffix[2]!]!
      return {
        kind: 'number',
        value: num.value,
        numFmt: decimalDigits(num.text) > 0 ? fmt.dec : fmt.int,
      }
    }
    return asText
  }

  return asText
}
