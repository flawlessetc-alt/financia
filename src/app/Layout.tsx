import { BookOpen, CalendarCheck, CalendarClock, MessageCircleQuestion, CircleDollarSign, FolderTree, HandCoins, Home, LayoutGrid, List, LogOut, PiggyBank, Plus, RefreshCw, ShoppingBasket, Target, Users, Wallet, Wifi, WifiOff } from 'lucide-react'
import { Suspense } from 'react'
import { NavLink, Outlet } from 'react-router'
import { Button } from '@/components/ui/button'
import { supabase } from '@/lib/supabase'
import { AgreementAlerts } from '@/features/finance/AgreementAlerts'
import { NotificationsBell } from '@/features/finance/NotificationWidgets'
import { cn } from '@/lib/utils'
import { type SyncStatus, useHousehold } from './household'

/** Barra lateral (escritorio). */
const NAV = [
  { to: '/', label: 'Inicio', Icon: Home },
  { to: '/movimientos', label: 'Movimientos', Icon: List },
  { to: '/registrar', label: 'Registrar', Icon: Plus },
  { to: '/planeacion', label: 'Planeación', Icon: CalendarClock },
  { to: '/cierre', label: 'Cierre semanal', Icon: CalendarCheck },
  { to: '/preguntar', label: 'Preguntar', Icon: MessageCircleQuestion },
  { to: '/deudas', label: 'Deudas', Icon: HandCoins },
  { to: '/metas', label: 'Metas', Icon: Target },
  { to: '/tandas', label: 'Tandas', Icon: CircleDollarSign },
  { to: '/despensa', label: 'Despensa', Icon: ShoppingBasket },
  { to: '/cuentas', label: 'Cuentas', Icon: Wallet },
  { to: '/ahorro-comun', label: 'Ahorro común', Icon: PiggyBank },
  { to: '/categorias', label: 'Categorías', Icon: FolderTree },
  { to: '/espacio', label: 'Espacio', Icon: Users },
  { to: '/manual', label: 'Manual de uso', Icon: BookOpen },
  { to: '/prueba-sincronizacion', label: 'Prueba', Icon: RefreshCw },
]

/** Barra inferior (celular): Inicio · Movimientos · (+) · Planeación · Deudas · Más (Deudas entra en la Fase 3). */
const MOBILE_NAV = [
  { to: '/', label: 'Inicio', Icon: Home },
  { to: '/movimientos', label: 'Movimientos', Icon: List },
  { to: '/registrar', label: 'Registrar', Icon: Plus, primary: true },
  { to: '/planeacion', label: 'Planeación', Icon: CalendarClock },
  { to: '/deudas', label: 'Deudas', Icon: HandCoins },
  { to: '/mas', label: 'Más', Icon: LayoutGrid },
]

const STATUS: Record<SyncStatus, { label: string; className: string; Icon: typeof Wifi }> = {
  synced: { label: 'Sincronizado', className: 'bg-emerald-50 text-emerald-800', Icon: Wifi },
  connecting: { label: 'Reconectando…', className: 'bg-amber-50 text-amber-800', Icon: RefreshCw },
  offline: { label: 'Sin conexión', className: 'bg-slate-200 text-slate-700', Icon: WifiOff },
}

export function SyncBadge() {
  const { syncStatus } = useHousehold()
  const { label, className, Icon } = STATUS[syncStatus]
  return (
    <span className={cn('inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-medium', className)} role="status">
      <Icon className={cn('h-3.5 w-3.5', syncStatus === 'connecting' && 'animate-spin')} aria-hidden />
      {label}
    </span>
  )
}

export function Layout() {
  const { membership } = useHousehold()

  return (
    <div className="min-h-dvh md:flex">
      {/* Escritorio: barra lateral */}
      <aside className="hidden w-60 shrink-0 border-r border-slate-200 bg-white p-4 md:flex md:flex-col">
        <p className="px-3 text-xl font-bold text-brand-700">FINANCIA</p>
        <p className="mb-6 px-3 text-sm text-slate-500">{membership?.householdName}</p>
        <nav className="space-y-1">
          {NAV.map(({ to, label, Icon }) => (
            <NavLink
              key={to}
              to={to}
              end={to === '/'}
              className={({ isActive }) =>
                cn(
                  'flex items-center gap-3 rounded-xl px-3 py-2.5 text-sm font-medium',
                  isActive ? 'bg-brand-50 text-brand-800' : 'text-slate-700 hover:bg-slate-100',
                )
              }
            >
              <Icon className="h-5 w-5" aria-hidden />
              {label}
            </NavLink>
          ))}
        </nav>
        <Button variant="ghost" size="sm" className="mt-auto justify-start" onClick={() => supabase.auth.signOut()}>
          <LogOut className="h-4 w-4" aria-hidden /> Cerrar sesión
        </Button>
      </aside>

      <div className="flex-1">
        <header className="sticky top-0 z-10 flex items-center justify-between border-b border-slate-200 bg-white/90 px-4 py-3 backdrop-blur">
          <span className="text-lg font-bold text-brand-700 md:hidden">FINANCIA</span>
          <span className="hidden md:block" />
          <div className="flex items-center gap-2">
            <SyncBadge />
            <NotificationsBell />
          </div>
        </header>
        <main className="pb-safe mx-auto max-w-3xl px-4 py-6 md:pb-10">
          <Suspense fallback={<p className="py-10 text-center text-slate-500" role="status">Cargando…</p>}>
            <Outlet />
          </Suspense>
          <AgreementAlerts />
        </main>
      </div>

      {/* Móvil: barra inferior */}
      <nav
        className="fixed inset-x-0 bottom-0 z-10 grid grid-cols-6 border-t border-slate-200 bg-white pb-[env(safe-area-inset-bottom)] md:hidden"
        aria-label="Navegación principal"
      >
        {MOBILE_NAV.map(({ to, label, Icon, primary }) => (
          <NavLink
            key={to}
            to={to}
            end={to === '/'}
            aria-label={label}
            className={({ isActive }) =>
              cn(
                'flex min-w-0 flex-col items-center gap-1 py-2.5 text-[11px] font-medium tracking-tight',
                isActive ? 'text-brand-700' : 'text-slate-500',
              )
            }
          >
            {primary ? (
              <span className="-mt-1 flex h-11 w-11 items-center justify-center rounded-full bg-brand-600 text-white shadow">
                <Icon className="h-6 w-6" aria-hidden />
              </span>
            ) : (
              <>
                <Icon className="h-6 w-6" aria-hidden />
                {label}
              </>
            )}
          </NavLink>
        ))}
      </nav>
    </div>
  )
}
