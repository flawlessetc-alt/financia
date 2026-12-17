import { describe, expect, it } from 'vitest'
import { addDays, formatFortnight, fortnightStart, todayMx } from './dates'

describe('fechas', () => {
  it('hoy en México no cambia de día por la hora UTC (DSP-14)', () => {
    // 15 de enero 23:30 en México = 16 de enero 05:30 UTC
    expect(todayMx(new Date('2027-01-16T05:30:00Z'))).toBe('2027-01-15')
  })

  it('inicio de quincena', () => {
    expect(fortnightStart('2027-01-15')).toBe('2027-01-01')
    expect(fortnightStart('2027-01-16')).toBe('2027-01-16')
    expect(fortnightStart('2028-02-29')).toBe('2028-02-16')
  })

  it('suma días cruzando meses y años', () => {
    expect(addDays('2027-01-31', 1)).toBe('2027-02-01')
    expect(addDays('2026-12-16', 92)).toBe('2027-03-18')
    expect(addDays('2028-02-28', 1)).toBe('2028-02-29')
  })

  it('nombre de la quincena con el último día real del mes', () => {
    expect(formatFortnight('2027-01-01')).toBe('1 al 15 de enero')
    expect(formatFortnight('2027-02-16')).toBe('16 al 28 de febrero')
    expect(formatFortnight('2028-02-16')).toBe('16 al 29 de febrero')
    expect(formatFortnight('2026-12-16')).toBe('16 al 31 de diciembre')
  })
})
