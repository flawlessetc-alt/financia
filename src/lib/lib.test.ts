import { describe, expect, it } from 'vitest'
import { AppError, toAppError } from './errors'
import { randomToken } from './utils'

describe('toAppError', () => {
  it('traduce códigos de la base a mensajes claros', () => {
    const error = toAppError({ code: 'P0001', message: 'household_full', details: '' })
    expect(error).toBeInstanceOf(AppError)
    expect(error.code).toBe('household_full')
    expect(error.message).toMatch(/máximo de integrantes/)
  })

  it('reconoce fallas de red para reintentar de forma segura', () => {
    expect(toAppError(new TypeError('Failed to fetch')).code).toBe('network')
    expect(toAppError({ message: 'TypeError: NetworkError when attempting to fetch resource.' }).code).toBe('network')
  })

  it('reconoce permisos denegados', () => {
    expect(toAppError({ code: '42501', message: 'permission denied for table x' }).code).toBe('permission')
  })

  it('no expone mensajes técnicos desconocidos al usuario', () => {
    const error = toAppError({ code: 'XX000', message: 'internal detail' })
    expect(error.code).toBe('unknown')
    expect(error.message).not.toContain('internal')
  })

  it('conserva el detalle de un conflicto', () => {
    const error = toAppError({ code: 'P0001', message: 'conflict', details: '{"current_version":2}' })
    expect(error.code).toBe('conflict')
    expect(JSON.parse(error.detail!)).toEqual({ current_version: 2 })
  })
})

describe('randomToken', () => {
  it('genera tokens url-safe de 43 caracteres y distintos', () => {
    const a = randomToken()
    const b = randomToken()
    expect(a).toMatch(/^[A-Za-z0-9_-]{43}$/)
    expect(a).not.toBe(b)
  })
})
