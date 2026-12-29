/**
 * Archivo agregado para Entrehojas. Encuentra las fórmulas que van en su propio
 * renglón. Sus piezas están a varias alturas (fracciones, límites, exponentes) y
 * el motor original las volvía renglones encimados. extract/index.ts las dibuja
 * como imagen, igual que una figura. Las fórmulas dentro de un párrafo siguen
 * siendo texto.
 */
import { rectUnion, type Rect } from '../geometry'
import type { PdfChar } from '../ir'

/** letras que solo traen símbolos de matemáticas (LaTeX, MathType y Word) */
const MATH_FONT =
  /^(cm ?(mi|sy|ex|bsy|mib)|mt ?(sy|gu|ex|mi)|rmtmi|ms[ab]m|eu[fr][mb]|eus|rsfs|(new)?[tp]x ?(sy|mi|ex)|.*\bmath)|math/i
/** LaTeX escribe con esta familia las fórmulas y, si no se cambia la letra, también el texto */
const TEX_FONT = /^(computer modern|cm ?r|latin modern|lm ?roman)/i
/** con más de esta parte de la página, es la letra del texto */
const TEX_BODY_SHARE = 0.4
const SYMBOL = /[\p{Sm}\p{Script=Greek}∗]/u
const RELATION = /[=<>≤≥≈≡∝∼≃≅∈⊂⊆→⇒≠≺≻≪≫]/
const EQUATION_NUMBER = /^\(?[A-Z]?\.?\d+(\.\d+)*[a-z]?\)$/
/** el número pegado al final del renglón de la fórmula */
const NUMBERED_END = /\((\d{1,3}|[A-Z]\.?\d+)\)$/
const WORD = /\p{L}{3,}/gu
const LONG_WORD = /\p{L}{3,}/u
/** sin número, una fórmula aparte empieza al menos así de adentro, en tamaños de letra */
const INDENT_EMS = 1.2
/** un trozo de renglón con estas palabras o más es prosa */
const PROSE_WORDS = 3
/** una tabla también usa el signo menos de estas letras, pero casi todo son cifras */
const MAX_DIGIT_SHARE = 0.5
const MAX_PAGE_SHARE = 0.4
const PAD_PT = 2

interface Piece {
  box: Rect
  chars: PdfChar[]
  size: number
  baseline: number
  text: string
  math: number
  prose: boolean
}

const midY = (r: Rect): number => (r.y0 + r.y1) / 2

/** trozos de renglón: misma línea base y sin espacios anchos entre las letras */
function piecesOf(ink: PdfChar[], isMath: (c: PdfChar) => boolean): Piece[] {
  const rows: PdfChar[][] = []
  for (const c of [...ink].sort((a, b) => b.originY - a.originY)) {
    const row = rows[rows.length - 1]
    if (row && Math.abs(row[0]!.originY - c.originY) <= 0.15 * c.fontSize) row.push(c)
    else rows.push([c])
  }
  const out: Piece[] = []
  for (const row of rows) {
    row.sort((a, b) => a.box.x0 - b.box.x0)
    let cur: PdfChar[] = []
    const close = (): void => {
      if (cur.length === 0) return
      let text = ''
      cur.forEach((c, i) => {
        if (i > 0 && c.box.x0 - cur[i - 1]!.box.x1 > 0.18 * c.fontSize) text += ' '
        text += c.text
      })
      out.push({
        box: cur.map((c) => c.box).reduce((a, b) => rectUnion(a, b)),
        chars: cur,
        size: Math.max(...cur.map((c) => c.fontSize)),
        baseline: cur[0]!.originY,
        text: text.trim(),
        math: cur.filter(isMath).length,
        prose: (text.match(WORD)?.length ?? 0) >= PROSE_WORDS,
      })
      cur = []
    }
    for (const c of row) {
      const prev = cur[cur.length - 1]
      if (prev && c.box.x0 - prev.box.x1 > 1.2 * Math.max(c.fontSize, prev.fontSize)) close()
      cur.push(c)
    }
    close()
  }
  return out
}

export function formulaRegions(chars: readonly PdfChar[], pageHeightPt: number): Rect[] {
  const ink = chars.filter((c) => !c.isGenerated && c.code > 0x20 && !c.invisible)
  const texBody = ink.filter((c) => TEX_FONT.test(c.fontFamily)).length > TEX_BODY_SHARE * ink.length
  const isMath = (c: PdfChar): boolean =>
    MATH_FONT.test(c.fontFamily) || (TEX_FONT.test(c.fontFamily) && (!texBody || c.italic || SYMBOL.test(c.text)))
  if (ink.filter(isMath).length < 2) return []
  const pieces = piecesOf(ink, isMath)
  const prose = pieces.filter((p) => p.prose)
  // los exponentes y símbolos de un renglón de prosa son parte de ese renglón
  const loose = pieces.filter(
    (p) =>
      !p.prose &&
      !prose.some(
        (q) =>
          midY(p.box) > q.baseline - 0.35 * q.size &&
          midY(p.box) < q.baseline + 0.95 * q.size &&
          p.box.x0 < q.box.x1 + 2.5 * q.size &&
          p.box.x1 > q.box.x0 - 2.5 * q.size,
      ),
  )
  const groups: { box: Rect; pieces: Piece[] }[] = loose.filter((p) => p.math > 0).map((p) => ({ box: p.box, pieces: [p] }))
  const rest = new Set(loose.filter((p) => p.math === 0))
  for (let changed = true; changed; ) {
    changed = false
    for (let i = 0; i < groups.length; i++) {
      const g = groups[i]!
      const size = Math.max(...g.pieces.map((p) => p.size))
      const touches = (b: Rect, dx: number, dy: number): boolean =>
        b.x0 <= g.box.x1 + dx * size && b.x1 >= g.box.x0 - dx * size && b.y0 <= g.box.y1 + dy * size && b.y1 >= g.box.y0 - dy * size
      for (let j = groups.length - 1; j > i; j--) {
        if (!touches(groups[j]!.box, 3, 0.9)) continue
        g.box = rectUnion(g.box, groups[j]!.box)
        g.pieces.push(...groups[j]!.pieces)
        groups.splice(j, 1)
        changed = true
      }
      for (const p of rest) {
        const level = midY(p.box) > g.box.y0 && midY(p.box) < g.box.y1
        const near = level ? touches(p.box, 3, 0) : !LONG_WORD.test(p.text) && touches(p.box, 0, 0.65)
        if (!near) continue
        g.box = rectUnion(g.box, p.box)
        g.pieces.push(p)
        rest.delete(p)
        changed = true
      }
    }
  }
  const out: Rect[] = []
  for (const g of groups) {
    const all = g.pieces.flatMap((p) => p.chars)
    const text = all.map((c) => c.text).join('')
    if (!RELATION.test(text) || g.pieces.reduce((n, p) => n + p.math, 0) < 2) continue
    if (all.filter((c) => /\d/.test(c.text)).length > MAX_DIGIT_SHARE * all.length) continue
    if (g.box.y1 - g.box.y0 > MAX_PAGE_SHARE * pageHeightPt) continue
    const midGroup = midY(g.box)
    const near = prose
      .filter((q) => q.box.x0 < g.box.x1 && q.box.x1 > g.box.x0)
      .sort((a, b) => Math.abs(midY(a.box) - midGroup) - Math.abs(midY(b.box) - midGroup))
      .slice(0, 4)
    const size = Math.max(...g.pieces.map((p) => p.size))
    const column = near.map((q) => q.box).reduce((a, b) => rectUnion(a, b), g.box)
    const beside = loose.filter((p) => {
      const x = (p.box.x0 + p.box.x1) / 2
      return !g.pieces.includes(p) && midY(p.box) > g.box.y0 && midY(p.box) < g.box.y1 && x > column.x0 - size && x < column.x1 + size
    })
    // el número de la ecuación, que va al borde de la columna, queda en la imagen
    const isNumber = (p: Piece): boolean => EQUATION_NUMBER.test(p.text.replace(/\s/g, '')) && p.box.x0 > g.box.x0 + 0.5 * (g.box.x1 - g.box.x0)
    const numbers = [...beside, ...g.pieces].filter(isNumber)
    // si hay más texto a su altura es la fila de una tabla o la leyenda de una figura
    if (beside.some((p) => !isNumber(p))) continue
    // y si empieza donde empieza el párrafo es el final de un renglón de prosa
    const numbered = numbers.length > 0 || g.pieces.some((p) => NUMBERED_END.test(p.text.replace(/\s/g, '')) && p.box.x1 > g.box.x1 - size)
    if (!numbered && near.some((q) => g.box.x0 < q.box.x0 + INDENT_EMS * size)) continue
    const box = numbers.reduce((b, p) => rectUnion(b, p.box), g.box)
    const pad = { x0: box.x0 - PAD_PT, y0: box.y0 - PAD_PT, x1: box.x1 + PAD_PT, y1: box.y1 + PAD_PT }
    // si adentro queda prosa, no era una fórmula aparte
    const inside = (c: PdfChar): boolean => {
      const x = (c.box.x0 + c.box.x1) / 2
      return x > pad.x0 && x < pad.x1 && midY(c.box) > pad.y0 && midY(c.box) < pad.y1
    }
    if (prose.some((q) => q.chars.some(inside))) continue
    out.push(pad)
  }
  return out
}
