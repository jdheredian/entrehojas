/**
 * Archivo agregado para Entrehojas. Una tabla sin bordes casi siempre trae una o
 * varias líneas horizontales, por ejemplo la que va bajo el encabezado. El motor
 * original las descartaba. Aquí cada línea se le asigna al borde de las celdas
 * que cubre, y Word y PowerPoint la vuelven a dibujar.
 */
import { minOf, maxOf, rectUnionAll } from '../geometry'
import type { CellRule, Stroke, TableBlock } from '../ir'

/** una línea de tabla es delgada */
const MAX_WIDTH_PT = 3
/** hasta esta distancia del texto, arriba o abajo de la tabla, la línea es de ella */
const OUTSIDE_PT = 8
/** la línea es de una celda si cubre esta parte de su ancho */
const MIN_CELL_COVER = 0.6

/** Anota las líneas en las celdas y devuelve las que usó. */
export function assignTableRules(tables: readonly TableBlock[], strokes: readonly Stroke[]): Set<Stroke> {
  const used = new Set<Stroke>()
  for (const table of tables) {
    if (table.confidence === undefined || table.sepRule !== undefined || table.form === true) continue
    const rows = table.rows.map((row) => row.flatMap((c) => c.blocks.map((b) => b.box)))
    if (rows.some((boxes) => boxes.length === 0)) continue
    const centers = rows.map((boxes) => {
      const box = rectUnionAll(boxes)
      return (box.y0 + box.y1) / 2
    })
    const top = maxOf(rows.flat().map((b) => b.y1)) + OUTSIDE_PT
    const bottom = minOf(rows.flat().map((b) => b.y0)) - OUTSIDE_PT
    for (const s of strokes) {
      const y = (s.box.y0 + s.box.y1) / 2
      if (s.orientation !== 'h' || s.widthPt > MAX_WIDTH_PT || y > top || y < bottom) continue
      const rule: CellRule = { color: s.color, widthPt: s.widthPt }
      // cuántas filas quedan por encima de la línea
      const above = centers.filter((c) => c > y).length
      const row = table.rows[Math.max(0, above - 1)]!
      for (const cell of row) {
        const cover = Math.min(s.box.x1, cell.box.x1) - Math.max(s.box.x0, cell.box.x0)
        if (cover < MIN_CELL_COVER * (cell.box.x1 - cell.box.x0)) continue
        cell.rules = { ...cell.rules, [above === 0 ? 'top' : 'bottom']: rule }
        used.add(s)
      }
    }
  }
  return used
}
