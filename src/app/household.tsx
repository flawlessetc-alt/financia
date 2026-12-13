import { useQuery, useQueryClient } from '@tanstack/react-query'
import type { RealtimeChannel } from '@supabase/supabase-js'
import { createContext, type ReactNode, useContext, useEffect, useRef, useState } from 'react'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'
import { useAuth } from './auth'

export interface Membership {
  memberId: string
  role: 'admin' | 'member'
  householdId: string
  householdName: string
}

export type SyncStatus = 'synced' | 'connecting' | 'offline'

export interface LiveEvent {
  table: string
  id: string
  op: string
  receivedAt: number
}

interface HouseholdState {
  membership: Membership | null
  loading: boolean
  syncStatus: SyncStatus
  lastEvent: LiveEvent | null
}

const HouseholdContext = createContext<HouseholdState>({
  membership: null,
  loading: true,
  syncStatus: 'connecting',
  lastEvent: null,
})

export const householdKeys = {
  membership: (userId: string) => ['membership', userId] as const,
  all: (householdId: string) => ['household', householdId] as const,
  members: (householdId: string) => ['household', householdId, 'members'] as const,
  invitations: (householdId: string) => ['household', householdId, 'invitations'] as const,
  probes: (householdId: string) => ['household', householdId, 'sync_probes'] as const,
}

async function fetchMembership(userId: string): Promise<Membership | null> {
  const { data, error } = await supabase
    .from('household_members')
    .select('id, role, household_id, households(id, name)')
    .eq('user_id', userId)
    .eq('status', 'active')
    .maybeSingle()
  if (error) throw toAppError(error)
  if (!data) return null
  const household = data.households as unknown as { id: string; name: string }
  return {
    memberId: data.id as string,
    role: data.role as Membership['role'],
    householdId: household.id,
    householdName: household.name,
  }
}

export function HouseholdProvider({ children }: { children: ReactNode }) {
  const { session } = useAuth()
  const userId = session?.user.id ?? null
  const queryClient = useQueryClient()
  const [syncStatus, setSyncStatus] = useState<SyncStatus>(navigator.onLine ? 'connecting' : 'offline')
  const [lastEvent, setLastEvent] = useState<LiveEvent | null>(null)
  const wasDisconnected = useRef(false)

  const membershipQuery = useQuery({
    queryKey: householdKeys.membership(userId ?? 'anon'),
    queryFn: () => fetchMembership(userId!),
    enabled: Boolean(userId),
  })
  const membership = membershipQuery.data ?? null
  const householdId = membership?.householdId ?? null

  // Canal privado del espacio: avisos pequeños → se vuelven a pedir los datos.
  useEffect(() => {
    if (!householdId || !userId) return
    let channel: RealtimeChannel | null = null
    let cancelled = false

    const refreshEverything = () => {
      queryClient.invalidateQueries({ queryKey: householdKeys.all(householdId) })
      queryClient.invalidateQueries({ queryKey: householdKeys.membership(userId) })
    }

    ;(async () => {
      await supabase.realtime.setAuth()
      if (cancelled) return
      channel = supabase
        .channel(`household:${householdId}`, { config: { private: true } })
        .on('broadcast', { event: 'db_change' }, ({ payload }) => {
          const event = payload as Omit<LiveEvent, 'receivedAt'>
          setLastEvent({ ...event, receivedAt: Date.now() })
          if (event.table === 'household_members' || event.table === 'households') {
            queryClient.invalidateQueries({ queryKey: householdKeys.membership(userId) })
          }
          queryClient.invalidateQueries({ queryKey: householdKeys.all(householdId) })
        })
        .subscribe((status) => {
          if (status === 'SUBSCRIBED') {
            setSyncStatus('synced')
            // Tras una desconexión pudieron perderse avisos: recargar todo.
            if (wasDisconnected.current) refreshEverything()
            wasDisconnected.current = false
          } else if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT' || status === 'CLOSED') {
            wasDisconnected.current = true
            setSyncStatus(navigator.onLine ? 'connecting' : 'offline')
          }
        })
    })()

    const onOnline = () => {
      setSyncStatus('connecting')
      refreshEverything()
    }
    const onOffline = () => {
      wasDisconnected.current = true
      setSyncStatus('offline')
    }
    const onVisible = () => {
      if (document.visibilityState === 'visible') refreshEverything()
    }
    window.addEventListener('online', onOnline)
    window.addEventListener('offline', onOffline)
    document.addEventListener('visibilitychange', onVisible)

    return () => {
      cancelled = true
      window.removeEventListener('online', onOnline)
      window.removeEventListener('offline', onOffline)
      document.removeEventListener('visibilitychange', onVisible)
      if (channel) supabase.removeChannel(channel)
    }
  }, [householdId, userId, queryClient])

  return (
    <HouseholdContext.Provider
      value={{ membership, loading: Boolean(userId) && membershipQuery.isPending, syncStatus, lastEvent }}
    >
      {children}
    </HouseholdContext.Provider>
  )
}

export function useHousehold() {
  return useContext(HouseholdContext)
}

/** Membresía activa garantizada (usar solo dentro de rutas protegidas). */
export function useMembership(): Membership {
  const { membership } = useHousehold()
  if (!membership) throw new Error('useMembership requiere un espacio activo')
  return membership
}
