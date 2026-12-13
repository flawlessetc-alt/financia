import { useRegisterSW } from 'virtual:pwa-register/react'
import { Button } from '@/components/ui/button'

/** Aviso de versión nueva. La app nunca se recarga sola. */
export function UpdatePrompt() {
  const {
    needRefresh: [needRefresh, setNeedRefresh],
    updateServiceWorker,
  } = useRegisterSW()

  if (!needRefresh) return null

  return (
    <div
      role="status"
      className="fixed inset-x-4 bottom-24 z-20 mx-auto flex max-w-md items-center gap-3 rounded-2xl bg-slate-900 p-4 text-sm text-white shadow-lg md:bottom-6"
    >
      <span className="flex-1">Hay una versión nueva de FINANCIA.</span>
      <Button size="sm" variant="ghost" className="text-slate-300 hover:bg-slate-800" onClick={() => setNeedRefresh(false)}>
        Después
      </Button>
      <Button size="sm" onClick={() => updateServiceWorker(true)}>
        Actualizar
      </Button>
    </div>
  )
}
