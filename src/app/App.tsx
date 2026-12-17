import { Loader2 } from 'lucide-react'
import type { ReactNode } from 'react'
import { BrowserRouter, Navigate, Route, Routes, useLocation } from 'react-router'
import { Toaster } from 'sonner'
import { Notice } from '@/components/ui/notice'
import { LoginPage, SignUpPage } from '@/features/auth/AuthPages'
import { AccountDetailPage, AccountsPage, NewAccountPage } from '@/features/finance/AccountsPages'
import { CategoriesPage, MorePage, SharedSavingsPage } from '@/features/finance/OtherPages'
import { NewScheduledItemPage, PlanningPage, ScheduledItemPage } from '@/features/finance/PlanningPages'
import { CapturePage, TransactionDetailPage, TransactionsPage } from '@/features/finance/TransactionsPages'
import { HomePage } from '@/features/home/HomePage'
import { AcceptInvitationPage, CreateHouseholdPage, HouseholdPage } from '@/features/household/HouseholdPages'
import { SyncTestPage } from '@/features/sync/SyncTestPage'
import { supabaseConfigError } from '@/lib/supabase'
import { useAuth } from './auth'
import { useHousehold } from './household'
import { Layout } from './Layout'
import { UpdatePrompt } from './UpdatePrompt'

function FullScreenLoader() {
  return (
    <div className="flex min-h-dvh items-center justify-center" role="status" aria-label="Cargando">
      <Loader2 className="h-8 w-8 animate-spin text-brand-600" aria-hidden />
    </div>
  )
}

/** Requiere sesión. */
function RequireAuth({ children }: { children: ReactNode }) {
  const { session, loading } = useAuth()
  const location = useLocation()
  if (loading) return <FullScreenLoader />
  if (!session) return <Navigate to={`/entrar?next=${encodeURIComponent(location.pathname)}`} replace />
  return children
}

/** Requiere sesión y un espacio activo. */
function RequireHousehold({ children }: { children: ReactNode }) {
  const { membership, loading } = useHousehold()
  if (loading) return <FullScreenLoader />
  if (!membership) return <Navigate to="/crear-espacio" replace />
  return children
}

export function App() {
  if (supabaseConfigError) {
    return (
      <div className="mx-auto max-w-md p-6">
        <Notice tone="error">{supabaseConfigError}</Notice>
      </div>
    )
  }

  return (
    <BrowserRouter>
      <Routes>
        <Route path="/entrar" element={<LoginPage />} />
        <Route path="/registro" element={<SignUpPage />} />
        <Route path="/invitacion/:token" element={<AcceptInvitationPage />} />
        <Route
          path="/crear-espacio"
          element={
            <RequireAuth>
              <CreateHouseholdPage />
            </RequireAuth>
          }
        />
        <Route
          element={
            <RequireAuth>
              <RequireHousehold>
                <Layout />
              </RequireHousehold>
            </RequireAuth>
          }
        >
          <Route index element={<HomePage />} />
          <Route path="registrar" element={<CapturePage />} />
          <Route path="movimientos" element={<TransactionsPage />} />
          <Route path="movimientos/:id" element={<TransactionDetailPage />} />
          <Route path="planeacion" element={<PlanningPage />} />
          <Route path="planeacion/nuevo" element={<NewScheduledItemPage />} />
          <Route path="planeacion/:id" element={<ScheduledItemPage />} />
          <Route path="cuentas" element={<AccountsPage />} />
          <Route path="cuentas/nueva" element={<NewAccountPage />} />
          <Route path="cuentas/:id" element={<AccountDetailPage />} />
          <Route path="ahorro-comun" element={<SharedSavingsPage />} />
          <Route path="categorias" element={<CategoriesPage />} />
          <Route path="mas" element={<MorePage />} />
          <Route path="espacio" element={<HouseholdPage />} />
          <Route path="prueba-sincronizacion" element={<SyncTestPage />} />
        </Route>
        <Route path="*" element={<Navigate to="/" replace />} />
      </Routes>
      <UpdatePrompt />
      <Toaster position="top-center" richColors closeButton />
    </BrowserRouter>
  )
}
