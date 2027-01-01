/**
 * Archivo agregado para Entrehojas. Reconoce una página a dos o más columnas de
 * texto antes de buscar renglones y tablas.
 *
 * El motor original buscaba tablas sin bordes en todo el ancho de la página, y
 * con columnas muy juntas, como las 10 pt de LaTeX, una tabla de la columna
 * izquierda se quedaba con el texto que tenía al lado en la derecha. Aquí se
 * busca la franja vertical en blanco que separa las columnas. Solo cuenta si a
 * cada lado hay texto corrido, es decir renglones que llenan su columna. Las
 * celdas de una tabla son cortas, aunque entre todas ocupen el ancho de la
 * página, así que un renglón partido en tramos cortos no cuenta como lleno.
 *
 * Una tabla ancha puede tener un hueco justo en esa franja. La distinguen las
 * líneas dibujadas que pasan por encima del texto de las dos columnas: cortan
 * la franja, y cada tramo se queda solo si sigue siendo texto a dos columnas.
 * Si hay duda, la página se lee como una sola columna.
 */
import type { Interval, Rect } from '../geometry'
import { maxOf, median, minOf } from '../geometry'
import type { PdfChar } from '../ir'

/** alto mínimo de la franja, en renglones y en puntos */
const MIN_LINES = 6
const MIN_HEIGHT_PT = 80
/** ancho mínimo de la franja, en tamaños de letra */
const MIN_GAP_EMS = 0.7
/** cada columna ocupa al menos esta parte del ancho escrito de la página */
const MIN_COLUMN_SHARE = 0.2
/** un renglón está lleno si ocupa esta parte del ancho de su columna… */
const FULL_LINE_RATIO = 0.8
/** …y en cada columna lo está al menos esta parte de los renglones */
const FULL_LINES_SHARE = 0.35
/** de los llenos, los que son texto corrido y no la fila de una tabla que cabe en la columna… */
const MIN_PROSE_LINES = 2
/** …donde un hueco mayor, en tamaños de letra, separa celdas y no palabras */
const MAX_WORD_GAP_EMS = 1.5
/** dos franjas van en la misma zona si coinciden en esta parte de su alto */
const SAME_ZONE_OVERLAP = 0.8
/** una línea dibujada separa al menos estos renglones */
const MIN_PART_LINES = 2
/** una letra con más de este ángulo, en radianes (unos 15°), está girada y no hace parte de un renglón */
const ROTATED_RAD = 0.26
/** con menos letras que estas, la página no tiene columnas que valga la pena separar */
const MIN_CHARS = 100

/** una parte de la página, de y0 a y1, con las franjas que separan sus columnas */
export interface ColumnZone {
  y0: number
  y1: number
  gutters: Interval[]
}

interface VerticalRun {
  y0: number
  y1: number
}

interface Channel extends VerticalRun {
  lo: number
  hi: number
}

const heightOf = (r: VerticalRun): number => r.y1 - r.y0
const sharedHeight = (a: VerticalRun, b: VerticalRun): number =>
  Math.min(a.y1, b.y1) - Math.max(a.y0, b.y0)

/** tramos en blanco de una vertical, entre el borde de abajo y el de arriba de lo escrito */
function blankRuns(
  ink: Array<[number, number]>,
  bottom: number,
  top: number,
  minHeight: number,
): VerticalRun[] {
  ink.sort((a, b) => a[0] - b[0])
  const runs: VerticalRun[] = []
  let cursor = bottom
  for (const [lo, hi] of [...ink, [top, top] as [number, number]]) {
    if (lo - cursor >= minHeight) runs.push({ y0: cursor, y1: lo })
    cursor = Math.max(cursor, hi)
  }
  return runs
}

/**
 * Cuánto de un renglón es texto corrido: los tramos sin huecos, siempre que cada
 * uno alcance a ser una columna. Al otro lado de una franja puede haber todavía
 * dos columnas, y por eso se suman, pero las celdas de una fila son cortas.
 */
function textLength(line: PdfChar[], minStretch: number, maxGap: number): number {
  line.sort((a, b) => a.box.x0 - b.box.x0)
  const stretches: Interval[] = []
  for (const { box } of line) {
    const last = stretches[stretches.length - 1]
    if (last && box.x0 - last.hi <= maxGap) last.hi = Math.max(last.hi, box.x1)
    else stretches.push({ lo: box.x0, hi: box.x1 })
  }
  return stretches.reduce((sum, s) => sum + (s.hi - s.lo >= minStretch ? s.hi - s.lo : 0), 0)
}

/** el texto corrido de una columna: qué parte de los renglones es y cuántos tiene el párrafo más largo */
interface ColumnText {
  share: number
  paragraph: number
}

/** sin valor si las letras no forman una o más columnas con algo de texto corrido */
function columnText(
  chars: readonly PdfChar[],
  minWidth: number,
  em: number,
): ColumnText | undefined {
  if (chars.length === 0) return undefined
  const width = maxOf(chars.map((c) => c.box.x1)) - minOf(chars.map((c) => c.box.x0))
  if (width < minWidth) return undefined
  const lines: PdfChar[][] = []
  for (const c of [...chars].sort((a, b) => b.originY - a.originY)) {
    const last = lines[lines.length - 1]
    if (last && last[0]!.originY - c.originY < 0.5 * em) last.push(c)
    else lines.push([c])
  }
  const minLength = FULL_LINE_RATIO * width
  const minStretch = FULL_LINE_RATIO * minWidth
  let full = 0
  let prose = 0
  let run = 0
  let paragraph = 0
  for (const l of lines) {
    if (maxOf(l.map((c) => c.box.x1)) - minOf(l.map((c) => c.box.x0)) >= minLength) full++
    const runs = textLength(l, minStretch, MAX_WORD_GAP_EMS * em) >= minLength
    run = runs ? run + 1 : 0
    if (runs) prose++
    paragraph = Math.max(paragraph, run)
  }
  if (lines.length < MIN_LINES || full < FULL_LINES_SHARE * lines.length) return undefined
  return prose >= MIN_PROSE_LINES ? { share: prose / lines.length, paragraph } : undefined
}

/**
 * true si todas las columnas tienen algo de texto corrido. Con líneas dibujadas a
 * los dos lados de la franja la zona puede ser una tabla, así que además hacen
 * falta dos columnas de texto, o una con un párrafo completo al lado de otra que
 * puede ser casi toda una tabla.
 */
function areTextColumns(
  columns: readonly PdfChar[][],
  minWidth: number,
  em: number,
  ruled: boolean,
): boolean {
  const texts = columns.map((col) => columnText(col, minWidth, em))
  return texts.every((text, i) => {
    if (!text) return false
    const prev = texts[i - 1]
    if (!prev || !ruled) return i === 0 || !ruled
    const mostlyText = [prev, text].filter((t) => t.share >= FULL_LINES_SHARE)
    return mostlyText.length === 2 || mostlyText.some((t) => t.paragraph >= MIN_LINES)
  })
}

/** junta las líneas de una misma altura que se tocan, porque hay tablas que dibujan un pedazo por celda */
function joinRules(rules: readonly Rect[]): Rect[] {
  const joined: Rect[] = []
  for (const r of [...rules].sort((a, b) => a.x0 - b.x0)) {
    const prev = joined.find((j) => Math.abs(j.y0 - r.y0) <= 1 && r.x0 - j.x1 <= 2)
    if (prev) prev.x1 = Math.max(prev.x1, r.x1)
    else joined.push({ ...r })
  }
  return joined
}

/** alturas, de abajo arriba, de las líneas que pasan por encima del texto de dos columnas vecinas */
function rulesAcross(
  zone: ColumnZone,
  columns: readonly PdfChar[][],
  rules: readonly Rect[],
  em: number,
): number[] {
  const ends = columns.map((col) => ({
    lo: minOf(col.map((c) => c.box.x0)),
    hi: maxOf(col.map((c) => c.box.x1)),
  }))
  return rules
    .filter((r) => ends.some((e, i) => i > 0 && r.x0 < ends[i - 1]!.hi - em && r.x1 > e.lo + em))
    .map((r) => (r.y0 + r.y1) / 2)
    .filter((y) => y > zone.y0 - em && y < zone.y1 + em)
    .sort((a, b) => a - b)
}

/**
 * Las zonas a varias columnas de la página, de arriba abajo. `obstacles` son las
 * imágenes y las tablas con bordes, que cortan la franja igual que un título.
 * `rules` son las líneas horizontales dibujadas en la página.
 */
export function detectColumnZones(
  chars: readonly PdfChar[],
  obstacles: readonly Rect[],
  rules: readonly Rect[] = [],
): ColumnZone[] {
  const ink = chars.filter((c) => c.code > 0x20 && c.code !== 0xa0 && c.text.trim() !== '')
  if (ink.length < MIN_CHARS) return []
  const em = median(ink.map((c) => c.fontSize)) || 10
  const left = minOf(ink.map((c) => c.box.x0))
  const right = maxOf(ink.map((c) => c.box.x1))
  const bottom = minOf(ink.map((c) => c.box.y0))
  const top = maxOf(ink.map((c) => c.box.y1))
  const minHeight = Math.max(MIN_HEIGHT_PT, MIN_LINES * 1.2 * em)

  // Cada columna de un punto de ancho guarda qué alturas tienen tinta.
  const bins: Array<Array<[number, number]>> = Array.from(
    { length: Math.ceil(right - left) },
    () => [],
  )
  const mark = (b: Rect): void => {
    const from = Math.max(0, Math.floor(b.x0 - left))
    const to = Math.min(bins.length - 1, Math.floor(b.x1 - left))
    for (let i = from; i <= to; i++) bins[i]!.push([b.y0, b.y1])
  }
  for (const c of ink) mark(c.box)
  for (const o of obstacles) mark(o)

  // Los tramos en blanco de verticales vecinas que coinciden en altura forman una franja.
  const channels: Channel[] = []
  let open: Channel[] = []
  bins.forEach((bin, i) => {
    const next: Channel[] = []
    for (const run of blankRuns(bin, bottom, top, minHeight)) {
      const prev = open.find(
        (o) => sharedHeight(o, run) >= 0.95 * Math.max(heightOf(o), heightOf(run)),
      )
      if (prev) {
        prev.hi = left + i + 1
        prev.y0 = Math.max(prev.y0, run.y0)
        prev.y1 = Math.min(prev.y1, run.y1)
        next.push(prev)
      } else {
        const fresh = { ...run, lo: left + i, hi: left + i + 1 }
        channels.push(fresh)
        next.push(fresh)
      }
    }
    open = next
  })

  // Una franja que cruza el final de un renglón corto es menos alta que la de verdad, así que se empieza por
  // la más alta de las que se tocan.
  const minWidth = MIN_COLUMN_SHARE * (right - left)
  const upright = ink.filter((c) => Math.abs(c.angle) <= ROTATED_RAD)
  const wholeRules = joinRules(rules)
  const across = (z: ColumnZone): number[] => rulesAcross(z, splitByZone(upright, z), wholeRules, em)
  const isZone = (z: ColumnZone, ruled: boolean): boolean =>
    areTextColumns(splitByZone(upright, z), minWidth, em, ruled)
  const zones: ColumnZone[] = []
  for (const c of channels.sort((a, b) => heightOf(b) - heightOf(a))) {
    if (c.hi - c.lo < MIN_GAP_EMS * em) continue
    const touching = zones.filter((z) => sharedHeight(z, c) > 0)
    if (touching.length > 1) continue
    const zone = touching[0]
    if (zone && sharedHeight(zone, c) < SAME_ZONE_OVERLAP * heightOf(zone)) continue
    const trial: ColumnZone = {
      y0: Math.max(zone?.y0 ?? c.y0, c.y0),
      y1: Math.min(zone?.y1 ?? c.y1, c.y1),
      gutters: [...(zone?.gutters ?? []), { lo: c.lo, hi: c.hi }].sort((a, b) => a.lo - b.lo),
    }
    if (!isZone(trial, across(trial).length > 0)) continue
    if (zone) Object.assign(zone, trial)
    else zones.push(trial)
  }
  // Las líneas de una tabla ancha cortan la zona en tramos. Nunca crean una zona, solo la acortan o piden más
  // texto en ella. Un solo renglón en el borde, como el encabezado de la página, no es razón para cortar.
  const minPart = MIN_PART_LINES * 1.2 * em
  return zones
    .flatMap((z) => {
      const ys = across(z)
      if (ys.length === 0) return [z]
      const cuts = ys.filter((y) => y - z.y0 >= minPart && z.y1 - y >= minPart)
      const parts = [...cuts, z.y1].map((y1, i) => ({ ...z, y0: cuts[i - 1] ?? z.y0, y1 }))
      return parts.filter((p) => heightOf(p) >= minHeight && isZone(p, true))
    })
    .sort((a, b) => b.y1 - a.y1)
}

const inZone = (z: ColumnZone, b: Rect): boolean => {
  const cy = (b.y0 + b.y1) / 2
  return cy >= z.y0 && cy <= z.y1
}

/** reparte lo que cae en la zona entre sus columnas, de izquierda a derecha */
export function splitByZone<T extends { box: Rect }>(items: readonly T[], zone: ColumnZone): T[][] {
  const columns: T[][] = Array.from({ length: zone.gutters.length + 1 }, () => [])
  for (const it of items) {
    if (!inZone(zone, it.box)) continue
    const cx = (it.box.x0 + it.box.x1) / 2
    const k = zone.gutters.findIndex((g) => cx < (g.lo + g.hi) / 2)
    columns[k < 0 ? zone.gutters.length : k]!.push(it)
  }
  return columns
}

/** lo que queda por fuera de las zonas, en grupos de arriba abajo */
export function groupsOutsideZones<T extends { box: Rect }>(items: readonly T[], zones: readonly ColumnZone[]): T[][] {
  const groups: T[][] = Array.from({ length: zones.length + 1 }, () => [])
  for (const it of items) {
    if (zones.some((z) => inZone(z, it.box))) continue
    const cy = (it.box.y0 + it.box.y1) / 2
    groups[zones.filter((z) => z.y0 > cy).length]!.push(it)
  }
  return groups.filter((g) => g.length > 0)
}

/** parte la página en grupos que nunca comparten renglón: cada columna, y lo que queda entre zonas */
export function splitByZones<T extends { box: Rect }>(items: readonly T[], zones: readonly ColumnZone[]): T[][] {
  if (zones.length === 0) return [[...items]]
  return [...groupsOutsideZones(items, zones), ...zones.flatMap((z) => splitByZone(items, z))].filter((g) => g.length > 0)
}
