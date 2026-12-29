/**
 * Archivo agregado para Entrehojas. Muchos PDF dibujan las viñetas como un cuadrito
 * o un círculo y no como una letra, así que el texto llega sin ellas y la lista
 * se pierde. Aquí cada viñeta dibujada se convierte en su letra.
 */
import { rectCenterY, rectHeight, rectWidth } from '../geometry'
import type { Fill, PageShapes, PdfChar } from '../ir'

/** tamaño de una viñeta, en tamaños de letra del renglón */
const MIN_EMS = 0.15
const MAX_EMS = 0.75
/** alto y ancho parecidos */
const MAX_ASPECT = 1.6
/** distancia entre la viñeta y la primera letra del renglón */
const MIN_GAP_EMS = 0.15
const MAX_GAP_EMS = 3
/** si hay otra letra así de cerca a la izquierda, la figura está dentro del texto */
const CLEAR_LEFT_EMS = 1

const WHITE = /^F[EF]F[EF]F[EF]$/i

/** pone en `chars` una letra por cada viñeta dibujada y saca su figura de `shapes` */
export function restoreDrawnBullets(chars: PdfChar[], shapes: PageShapes): void {
  const used = new Set<Fill>()
  const curved = new Set(shapes.curvedFills ?? [])
  const before = new Map<PdfChar, PdfChar>()
  const ink = chars.filter((c) => c.code > 0x20 && c.text.trim() !== '')
  for (const f of [...shapes.fills, ...curved]) {
    const w = rectWidth(f.box)
    const h = rectHeight(f.box)
    if (w <= 0 || h <= 0 || w > 30 || Math.max(w / h, h / w) > MAX_ASPECT || WHITE.test(f.color)) continue
    const cy = rectCenterY(f.box)
    const line = ink.filter((c) => cy > c.originY && cy < c.originY + 0.8 * c.fontSize)
    let first: PdfChar | undefined
    for (const c of line) if (c.box.x0 >= f.box.x1 && (!first || c.box.x0 < first.box.x0)) first = c
    if (!first || before.has(first)) continue
    const em = Math.max(first.fontSize, 1)
    const gap = first.box.x0 - f.box.x1
    if (Math.min(w, h) < MIN_EMS * em || Math.max(w, h) > MAX_EMS * em) continue
    if (gap < MIN_GAP_EMS * em || gap > MAX_GAP_EMS * em) continue
    if (line.some((c) => c.box.x0 < f.box.x1 && f.box.x0 - c.box.x1 < CLEAR_LEFT_EMS * em)) continue
    const text = curved.has(f) ? '•' : '▪'
    before.set(first, {
      ...first,
      code: text.codePointAt(0)!,
      text,
      box: { ...f.box },
      looseBox: { x0: f.box.x0, x1: f.box.x1, y0: first.looseBox.y0, y1: first.looseBox.y1 },
      originX: f.box.x0,
      color: f.color,
      isHyphen: false,
      script: 'common',
    })
    used.add(f)
  }
  if (used.size === 0) return
  const out = chars.flatMap((c) => (before.has(c) ? [before.get(c)!, c] : [c]))
  chars.length = 0
  for (const c of out) chars.push(c)
  shapes.fills = shapes.fills.filter((f) => !used.has(f))
  if (shapes.curvedFills) shapes.curvedFills = shapes.curvedFills.filter((f) => !used.has(f))
}
