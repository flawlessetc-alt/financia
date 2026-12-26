import { Loader2 } from 'lucide-react'
import { type ComponentType, lazy, type ReactNode, Suspense } from 'react'
import { BrowserRouter, Navigate, Route, Routes, useLocation } from 'react-router'
import { Toaster } from 'sonner'
import { Notice } from '@/components/ui/notice'
import { supabaseConfigError } from '@/lib/supabase'
import { useAuth } from './auth'
import { useHousehold } from './household'
import { Layout } from './Layout'
import { UpdatePrompt } from './UpdatePrompt'

// P6: cada grupo de pantallas se descarga cuando se abre por primera vez.
const page = <K extends string>(load: () => Promise<Record<K, ComponentType>>, name: K) =>
  lazy(() => load().then((m) => ({ default: m[name] })))

const accounts = () => import('@/features/finance/AccountsPages')
const other = () => import('@/features/finance/OtherPages')
const planning = () => import('@/features/finance/PlanningPages')
const transactions = () => import('@/features/finance/TransactionsPages')
const debts = () => import('@/features/finance/DebtPages')
const agreements = () => import('@/features/finance/AgreementPages')
const tandas = () => import('@/features/finance/TandaPages')
const tandaShares = () => import('@/features/finance/TandaSharePages')
const goals = () => import('@/features/finance/GoalPages')
const simulator = () => import('@/features/finance/SimulatorPages')
const scenarios = () => import('@/features/finance/ScenarioPages')
const pantry = () => import('@/features/finance/PantryPages')
const trips = () => import('@/features/finance/TripPages')
const AccountsPage = page(accounts, 'AccountsPage')
const NewAccountPage = page(accounts, 'NewAccountPage')
const AccountDetailPage = page(accounts, 'AccountDetailPage')
const CategoriesPage = page(other, 'CategoriesPage')
const MorePage = page(other, 'MorePage')
const SharedSavingsPage = page(other, 'SharedSavingsPage')
const PlanningPage = page(planning, 'PlanningPage')
const NewScheduledItemPage = page(planning, 'NewScheduledItemPage')
const ScheduledItemPage = page(planning, 'ScheduledItemPage')
const CapturePage = page(transactions, 'CapturePage')
const TransactionsPage = page(transactions, 'TransactionsPage')
const TransactionDetailPage = page(transactions, 'TransactionDetailPage')
const DebtsPage = page(debts, 'DebtsPage')
const NewDebtPage = page(debts, 'NewDebtPage')
const DebtDetailPage = page(debts, 'DebtDetailPage')
const AgreementsPage = page(agreements, 'AgreementsPage')
const NewAgreementPage = page(agreements, 'NewAgreementPage')
const AgreementDetailPage = page(agreements, 'AgreementDetailPage')
const TandasPage = page(tandas, 'TandasPage')
const NewTandaPage = page(tandas, 'NewTandaPage')
const TandaDetailPage = page(tandas, 'TandaDetailPage')
const NewTandaSharePage = page(tandaShares, 'NewTandaSharePage')
const TandaShareDetailPage = page(tandaShares, 'TandaShareDetailPage')
const GoalsPage = page(goals, 'GoalsPage')
const NewGoalPage = page(goals, 'NewGoalPage')
const GoalDetailPage = page(goals, 'GoalDetailPage')
const ProjectionPage = page(simulator, 'ProjectionPage')
const SimulatorPage = page(simulator, 'SimulatorPage')
const ScenariosPage = page(scenarios, 'ScenariosPage')
const ScenarioDetailPage = page(scenarios, 'ScenarioDetailPage')
const CompareScenariosPage = page(scenarios, 'CompareScenariosPage')
const PantryPage = page(pantry, 'PantryPage')
const NewPantryItemPage = page(pantry, 'NewPantryItemPage')
const PantryItemPage = page(pantry, 'PantryItemPage')
const ShoppingListPage = page(pantry, 'ShoppingListPage')
const PantryCategoriesPage = page(pantry, 'PantryCategoriesPage')
const PantryHistoryPage = page(pantry, 'PantryHistoryPage')
const TripsPage = page(trips, 'TripsPage')
const NewTripPage = page(trips, 'NewTripPage')
const TripDetailPage = page(trips, 'TripDetailPage')
const notices = () => import('@/features/finance/NotificationPages')
const NotificationsPage = page(notices, 'NotificationsPage')
const NotificationSettingsPage = page(notices, 'NotificationSettingsPage')
const RemindersPage = page(notices, 'RemindersPage')
const WeeklyReviewPage = page(() => import('@/features/finance/WeeklyPages'), 'WeeklyReviewPage')
const AssistantPage = page(() => import('@/features/finance/AssistantPages'), 'AssistantPage')
const ManualPage = page(() => import('@/features/finance/HelpPages'), 'ManualPage')
const SyncTestPage = page(() => import('@/features/sync/SyncTestPage'), 'SyncTestPage')
const auth = () => import('@/features/auth/AuthPages')
const household = () => import('@/features/household/HouseholdPages')
const LoginPage = page(auth, 'LoginPage')
const SignUpPage = page(auth, 'SignUpPage')
const HomePage = page(() => import('@/features/home/HomePage'), 'HomePage')
const AcceptInvitationPage = page(household, 'AcceptInvitationPage')
const CreateHouseholdPage = page(household, 'CreateHouseholdPage')
const HouseholdPage = page(household, 'HouseholdPage')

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
      <Suspense fallback={<FullScreenLoader />}>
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
          <Route path="avisos" element={<NotificationsPage />} />
          <Route path="avisos/ajustes" element={<NotificationSettingsPage />} />
          <Route path="avisos/recordatorios" element={<RemindersPage />} />
          <Route path="cierre" element={<WeeklyReviewPage />} />
          <Route path="preguntar" element={<AssistantPage />} />
          <Route path="manual" element={<ManualPage />} />
          <Route path="movimientos" element={<TransactionsPage />} />
          <Route path="movimientos/:id" element={<TransactionDetailPage />} />
          <Route path="planeacion" element={<PlanningPage />} />
          <Route path="planeacion/nuevo" element={<NewScheduledItemPage />} />
          <Route path="planeacion/proyeccion" element={<ProjectionPage />} />
          <Route path="simulador" element={<SimulatorPage />} />
          <Route path="simulador/escenarios" element={<ScenariosPage />} />
          <Route path="simulador/escenarios/:scenarioId" element={<ScenarioDetailPage />} />
          <Route path="simulador/comparar" element={<CompareScenariosPage />} />
          <Route path="despensa" element={<PantryPage />} />
          <Route path="despensa/nuevo" element={<NewPantryItemPage />} />
          <Route path="despensa/lista" element={<ShoppingListPage />} />
          <Route path="despensa/categorias" element={<PantryCategoriesPage />} />
          <Route path="despensa/historial" element={<PantryHistoryPage />} />
          <Route path="despensa/visitas" element={<TripsPage />} />
          <Route path="despensa/visitas/nueva" element={<NewTripPage />} />
          <Route path="despensa/visitas/:tripId" element={<TripDetailPage />} />
          <Route path="despensa/:itemId" element={<PantryItemPage />} />
          <Route path="planeacion/:id" element={<ScheduledItemPage />} />
          <Route path="deudas" element={<DebtsPage />} />
          <Route path="deudas/nueva" element={<NewDebtPage />} />
          <Route path="deudas/:accountId" element={<DebtDetailPage />} />
          <Route path="acuerdos" element={<AgreementsPage />} />
          <Route path="acuerdos/nuevo" element={<NewAgreementPage />} />
          <Route path="acuerdos/:agreementId" element={<AgreementDetailPage />} />
          <Route path="metas" element={<GoalsPage />} />
          <Route path="metas/nueva" element={<NewGoalPage />} />
          <Route path="metas/:goalId" element={<GoalDetailPage />} />
          <Route path="tandas" element={<TandasPage />} />
          <Route path="tandas/nueva" element={<NewTandaPage />} />
          <Route path="tandas/ajena/nueva" element={<NewTandaSharePage />} />
          <Route path="tandas/ajenas/:shareId" element={<TandaShareDetailPage />} />
          <Route path="tandas/:tandaId" element={<TandaDetailPage />} />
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
      </Suspense>
      <UpdatePrompt />
      <Toaster position="top-center" richColors closeButton />
    </BrowserRouter>
  )
}
