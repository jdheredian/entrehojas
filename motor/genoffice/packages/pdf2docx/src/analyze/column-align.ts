/**
 * Archivo agregado para Entrehojas. Decide si las celdas de una columna van a la
 * derecha o al centro. Una celda sola no lo dice, porque un texto corto cabe
 * igual en cualquier lado, pero la columna completa sí: si los textos tienen
 * largos distintos y terminan en la misma vertical, van a la derecha.
 */
import type { Rect } from '../geometry'
import { median, rectCenterX, rectUnionAll } from '../geometry'
import type { TableBlock, TableCellBlock } from '../ir'

/**
 * dos bordes coinciden si están a menos de esta parte del tamaño de letra. Un 1
 * suelto deja aire a su derecha, así que no basta con pedir que sean iguales
 */
const EDGE_TOL_EMS = 0.2
/** parte de las celdas de la columna que tiene que coincidir */
const MIN_SHARE = 0.7

interface Entry {
  cell: TableCellBlock
  ink: Rect
  start: number
  end: number
}

type Edge = 'left' | 'right' | 'center'
const EDGES: Record<Edge, (r: Rect) => number> = {
  left: (r) => r.x0,
  right: (r) => r.x1,
  center: rectCenterX,
}

const fontSizeOf = (cell: TableCellBlock): number => cell.blocks[0]?.lines[0]?.spans[0]?.fontSize ?? 10

function entriesOf(table: TableBlock): Entry[] {
  return table.rows.flatMap((row) => {
    let col = 0
    return row.flatMap((cell) => {
      const start = col
      col += Math.max(1, cell.gridSpan)
      if (cell.vMerge === 'continue' || cell.blocks.length === 0) return []
      return [{ cell, ink: rectUnionAll(cell.blocks.map((b) => b.box)), start, end: col - 1 }]
    })
  })
}

/** la vertical en que coincide la columna, y la parte de las celdas que la cumple */
function consensus(entries: readonly Entry[], edge: Edge, tol: number): { at: number; share: number } {
  const values = entries.map((e) => EDGES[edge](e.ink))
  const at = median(values)
  return { at, share: values.filter((v) => Math.abs(v - at) <= tol).length / values.length }
}

export function alignTableColumns(table: TableBlock): void {
  if (table.sepRule !== undefined || table.form === true) return
  const entries = entriesOf(table)
  for (let c = 0; c < table.colWidthsPt.length; c++) {
    const own = entries.filter((e) => e.start === c && e.end === c)
    if (own.length < 2) continue
    const tol = EDGE_TOL_EMS * (median(own.map((e) => fontSizeOf(e.cell))) || 10)
    const left = consensus(own, 'left', tol)
    const right = consensus(own, 'right', tol)
    const center = consensus(own, 'center', tol)
    const best = Math.max(left.share, right.share, center.share)
    // si los bordes izquierdos coinciden igual de bien, se queda como estaba
    if (best < MIN_SHARE || left.share === best) continue
    const edge: Edge = right.share === best ? 'right' : 'center'
    const at = edge === 'right' ? right.at : center.at
    for (const e of entries) {
      if (e.end !== c || (edge === 'center' && e.start !== c)) continue
      if (Math.abs(EDGES[edge](e.ink) - at) > tol) continue
      for (const b of e.cell.blocks) if (b.align === 'left') Object.assign(b, { align: edge, firstLineIndentPt: 0 })
    }
  }
}
