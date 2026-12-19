import { ChevronRight, MessageCircleQuestion } from 'lucide-react'
import { type FormEvent, useState } from 'react'
import { Link, useSearchParams } from 'react-router'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { Segmented } from '@/components/ui/select'
import { cn } from '@/lib/utils'
import {
  type AssistantAnswer,
  type AssistantView,
  parseAmountText,
  type Question,
  QUESTIONS,
  type QuestionKey,
  searchQuestions,
  useAssistantAnswer,
} from './assistant'
import { Loading, PageHeader, useLookups } from './ui'

// Pregúntale a FINANCIA (7C, parte 1, D18): preguntas guiadas. Las
// respuestas las calcula y redacta la base; no hay IA ni datos fuera.

export function AssistantPage() {
  const lookups = useLookups()
  const [params, setParams] = useSearchParams()
  const [query, setQuery] = useState('')
  const other = lookups.owners.find((o) => o.kind === 'member' && o.id !== lookups.myOwner?.id)

  const rawQ = params.get('p')
  const selected = QUESTIONS.find((q) => q.key === rawQ) ?? null
  const view: AssistantView = params.get('vista') === 'joint' && other ? 'joint' : 'member'
  const amount = parseAmountText(params.get('monto') ?? '')

  const setParam = (changes: Record<string, string | null>) => {
    const next = new URLSearchParams(params)
    for (const [k, v] of Object.entries(changes)) {
      if (v) next.set(k, v)
      else next.delete(k)
    }
    setParams(next, { replace: true })
  }

  if (lookups.loading) return <Loading />
  const found = searchQuestions(query)

  return (
    <div className="space-y-6">
      <PageHeader title="Pregúntale a FINANCIA"
        description="Respuestas con las cifras de la app. No usa inteligencia artificial y tus datos no salen de FINANCIA." />

      {other && (
        <Segmented label="Sobre el dinero de" value={view}
          options={[{ value: 'member', label: 'Yo' }, { value: 'joint', label: 'Juntos' }]}
          onChange={(v) => setParam({ vista: v === 'joint' ? 'joint' : null })} />
      )}

      <section aria-label="Preguntas" className="space-y-3">
        <Field label="Buscar una pregunta" value={query} onChange={(e) => setQuery(e.target.value)}
          placeholder="Por ejemplo: deudas, quincena, ahorro" autoComplete="off" />
        {found.length === 0 ? (
          <CardText>No encontré esa pregunta. Prueba con otras palabras o elige una de la lista.</CardText>
        ) : (
          <ul className="grid gap-2 sm:grid-cols-2">
            {found.map((q) => (
              <li key={q.key}>
                <button type="button" onClick={() => setParam({ p: q.key, monto: q.key === 'comprar' ? params.get('monto') : null })}
                  aria-pressed={selected?.key === q.key}
                  className={cn('flex w-full items-center gap-2 rounded-lg border px-3 py-2.5 text-left text-sm transition-colors',
                    selected?.key === q.key ? 'border-brand-600 bg-brand-50 text-brand-800' : 'border-slate-200 bg-white hover:bg-slate-50')}>
                  <MessageCircleQuestion className="h-4 w-4 shrink-0 text-slate-500" aria-hidden />
                  {q.text}
                </button>
              </li>
            ))}
          </ul>
        )}
      </section>

      {selected && (
        <AnswerSection key={`${selected.key}-${view}`} question={selected} view={view} amount={amount}
          amountText={params.get('monto') ?? ''} onAmount={(m) => setParam({ monto: m })} />
      )}
    </div>
  )
}

function AnswerSection({ question, view, amount, amountText, onAmount }: {
  question: Question
  view: AssistantView
  amount: string | null
  amountText: string
  onAmount: (m: string) => void
}) {
  const answer = useAssistantAnswer(question.key, question.byView ? view : 'member', amount)
  return (
    <section aria-label="Respuesta" className="space-y-3">
      <h2 className="text-base font-semibold text-slate-900">{question.text}</h2>
      {question.key === 'comprar' && <AmountForm initial={amountText} onSubmit={onAmount} />}
      {question.key === 'comprar' && amount === null ? null : answer.isPending ? (
        <Loading />
      ) : answer.error ? (
        <Notice tone="error">{answer.error.message}</Notice>
      ) : (
        <AnswerCard answer={answer.data} questionKey={question.key} />
      )}
    </section>
  )
}

function AmountForm({ initial, onSubmit }: { initial: string; onSubmit: (m: string) => void }) {
  const [text, setText] = useState(initial)
  const [error, setError] = useState<string | undefined>()
  const submit = (e: FormEvent) => {
    e.preventDefault()
    const parsed = parseAmountText(text)
    if (!parsed) {
      setError('Escribe un importe mayor a cero, con hasta dos decimales.')
      return
    }
    setError(undefined)
    onSubmit(parsed)
  }
  return (
    <form onSubmit={submit} aria-label="Importe de la compra" className="flex items-end gap-2">
      <div className="flex-1">
        <Field label="¿De cuánto es la compra?" inputMode="decimal" value={text} error={error}
          onChange={(e) => setText(e.target.value)} placeholder="Por ejemplo: 1500" />
      </div>
      <Button type="submit">Preguntar</Button>
    </form>
  )
}

function AnswerCard({ answer, questionKey }: { answer: AssistantAnswer; questionKey: QuestionKey }) {
  return (
    <Card>
      <div data-testid="respuesta" className="space-y-1.5 text-sm text-slate-800">
        {answer.lines.map((line, i) => (
          <p key={i} className={cn(line.startsWith('• ') && 'pl-3', i === 0 && 'font-medium text-slate-900')}>{line}</p>
        ))}
      </div>
      {answer.insufficient && (
        <CardTitle className="mt-3 text-sm text-amber-800">No hay información suficiente</CardTitle>
      )}
      <div className="mt-4">
        <Link to={answer.link} className="inline-flex items-center gap-1 text-sm font-medium text-brand-700 hover:underline">
          {answer.link_label} <ChevronRight className="h-4 w-4" aria-hidden />
        </Link>
      </div>
      {questionKey === 'comprar' && !answer.insufficient && (
        <CardText className="mt-3 text-xs text-slate-500">Solo es una estimación: nada se registra.</CardText>
      )}
    </Card>
  )
}
