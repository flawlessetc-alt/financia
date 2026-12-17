import { FileText, ImageIcon, Paperclip } from 'lucide-react'
import { useRef, useState } from 'react'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText } from '@/components/ui/card'
import { Notice } from '@/components/ui/notice'
import { toAppError } from '@/lib/errors'
import { useOperation } from '@/lib/rpc'
import { formatDateTime } from '@/lib/utils'
import { type Attachment, formatBytes, prepareFile, signedUrl, uploadFile, useAttachments } from './attachments'
import type { Transaction } from './data'

/** Comprobantes de un movimiento: foto o PDF en Storage privado (D.6). */
export function AttachmentsSection({ tx, canEdit }: { tx: Transaction; canEdit: boolean }) {
  const { householdId } = useMembership()
  const list = useAttachments(tx.id)
  const add = useOperation<Record<string, unknown>, { id: string; duplicate: boolean }>('add_attachment')
  const input = useRef<HTMLInputElement>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const canAdd = canEdit && tx.status === 'posted'
  const items = list.data ?? []
  if (!canAdd && items.length === 0) return null

  const onFile = async (file: File | undefined) => {
    if (!file) return
    setError(null)
    setBusy(true)
    try {
      const prepared = await prepareFile(file)
      const path = await uploadFile(householdId, prepared)
      const response = await add.mutateAsync({
        p_transaction_id: tx.id, p_storage_path: path, p_file_name: prepared.name, p_sha256: prepared.sha256,
      })
      toast.success(response.result.duplicate ? 'Ese comprobante ya estaba agregado' : 'Comprobante agregado')
    } catch (e) {
      setError(toAppError(e).message)
    } finally {
      setBusy(false)
      if (input.current) input.current.value = ''
    }
  }

  return (
    <section className="space-y-2">
      <div className="flex items-baseline justify-between">
        <h2 className="flex items-center gap-2 text-lg font-semibold"><Paperclip className="h-5 w-5" aria-hidden /> Comprobantes</h2>
        {canAdd && (
          <>
            <input ref={input} type="file" className="hidden" accept="image/jpeg,image/png,image/webp,image/heic,image/heif,.heic,.heif,application/pdf"
              aria-label="Archivo del comprobante" onChange={(e) => onFile(e.target.files?.[0])} />
            <Button size="sm" variant="outline" loading={busy} onClick={() => input.current?.click()}>Agregar comprobante</Button>
          </>
        )}
      </div>
      {error && <Notice tone="error">{error}</Notice>}
      {items.length === 0 ? (
        <Card><CardText>Foto del ticket o PDF de la factura (hasta 5 MB). Solo lo ven ustedes dos.</CardText></Card>
      ) : (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {items.map((a) => <AttachmentRow key={a.id} attachment={a} canRemove={canEdit} />)}
        </div>
      )}
    </section>
  )
}

/** Abre una pestaña antes de esperar el enlace: así el navegador no la bloquea. */
export async function openSigned(path: string) {
  const win = window.open('', '_blank')
  try {
    const url = await signedUrl(path)
    if (win) win.location.href = url
    else window.location.href = url
  } catch (e) {
    win?.close()
    toast.error(toAppError(e).message)
  }
}

function AttachmentRow({ attachment: a, canRemove }: { attachment: Attachment; canRemove: boolean }) {
  const remove = useOperation<Record<string, unknown>, unknown>('remove_attachment')
  const [confirming, setConfirming] = useState(false)
  const Icon = a.mime_type === 'application/pdf' ? FileText : ImageIcon

  const onRemove = async () => {
    try {
      await remove.mutateAsync({ p_attachment_id: a.id, p_expected_version: a.version })
      toast.success('Comprobante retirado')
    } catch (e) {
      toast.error(toAppError(e).message)
    }
  }

  return (
    <div className="space-y-2 px-4 py-3">
      <div className="flex items-center gap-3">
        <Icon className="h-5 w-5 shrink-0 text-slate-400" aria-hidden />
        <div className="min-w-0 flex-1">
          <p className="truncate font-medium">{a.file_name}</p>
          <p className="text-sm text-slate-500">{formatBytes(a.size_bytes)} · {formatDateTime(a.created_at)}</p>
        </div>
        <Button size="sm" variant="ghost" onClick={() => openSigned(a.storage_path)}>Ver</Button>
        {canRemove && !confirming && <Button size="sm" variant="ghost" onClick={() => setConfirming(true)}>Retirar</Button>}
      </div>
      {confirming && (
        <div className="flex flex-wrap items-center gap-2 text-sm">
          <span>¿Retirar este comprobante? Queda en el historial.</span>
          <Button size="sm" variant="destructive" loading={remove.isPending} onClick={onRemove}>Retirar</Button>
          <Button size="sm" variant="ghost" onClick={() => setConfirming(false)}>No</Button>
        </div>
      )}
    </div>
  )
}
