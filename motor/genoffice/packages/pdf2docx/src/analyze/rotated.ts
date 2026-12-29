/**
 * Archivo agregado para Entrehojas. Encuentra el texto girado de una página que
 * por lo demás se lee derecha. El motor original lo metía en los renglones letra
 * por letra. Aquí se junta por grupos, que extract/index.ts dibuja como imagen.
 */
import { rectUnion, type Rect } from '../geometry'
import type { PdfChar } from '../ir'

/** dos letras giradas son del mismo grupo si están a menos de esto, en tamaños de letra */
const NEAR_EMS = 1.2
const PAD_PT = 1

export interface Rotated {
  /** cajas para dibujar como imagen */
  regions: Rect[]
  /** letras que salen del texto */
  chars: Set<PdfChar>
}

export function rotatedRegions(chars: readonly PdfChar[], minAngle: number): Rotated {
  const ink = chars.filter((c) => !c.isGenerated && c.code > 0x20)
  const turned = ink.filter((c) => Math.abs(c.angle) > minAngle)
  const out: Rotated = { regions: [], chars: new Set() }
  if (turned.length === 0) return out
  const groups: Array<{ box: Rect; chars: PdfChar[] }> = []
  for (const c of turned) {
    const d = NEAR_EMS * c.fontSize
    const near = groups.filter((g) => c.box.x0 <= g.box.x1 + d && c.box.x1 >= g.box.x0 - d && c.box.y0 <= g.box.y1 + d && c.box.y1 >= g.box.y0 - d)
    const merged = { box: near.reduce((b, g) => rectUnion(b, g.box), c.box), chars: [...near.flatMap((g) => g.chars), c] }
    for (const g of near) groups.splice(groups.indexOf(g), 1)
    groups.push(merged)
  }
  const straight = ink.filter((c) => Math.abs(c.angle) <= minAngle)
  for (const g of groups) {
    for (const c of g.chars) out.chars.add(c)
    const box = { x0: g.box.x0 - PAD_PT, y0: g.box.y0 - PAD_PT, x1: g.box.x1 + PAD_PT, y1: g.box.y1 + PAD_PT }
    // una marca de agua en diagonal tapa el texto derecho, y su imagen lo repetiría
    const over = straight.some((c) => {
      const x = (c.box.x0 + c.box.x1) / 2
      const y = (c.box.y0 + c.box.y1) / 2
      return x > box.x0 && x < box.x1 && y > box.y0 && y < box.y1
    })
    if (!over) out.regions.push(box)
  }
  // los espacios que iban entre letras giradas también salen
  for (const c of chars) if (Math.abs(c.angle) > minAngle) out.chars.add(c)
  return out
}
