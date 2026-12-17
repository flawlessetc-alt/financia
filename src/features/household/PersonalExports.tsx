import { useQuery } from '@tanstack/react-query'
import { Download, FileText } from 'lucide-react'
import { useAuth } from '@/app/auth'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { formatDay } from '@/lib/dates'
import { toAppError } from '@/lib/errors'
import { formatMoney } from '@/lib/money'
import { callRpc } from '@/lib/rpc'
import { supabase } from '@/lib/supabase'
import { formatDateTime } from '@/lib/utils'
import { formatBytes } from '@/features/finance/attachments'
import { openSigned } from '@/features/finance/AttachmentsSection'

// ---------------------------------------------------------------------
// Exportación personal de quien salió del espacio (sección L, D31, D32).
// Las cifras vienen calculadas por la base; aquí solo se da formato.
// ---------------------------------------------------------------------

type Row = Record<string, unknown>

interface ExportData {
  cutoff_at: string
  household: { name: string } | null
  person: { display_name: string; joined_at: string; left_at: string | null } | null
  totals: Row | null
  shared_totals: Row | null
  accounts: Row[]
  transactions: Row[]
  attachments: Row[]
}

export interface PersonalExport {
  id: string
  reason: 'voluntary' | 'removed'
  cutoff_at: string
  expires_at: string
  downloaded_at: string | null
  purged_at: string | null
  data: ExportData | null
}

export function usePersonalExports() {
  const { session } = useAuth()
  const userId = session?.user.id
  return useQuery({
    queryKey: ['personal_exports', userId],
    enabled: Boolean(userId),
    queryFn: async () => {
      const { data, error } = await supabase.from('personal_exports')
        .select('id, reason, cutoff_at, expires_at, downloaded_at, purged_at, data')
        .eq('user_id', userId!).order('cutoff_at', { ascending: false })
      if (error) throw toAppError(error)
      return data as PersonalExport[]
    },
  })
}

function csvCell(value: unknown): string {
  if (value === null || value === undefined) return ''
  const text = typeof value === 'object' ? JSON.stringify(value) : String(value)
  return /[",\n\r]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text
}

export function toCsv(rows: Row[], columns: [key: string, header: string][]): string {
  const lines = [columns.map(([, h]) => csvCell(h)).join(',')]
  for (const row of rows) lines.push(columns.map(([k]) => csvCell(row[k])).join(','))
  // BOM: Excel abre bien los acentos.
  return '﻿' + lines.join('\r\n')
}

const TX_COLUMNS: [string, string][] = [
  ['operation_date', 'Fecha'], ['type', 'Tipo'], ['status', 'Estado'], ['amount', 'Importe'], ['my_effect', 'Efecto en mis cuentas'],
  ['description', 'Descripción'], ['category', 'Categoría'], ['account', 'Cuenta'], ['to_account', 'Hacia'],
  ['recorded_by', 'Registró'], ['recorded_at', 'Registrado el'], ['void_reason', 'Motivo de anulación'], ['notes', 'Notas'], ['id', 'Id'],
]
const ACCOUNT_COLUMNS: [string, string][] = [
  ['name', 'Cuenta'], ['kind', 'Tipo'], ['natural_balance', 'Saldo al corte'], ['institution', 'Banco'], ['last4', 'Últimos 4'], ['archived_at', 'Archivada'],
]

function escapeHtml(value: unknown): string {
  return String(value ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!)
}

export function summaryHtml(data: ExportData): string {
  const t = data.totals ?? {}
  const s = data.shared_totals ?? {}
  const money = (v: unknown) => escapeHtml(formatMoney(v as number))
  const rows = data.accounts
    .map((a) => `<tr><td>${escapeHtml(a.name)}</td><td>${escapeHtml(a.kind)}</td><td style="text-align:right">${money(a.natural_balance)}</td></tr>`)
    .join('')
  return `<!doctype html><html lang="es"><head><meta charset="utf-8"><title>FINANCIA · Exportación personal</title>
<style>body{font-family:system-ui,sans-serif;max-width:720px;margin:2rem auto;padding:0 1rem;color:#0f172a}table{border-collapse:collapse;width:100%}td,th{border-bottom:1px solid #e2e8f0;padding:.4rem;text-align:left}</style></head><body>
<h1>Exportación personal</h1>
<p><strong>${escapeHtml(data.person?.display_name)}</strong> · espacio «${escapeHtml(data.household?.name)}»<br>
Corte: ${escapeHtml(formatDateTime(data.cutoff_at))}</p>
<h2>Resumen al corte</h2>
<ul>
<li>Dinero disponible: ${money(t.liquid)}</li>
<li>Ahorro: ${money(t.savings)}</li>
<li>Deudas de tarjetas y préstamos: ${money(t.debts)}</li>
<li>Te deben: ${money(t.receivable)}</li>
<li>Debes: ${money(t.payable)}</li>
<li>Ahorro común (de las dos personas): ${money(s.net_worth)}</li>
</ul>
<h2>Cuentas</h2><table><thead><tr><th>Cuenta</th><th>Tipo</th><th style="text-align:right">Saldo</th></tr></thead><tbody>${rows}</tbody></table>
<p>${data.transactions.length} movimientos y ${data.attachments.length} comprobantes incluidos. Nada se repartió automáticamente al salir.</p>
</body></html>`
}

function download(name: string, content: string, type: string) {
  const url = URL.createObjectURL(new Blob([content], { type }))
  const a = document.createElement('a')
  a.href = url
  a.download = name
  document.body.appendChild(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}

export function PersonalExportsSection() {
  const exports = usePersonalExports()
  if (!exports.data || exports.data.length === 0) return null

  return (
    <section className="space-y-3">
      <h2 className="text-lg font-semibold">Tus datos del espacio anterior</h2>
      {exports.data.map((x) => <ExportCard key={x.id} x={x} />)}
    </section>
  )
}

function ExportCard({ x }: { x: PersonalExport }) {
  const data = x.data
  const stamp = x.cutoff_at.slice(0, 10)
  const mark = () => {
    if (!x.downloaded_at) {
      callRpc('mark_export_downloaded', { p_request_id: crypto.randomUUID(), p_export_id: x.id }).catch(() => undefined)
    }
  }
  const save = (name: string, content: string, type: string) => {
    download(name, content, type)
    mark()
  }

  if (!data) {
    return (
      <Card className="space-y-1">
        <CardTitle>Exportación del {formatDay(stamp)}</CardTitle>
        <CardText>Venció el {formatDay(x.expires_at.slice(0, 10))} y se eliminó.</CardText>
      </Card>
    )
  }

  const contributions = data.transactions.filter((t) => t.type === 'owner_contribution' || t.type === 'owner_withdrawal')

  return (
    <Card className="space-y-3" data-testid="exportacion">
      <div>
        <CardTitle>{data.household?.name ?? 'Espacio'} · corte {formatDateTime(x.cutoff_at)}</CardTitle>
        <CardText>
          {x.reason === 'removed' ? 'Te quitaron del espacio.' : 'Saliste del espacio.'} Puedes descargar tus datos hasta el {formatDay(x.expires_at.slice(0, 10))}.
        </CardText>
      </div>
      <div className="flex flex-wrap gap-2">
        <Button size="sm" onClick={() => save(`financia-resumen-${stamp}.html`, summaryHtml(data), 'text/html;charset=utf-8')}>
          <FileText className="h-4 w-4" aria-hidden /> Resumen
        </Button>
        <Button size="sm" variant="outline" onClick={() => save(`financia-movimientos-${stamp}.csv`, toCsv(data.transactions, TX_COLUMNS), 'text/csv;charset=utf-8')}>
          <Download className="h-4 w-4" aria-hidden /> Movimientos (CSV)
        </Button>
        <Button size="sm" variant="outline" onClick={() => save(`financia-cuentas-${stamp}.csv`, toCsv(data.accounts, ACCOUNT_COLUMNS), 'text/csv;charset=utf-8')}>
          <Download className="h-4 w-4" aria-hidden /> Cuentas (CSV)
        </Button>
        <Button size="sm" variant="outline" onClick={() => save(`financia-aportaciones-${stamp}.csv`, toCsv(contributions, TX_COLUMNS), 'text/csv;charset=utf-8')}>
          <Download className="h-4 w-4" aria-hidden /> Aportaciones (CSV)
        </Button>
        <Button size="sm" variant="ghost" onClick={() => save(`financia-completo-${stamp}.json`, JSON.stringify(data, null, 2), 'application/json')}>
          <Download className="h-4 w-4" aria-hidden /> Todo (JSON)
        </Button>
      </div>
      {data.attachments.length > 0 && (
        <div className="space-y-1">
          <p className="text-sm font-medium text-slate-700">Comprobantes ({data.attachments.length})</p>
          <ul className="divide-y divide-slate-100 rounded-xl border border-slate-200">
            {data.attachments.map((a) => (
              <li key={String(a.id)} className="flex items-center justify-between gap-2 px-3 py-2 text-sm">
                <span className="truncate">{String(a.file_name)} · {formatBytes(Number(a.size_bytes))}</span>
                <Button size="sm" variant="ghost" onClick={() => { openSigned(String(a.storage_path)); mark() }}>Abrir</Button>
              </li>
            ))}
          </ul>
        </div>
      )}
    </Card>
  )
}
