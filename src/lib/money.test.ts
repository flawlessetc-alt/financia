import { describe, expect, it } from 'vitest'
import { formatDay, todayMx } from './dates'
import { absText, formatMoney, isNegative, parseAmountInput } from './money'

describe('parseAmountInput', () => {
  it('normaliza importes con 2 decimales', () => {
    expect(parseAmountInput('1200')).toBe('1200.00')
    expect(parseAmountInput('1200.5')).toBe('1200.50')
    expect(parseAmountInput('$ 80')).toBe('80.00')
    expect(parseAmountInput('0.99')).toBe('0.99')
    expect(parseAmountInput('007')).toBe('7.00')
  })

  it('acepta coma decimal y separadores de miles', () => {
    expect(parseAmountInput('99,90')).toBe('99.90')
    expect(parseAmountInput('1,234')).toBe('1234.00')
    expect(parseAmountInput('1,234,567.8')).toBe('1234567.80')
  })

  it('rechaza lo que no es un importe válido', () => {
    expect(parseAmountInput('')).toBeNull()
    expect(parseAmountInput('abc')).toBeNull()
    expect(parseAmountInput('-5')).toBeNull()
    expect(parseAmountInput('1.005')).toBeNull()
    expect(parseAmountInput('0')).toBeNull()
    expect(parseAmountInput('1234567890123')).toBeNull()
  })

  it('permite cero cuando se pide (saldo inicial)', () => {
    expect(parseAmountInput('0', { allowZero: true })).toBe('0.00')
  })
})

describe('formato de dinero', () => {
  it('da formato en pesos mexicanos', () => {
    expect(formatMoney('1234.5')).toMatch(/1,234\.50/)
    expect(formatMoney(null)).toMatch(/0\.00/)
  })

  it('reconoce el signo sin hacer cuentas', () => {
    expect(isNegative('-5000.00')).toBe(true)
    expect(isNegative('5000.00')).toBe(false)
    expect(absText('-5000.00')).toBe('5000.00')
  })
})

describe('fechas en hora de México', () => {
  it('a las 23:30 del 15 de enero en México sigue siendo 15 (aunque en UTC ya sea 16)', () => {
    expect(todayMx(new Date('2027-01-16T05:30:00Z'))).toBe('2027-01-15')
  })

  it('muestra el día sin desfase de zona horaria', () => {
    expect(formatDay('2026-12-01')).toMatch(/1/)
    expect(formatDay('2026-12-01')).toMatch(/dic/)
  })
})
