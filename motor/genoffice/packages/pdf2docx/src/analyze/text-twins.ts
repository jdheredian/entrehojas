/**
 * Archivo agregado para Entrehojas. Word para Windows no incrusta algunas letras y
 * en su lugar pinta cada renglón como una imagen, con el texto debajo. El motor
 * original dejaba los dos, así que el resultado mostraba todo dos veces. Aquí se
 * reconoce esa página y se quitan las imágenes, porque el texto dice lo mismo.
 */
import { intersectArea, maxOf, median, minOf, rectArea, type Rect } from '../geometry'
import type { PdfChar } from '../ir'

/** la imagen de un renglón no es más alta que esto, en tamaños de letra */
const MAX_HEIGHT_EMS = 2.4
/** y el texto que tiene debajo ocupa al menos esta parte de su ancho */
const MIN_WIDTH_SHARE = 0.65
/** la página es de este tipo si hay tantos renglones así… */
const MIN_TWINS = 4
/** …y tapan esta parte de las letras */
const MIN_CHAR_SHARE = 0.4

export function dropTextTwins<T extends { box: Rect }>(images: readonly T[], chars: readonly PdfChar[]): T[] {
  if (images.length < MIN_TWINS) return [...images]
  const ink = chars.filter((c) => !c.isGenerated && c.code > 0x20)
  const inside = (b: Rect): PdfChar[] =>
    ink.filter((c) => {
      const x = (c.box.x0 + c.box.x1) / 2
      const y = (c.box.y0 + c.box.y1) / 2
      return x >= b.x0 && x <= b.x1 && y >= b.y0 && y <= b.y1
    })
  const covered = new Set<PdfChar>()
  const twins: T[] = []
  const rest: T[] = []
  for (const img of images) {
    const under = inside(img.box)
    const line = under.length > 0 && img.box.y1 - img.box.y0 <= MAX_HEIGHT_EMS * median(under.map((c) => c.fontSize))
    const width = line ? maxOf(under.map((c) => c.box.x1)) - minOf(under.map((c) => c.box.x0)) : 0
    if (width >= MIN_WIDTH_SHARE * (img.box.x1 - img.box.x0)) {
      twins.push(img)
      for (const c of under) covered.add(c)
    } else rest.push(img)
  }
  if (twins.length < MIN_TWINS || covered.size < MIN_CHAR_SHARE * ink.length) return [...images]
  // los pedazos que solo traen un espacio o un guion también son texto: van en el mismo renglón
  const height = maxOf(twins.map((t) => t.box.y1 - t.box.y0))
  return rest.filter((img) => {
    if (img.box.y1 - img.box.y0 > height || img.box.x1 - img.box.x0 > 2 * height) return true
    const wide = { ...img.box, x0: img.box.x0 - height, x1: img.box.x1 + height }
    return !twins.some((t) => intersectArea(wide, t.box) > 0.2 * rectArea(img.box))
  })
}
