// Prueba la lectura de cifras sin instalar nada: node --test motor/pruebas/cifras.test.ts
import assert from 'node:assert/strict'
import test from 'node:test'
import { detectDecimalMark, parseCellValue } from '../genoffice/packages/pdf2docx/src/rebuild-xlsx/numbers.ts'

/** Lee una tabla como lo hace el conversor: primero decide el formato y después cada celda. */
function leer(celdas: string[], texto: string[] = [], idioma: 'dot' | 'comma' | 'unknown' = 'unknown') {
  const signo = detectDecimalMark(celdas, texto, idioma)
  return celdas.map((c) => {
    const v = parseCellValue(c, signo)
    return v.kind === 'number' ? v.value : v.text
  })
}

test('la factura con punto de miles da los valores correctos', () => {
  const celdas = ['A-01', '1', '$450.000', '$450.000', 'A-02', '12', '$38.000', '$456.000', 'B-07', '250', '$900',
    '$225.000', 'C-11', '50', '$7.200', '$360.000', 'Total a pagar', '$1.491.000']
  assert.deepEqual(leer(celdas), ['A-01', 1, 450000, 450000, 'A-02', 12, 38000, 456000, 'B-07', 250, 900,
    225000, 'C-11', 50, 7200, 360000, 'Total a pagar', 1491000])
})

test('el formato inglés sigue funcionando', () => {
  assert.deepEqual(leer(['1,491,000.50', '$7,200', '1.322', '45.3%', '€99.99']), [1491000.5, 7200, 1.322, 0.453, 99.99])
})

test('decimales con coma', () => {
  assert.deepEqual(leer(['1.234,56', '12,5', '-3,75%', '$ 1.322', '1,322', '0,125']), [1234.56, 12.5, -0.0375, 1322, 1.322, 0.125])
})

test('una cifra ambigua sin otras que la aclaren queda como texto', () => {
  assert.deepEqual(leer(['1.322', '$7.200', '250']), ['1.322', '$7.200', 250])
  assert.deepEqual(leer(['1.322'], ['La cláusula 1.2 remite al numeral 4.5.']), ['1.322'])
})

test('el texto del documento ayuda a decidir', () => {
  assert.deepEqual(leer(['1.322'], ['El contrato vale $12.500.000 en total.']), [1322])
  assert.deepEqual(leer(['1.322'], ['NIT 900.123.456-7']), [1322])
})

test('si el documento no alcanza, decide el idioma escogido', () => {
  assert.deepEqual(leer(['1.322', '$7.200', '1,322'], [], 'comma'), [1322, 7200, 1.322])
  assert.deepEqual(leer(['1.322', '$7.200', '1,322'], [], 'dot'), [1.322, 7.2, 1322])
  // El documento manda sobre el idioma.
  assert.deepEqual(leer(['1.491.000', '1.322'], [], 'dot'), [1491000, 1322])
  assert.deepEqual(leer(['1,491,000.50', '1.322'], [], 'comma'), [1491000.5, 1.322])
})

test('si las señales se contradicen, solo se leen las cifras seguras', () => {
  assert.deepEqual(leer(['1.491.000', '1,491,000', '1.322']), [1491000, 1491000, '1.322'])
})

test('fechas, códigos y ceros a la izquierda siguen como texto', () => {
  const celdas = ['01.02.2026', '29.12.2026', '1.2.3', '007', '00.5', '1/2/2026', '12:30', ',123', '$', '']
  assert.deepEqual(leer([...celdas, '1.491.000']).slice(0, -1), celdas)
  for (const c of [...celdas, '1,23', '1,2345']) assert.equal(parseCellValue(c).kind, 'text', c)
})

test('una dirección de red no es una cifra ni decide el formato', () => {
  assert.deepEqual(leer(['192.168.100.200', '1.322'], [], 'dot'), ['192.168.100.200', 1.322])
  // Donde el punto separa miles sí puede ser un valor.
  assert.deepEqual(leer(['1.200.150.100', '$450.000', '1.491.000']), [1200150100, 450000, 1491000])
})

test('el formato de la celda conserva los decimales y la moneda del original', () => {
  const formato = (c: string) => {
    const v = parseCellValue(c, 'comma')
    return v.kind === 'number' ? v.numFmt : v.kind
  }
  assert.deepEqual(['$1.491.000', '$7.200,50', '31,10', '1.322', '45,3%'].map(formato),
    ['"$"#,##0', '"$"#,##0.00', '0.00', '#,##0', '0.0%'])
})
