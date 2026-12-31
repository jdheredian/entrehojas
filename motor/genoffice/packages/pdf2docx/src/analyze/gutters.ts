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

/** una parte de la página, de y0 a y1, con las franjas que separan sus columnas */
export interface ColumnZone {
  y0: number
  y1: number
  gutters: Interval[]
}

interface Channel extends ColumnZone {
  lo: number
  hi: number
}

const overlap = (a: ColumnZone, b: ColumnZone): number =>
  Math.min(a.y1, b.y1) - Math.max(a.y0, b.y0)
const heightOf = (z: ColumnZone): number => z.y1 - z.y0

/** tramos en blanco de una vertical, entre el borde de abajo y el de arriba de lo escrito */
function freeRuns(ink: Array<[number, number]>, bottom: number, top: number, min: number): ColumnZone[] {
  ink.sort((a, b) => a[0] - b[0])
  const runs: ColumnZone[] = []
  let cursor = bottom
  for (const [lo, hi] of [...ink, [top, top] as [number, number]]) {
    if (lo - cursor >= min) runs.push({ y0: cursor, y1: lo, gutters: [] })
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

/** true si las letras forman una o más columnas de texto corrido */
function isRunningText(chars: readonly PdfChar[], minWidth: number, em: number): boolean {
  if (chars.length === 0) return false
  const width = maxOf(chars.map((c) => c.box.x1)) - minOf(chars.map((c) => c.box.x0))
  if (width < minWidth) return false
  const lines: PdfChar[][] = []
  for (const c of [...chars].sort((a, b) => b.originY - a.originY)) {
    const last = lines[lines.length - 1]
    if (last && last[0]!.originY - c.originY < 0.5 * em) last.push(c)
    else lines.push([c])
  }
  const enough = FULL_LINE_RATIO * width
  const full = lines.filter((l) => maxOf(l.map((c) => c.box.x1)) - minOf(l.map((c) => c.box.x0)) >= enough)
  const prose = full.filter((l) => textLength(l, FULL_LINE_RATIO * minWidth, MAX_WORD_GAP_EMS * em) >= enough)
  return lines.length >= MIN_LINES && full.length >= FULL_LINES_SHARE * lines.length && prose.length >= MIN_PROSE_LINES
}

/**
 * Las zonas a varias columnas de la página, de arriba abajo. `obstacles` son las
 * imágenes y las tablas con bordes, que cortan la franja igual que un título.
 */
export function detectColumnZones(
  chars: readonly PdfChar[],
  obstacles: readonly Rect[],
): ColumnZone[] {
  const ink = chars.filter((c) => c.code > 0x20 && c.code !== 0xa0 && c.text.trim() !== '')
  if (ink.length < 100) return []
  const em = median(ink.map((c) => c.fontSize)) || 10
  const left = minOf(ink.map((c) => c.box.x0))
  const right = maxOf(ink.map((c) => c.box.x1))
  const bottom = minOf(ink.map((c) => c.box.y0))
  const top = maxOf(ink.map((c) => c.box.y1))
  const minHeight = Math.max(MIN_HEIGHT_PT, MIN_LINES * 1.2 * em)

  // Cada columna de un punto de ancho guarda qué alturas tienen tinta.
  const bins: Array<Array<[number, number]>> = Array.from({ length: Math.ceil(right - left) }, () => [])
  const mark = (b: Rect): void => {
    const from = Math.max(0, Math.floor(b.x0 - left))
    const to = Math.min(bins.length - 1, Math.floor(b.x1 - left))
    for (let i = from; i <= to; i++) bins[i]!.push([b.y0, b.y1])
  }
  for (const c of ink) mark(c.box)
  for (const o of obstacles) mark(o)

  // Los tramos en blanco de verticales vecinas forman una franja. Una franja que cruza el final de un renglón
  // corto es menos alta que la de verdad, así que se queda la más alta de las que se tocan.
  const channels: Channel[] = []
  let open: Channel[] = []
  bins.forEach((bin, i) => {
    const next: Channel[] = []
    for (const run of freeRuns(bin, bottom, top, minHeight)) {
      const prev = open.find((o) => overlap(o, run) >= 0.95 * Math.max(heightOf(o), heightOf(run)))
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

  const minWidth = MIN_COLUMN_SHARE * (right - left)
  const zones: ColumnZone[] = []
  for (const c of channels.sort((a, b) => heightOf(b) - heightOf(a))) {
    if (c.hi - c.lo < MIN_GAP_EMS * em) continue
    const clash = zones.filter((z) => overlap(z, c) > 0)
    const zone = clash[0] ?? { y0: c.y0, y1: c.y1, gutters: [] }
    if (clash.length > 1 || (clash.length === 1 && overlap(zone, c) < SAME_ZONE_OVERLAP * heightOf(zone))) continue
    const trial = { y0: Math.max(zone.y0, c.y0), y1: Math.min(zone.y1, c.y1), gutters: [...zone.gutters, { lo: c.lo, hi: c.hi }] }
    trial.gutters.sort((a, b) => a.lo - b.lo)
    if (!splitByZone(ink, trial).every((col) => isRunningText(col, minWidth, em))) continue
    if (clash.length === 0) zones.push(trial)
    else Object.assign(zone, trial)
  }
  return zones.sort((a, b) => b.y1 - a.y1)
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
