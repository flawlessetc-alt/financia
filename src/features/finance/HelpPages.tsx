import { Download } from 'lucide-react'
import { Link } from 'react-router'
import { PageHeader } from './ui'

// Manual de uso (D58: base de conocimientos, sin IA). Mismo contenido que
// docs/manual/index.html y su PDF (public/manual/Manual_FINANCIA.pdf).
// Texto fijo: no muestra datos ni cifras de nadie.

const PDF_URL = '/manual/Manual_FINANCIA.pdf'

interface Step { title: string; text: string; taps?: string[] }

const START: Step[] = [
  { title: 'Instálala en el celular', text: 'Abre la app en el navegador. En Android: menú ⋮ → Instalar app. En iPhone, desde Safari: Compartir → Agregar a inicio.' },
  { title: 'Crea tu cuenta', text: 'Toca "Crear mi cuenta" y escribe tu nombre, correo y una contraseña. Confirma el correo que te llega.' },
  { title: 'Crea el espacio', text: 'Ponle nombre al espacio que van a compartir (por ejemplo, "Nuestras finanzas").' },
  { title: 'Invita a la otra persona', text: 'En Espacio → "Invitar a la otra persona", escribe su correo. Ella entra con su propia cuenta.' },
  { title: 'Da de alta tus cuentas', text: 'En Cuentas → "Crear cuenta": efectivo, débito, ahorro, tarjeta o préstamo. Elige de quién es, el saldo de hoy y la fecha.' },
  { title: 'Programa lo fijo', text: 'En Planeación: "Mi ingreso" para el sueldo y "Un pago fijo" para renta, internet, luz. Con eso la app calcula tu disponible.' },
]

const DAILY: Step[] = [
  { title: 'Toca Registrar', text: 'El botón + Registrar está siempre a la mano, abajo en el celular.' },
  { title: 'Elige qué fue', text: 'Gasto, Ingreso, Entre mis cuentas, Aportación al ahorro común, Le presté, Apoyo…' },
  { title: 'Importe, cuenta y categoría', text: 'Escribe cuánto, de qué cuenta salió o a cuál entró y la categoría. La descripción es opcional. Puedes adjuntar el ticket.' },
  { title: 'Confirma lo que "Hoy toca"', text: 'Cuando vence un pago o llega un ingreso programado, aparece en Inicio y en la campana. Ábrelo: ya viene prellenado; revisa y toca Registrar.' },
  { title: '¿Te equivocaste?', text: 'Abre el movimiento y corrígelo o anúlalo. Nada se borra a escondidas: queda el historial.' },
]

const WEEKLY: Step[] = [
  { title: 'Abre el cierre', text: 'Desde el aviso del domingo a las 6 de la tarde, o en Cierre semanal. Elige Yo, la otra persona, Juntos o Ahorro común.' },
  { title: 'Léelo', text: 'Lo que entró y salió, lo programado que quedó pendiente, lo que no estaba planeado, lo que vence en 14 días, metas y súper.' },
  { title: 'Márcalo como revisado', text: 'Deja una nota si quieres y toca "Marcar como revisada". Se guardan las cifras de ese momento.' },
]

const SECTIONS: { to: string; title: string; text: string; where: string }[] = [
  { to: '/planeacion', title: 'Planeación', text: 'Ingresos y pagos fijos por quincena: sueldo, renta, servicios. De aquí sale lo comprometido.', where: 'Planeación' },
  { to: '/cuentas', title: 'Cuentas', text: 'Saldos de efectivo, débito, ahorro, tarjetas y préstamos. Puedes apartar dinero dentro de una cuenta y conciliar contra tu estado de cuenta.', where: 'Más → Cuentas' },
  { to: '/movimientos', title: 'Movimientos', text: 'Todo lo registrado, con filtros. Abre uno para corregirlo, anularlo o ver su comprobante.', where: 'Movimientos' },
  { to: '/deudas', title: 'Tarjetas y meses sin intereses', text: 'Fecha de corte y de pago, lo que toca pagar en cada ciclo y las compras a meses.', where: 'Deudas → Tarjetas de crédito' },
  { to: '/deudas', title: 'Deudas', text: 'Préstamos y otras deudas: cuánto deben, a quién, calendario de pagos y cuánto va a capital e intereses.', where: 'Deudas' },
  { to: '/deudas', title: 'Acuerdos entre ustedes', text: 'Préstamos entre las dos personas: una propone, la otra acepta, y cada pago se confirma.', where: 'Deudas → Entre ustedes' },
  { to: '/metas', title: 'Metas', text: 'Ahorro con propósito o compras futuras. Aparta dinero para cada meta y ve cuánto falta por quincena.', where: 'Más → Metas' },
  { to: '/simulador', title: 'Simulador', text: '¿Contado, tarjeta, meses, crédito o esperar? Ve cómo quedaría tu saldo los próximos 12 meses. Solo simula: no registra nada.', where: 'Más → Simular una compra' },
  { to: '/tandas', title: 'Tandas', text: 'Las que administran y aquellas en las que participan: turnos, aportaciones, entregas y faltantes.', where: 'Más → Tandas' },
  { to: '/despensa', title: 'Despensa y súper', text: 'Lo que hay en casa, la lista de compras y las visitas al súper ligadas a su gasto. Anota consumo y desperdicio.', where: 'Más → Despensa' },
  { to: '/ahorro-comun', title: 'Ahorro común', text: 'El saldo del ahorro que comparten y cuánto ha aportado cada persona, mes a mes.', where: 'Más → Ahorro común' },
  { to: '/avisos', title: 'Avisos y recordatorios', text: 'La campana avisa lo que vence. En Ajustes eliges qué avisos y con cuánta anticipación, y activas las notificaciones del celular.', where: 'Campana → Ajustes' },
  { to: '/preguntar', title: 'Pregúntale a FINANCIA', text: 'Respuestas al momento con tus cifras: disponible, pagos de la quincena y de la semana, deudas, ahorro y aportaciones.', where: 'Más → Pregúntale a FINANCIA' },
]

const RULES: { title: string; text: string }[] = [
  { title: 'Nada se registra solo', text: 'Los avisos sugieren y dejan todo prellenado; el dinero solo se mueve cuando una persona confirma.' },
  { title: 'Lo de cada quien, de cada quien', text: 'Cada persona ve todo el espacio, pero solo cambia lo suyo. Un gasto es de quien lo paga.' },
  { title: 'Aportar no es gastar', text: 'Pasar dinero al ahorro común es una aportación. No cuenta como gasto en ningún reporte.' },
  { title: 'Acuerdos de dos', text: 'Un préstamo entre ustedes solo existe cuando las dos lo aceptan. Cada pago también se confirma.' },
  { title: 'Corregir, no borrar', text: 'Los errores se corrigen o se anulan y queda constancia de quién y cuándo.' },
  { title: 'Privado y sin suscripciones', text: 'Tus avisos y ajustes son solo tuyos. La app no usa inteligencia artificial ni requiere ningún pago.' },
]

// Ejemplo fijo del manual (no son datos de nadie).
const FORMULA: { label: string; amount: string; pct: number; cls: string }[] = [
  { label: 'En tus cuentas', amount: '$18,850', pct: 100, cls: 'bg-brand-600 text-white' },
  { label: '− Apartado (metas)', amount: '$3,000', pct: 16, cls: 'bg-teal-500 text-white' },
  { label: '− Comprometido', amount: '$4,600', pct: 24.4, cls: 'bg-amber-400 text-amber-950' },
  { label: '= Disponible', amount: '$11,250', pct: 59.7, cls: 'bg-brand-800 text-white' },
]

function Steps({ steps }: { steps: Step[] }) {
  return (
    <ol className="grid gap-3 sm:grid-cols-2">
      {steps.map((s, i) => (
        <li key={s.title} className="rounded-xl border border-slate-200 bg-white p-4">
          <span className="mb-2 grid h-9 w-9 place-items-center rounded-full bg-brand-600 font-semibold text-white" aria-hidden>{i + 1}</span>
          <h3 className="font-semibold text-slate-900">{s.title}</h3>
          <p className="mt-1 text-sm text-slate-600">{s.text}</p>
        </li>
      ))}
    </ol>
  )
}

function Section({ id, title, intro, children }: { id: string; title: string; intro?: string; children: React.ReactNode }) {
  return (
    <section id={id} aria-label={title} className="space-y-3">
      <h2 className="text-xl font-semibold text-slate-900">{title}</h2>
      {intro && <p className="text-slate-600">{intro}</p>}
      {children}
    </section>
  )
}

export function ManualPage() {
  return (
    <div className="space-y-8">
      <PageHeader title="Manual de uso" description="Paso a paso: empezar, el día a día, el cierre de cada semana y para qué sirve cada sección." />
      <a href={PDF_URL} download className="inline-flex items-center gap-2 rounded-lg bg-brand-600 px-4 py-2.5 text-sm font-medium text-white hover:bg-brand-700">
        <Download className="h-4 w-4" aria-hidden /> Descargar el manual en PDF
      </a>

      <Section id="empezar" title="Empezar: una sola vez"
        intro="Cada persona hace los pasos 1, 2 y 5 en su celular; los demás, solo quien crea el espacio.">
        <Steps steps={START} />
      </Section>

      <Section id="diario" title="Día a día: un minuto"
        intro="Cada vez que entra o sale dinero, se anota. Lo programado llega como aviso y tú lo confirmas.">
        <Steps steps={DAILY} />
      </Section>

      <Section id="disponible" title="Cómo se calcula tu disponible"
        intro="El número grande de Inicio es lo que puedes gastar sin dejar de cubrir lo que ya debes, hasta tu próximo ingreso. Lo calcula la base de datos; la app solo lo muestra.">
        <div className="space-y-2" role="img" aria-label="Disponible igual a lo que hay en tus cuentas menos lo apartado menos lo comprometido">
          {FORMULA.map((f) => (
            <div key={f.label} className="grid grid-cols-[minmax(0,9rem)_minmax(0,1fr)] items-center gap-3 text-sm">
              <span className="font-medium text-slate-700">{f.label}</span>
              <span className={`block truncate rounded-md px-2 py-1.5 font-semibold ${f.cls}`} style={{ width: `${f.pct}%`, minWidth: '4.5rem' }}>{f.amount}</span>
            </div>
          ))}
        </div>
        <p className="text-xs text-slate-500">
          Ejemplo. "Comprometido" son los pagos programados y de tarjetas que vencen antes de tu próximo ingreso, incluidos los vencidos.
          El crédito sin usar de una tarjeta no es dinero disponible. En la vista "Juntos", las cuentas de ahorro no cuentan como disponible.
        </p>
      </Section>

      <Section id="semana" title="Cada semana: el cierre del domingo"
        intro='La semana va de lunes a domingo. El domingo a las 6 de la tarde llega el aviso "Tu cierre de la semana está listo".'>
        <Steps steps={WEEKLY} />
        <p className="text-sm text-slate-600">
          ¿Una duda rápida? En <Link to="/preguntar" className="font-medium text-brand-700 hover:underline">Pregúntale a FINANCIA</Link> hay
          respuestas al momento con tus cifras. No usa inteligencia artificial y tus datos no salen de FINANCIA.
        </p>
      </Section>

      <Section id="secciones" title="Cada sección, para qué sirve" intro="Están en el menú (en computadora, a la izquierda) o en Más (en el celular).">
        <ul className="grid gap-3 sm:grid-cols-2">
          {SECTIONS.map((s) => (
            <li key={s.title} className="rounded-xl border border-slate-200 bg-white p-4">
              <h3 className="font-semibold text-slate-900">
                <Link to={s.to} className="hover:underline">{s.title}</Link>
              </h3>
              <p className="mt-1 text-sm text-slate-600">{s.text}</p>
              <p className="mt-2 inline-block rounded-md bg-brand-50 px-2 py-0.5 text-xs font-medium text-brand-800">{s.where}</p>
            </li>
          ))}
        </ul>
      </Section>

      <Section id="reglas" title="Reglas de oro">
        <ul className="grid gap-3 sm:grid-cols-2">
          {RULES.map((r, i) => (
            <li key={r.title} className={i === 0 ? 'rounded-xl bg-amber-400 p-4 text-amber-950' : 'rounded-xl bg-brand-800 p-4 text-white'}>
              <h3 className="font-semibold">{r.title}</h3>
              <p className={i === 0 ? 'mt-1 text-sm' : 'mt-1 text-sm text-teal-100'}>{r.text}</p>
            </li>
          ))}
        </ul>
      </Section>

      <p className="text-xs text-slate-500">Si algo de la app no coincide con este manual, la app manda.</p>
    </div>
  )
}
