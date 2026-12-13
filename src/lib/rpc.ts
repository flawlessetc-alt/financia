import { useMutation } from '@tanstack/react-query'
import { useRef } from 'react'
import { AppError, toAppError } from './errors'
import { supabase } from './supabase'

/** Respuesta de toda RPC de escritura: nueva o repetición de una anterior. */
export interface RpcResponse<T> {
  status: 'created' | 'replayed'
  result: T
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

/**
 * Llama una RPC. Ante fallas de red reintenta con LOS MISMOS argumentos
 * (incluido p_request_id): la base devuelve el resultado original en vez de
 * repetir la operación.
 */
export async function callRpc<T>(fn: string, args: Record<string, unknown>, retries = 2): Promise<RpcResponse<T>> {
  for (let attempt = 0; ; attempt++) {
    let error: unknown
    let data: unknown
    try {
      const response = await supabase.rpc(fn, args)
      data = response.data
      error = response.error
    } catch (thrown) {
      error = thrown
    }
    if (!error) return data as RpcResponse<T>

    const appError = toAppError(error)
    if (appError.code === 'network' && attempt < retries) {
      await sleep(600 * 2 ** attempt)
      continue
    }
    throw appError
  }
}

/**
 * Operación idempotente para formularios.
 * - Cada envío lleva un p_request_id nuevo.
 * - Si el envío anterior se quedó sin respuesta por la red, antes de enviar
 *   de nuevo se consulta si sí se aplicó; si se aplicó, se devuelve ese
 *   resultado y no se crea un duplicado.
 */
export function useOperation<TArgs extends Record<string, unknown>, TResult>(fn: string) {
  const unanswered = useRef<string | null>(null)

  return useMutation<RpcResponse<TResult>, AppError, TArgs>({
    mutationFn: async (args) => {
      if (unanswered.current) {
        const previous = await callRpc<TResult | null>('get_operation_result', { p_request_id: unanswered.current }, 1)
          .catch(() => null)
        if (previous && (previous as unknown) !== null) {
          unanswered.current = null
          return previous as RpcResponse<TResult>
        }
      }

      const requestId = crypto.randomUUID()
      unanswered.current = requestId
      try {
        const response = await callRpc<TResult>(fn, { p_request_id: requestId, ...args })
        unanswered.current = null
        return response
      } catch (error) {
        const appError = toAppError(error)
        if (appError.code !== 'network') unanswered.current = null
        throw appError
      }
    },
  })
}
