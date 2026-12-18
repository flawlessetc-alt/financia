-- =====================================================================
-- FINANCIA · Fase 3 · Entrega 3B
-- Acuerdos entre ustedes (Módulo 5, PLAN_FASE_3 §3B, D15, D23, D34, D36).
--
-- Reglas:
--   * Un acuerdo (financial_agreements) dice quién le debe a quién entre
--     las dos personas. NO mueve dinero: explica el saldo entre ustedes
--     que ya dejan "Le presté" o "Pagué su tarjeta o préstamo".
--   * Sus condiciones (concepto, importe, forma de pago, fechas, notas)
--     viven en versiones (agreement_terms). Solo la otra persona acepta o
--     rechaza una versión; quien la propuso puede retirarla. Un cambio a
--     un acuerdo aceptado es una versión nueva que se vuelve a aceptar
--     (D15); mientras tanto vale la versión anterior. Cancelar también se
--     propone y se acepta (de común acuerdo).
--   * Formas de pago: un pago con fecha, pagos fijos con calendario o
--     "Por definir" (sin fecha ni compromiso, D23). Sin intereses (D36).
--   * Cada pago es un "Le pagué / Me devolvió" (settlement) enlazado al
--     acuerdo (transactions.agreement_id). Cuenta al registrarse; quien
--     recibe lo confirma o lo marca "no lo reconozco" (D34). Si lo
--     registró o editó por última vez quien recibe, ya está confirmado.
--   * El calendario no se guarda: se calcula. Lo pagado se aplica a las
--     fechas en orden. Para quien paga es compromiso en su disponible;
--     para quien cobra aparece en Planeación como "por cobrar" y no cuenta
--     en su disponible (D23). En "Juntos" no cuenta: queda entre ustedes.
--   * Historial: agreement_events (propuesto, aceptado, rechazado,
--     retirado, pago confirmado, pago no reconocido) más la auditoría.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas y columnas
-- ---------------------------------------------------------------------

create table public.financial_agreements (
  id                uuid primary key default gen_random_uuid(),
  household_id      uuid not null references public.households (id),
  debtor_owner_id   uuid not null,
  creditor_owner_id uuid not null,
  status            text not null default 'proposed'
                      check (status in ('proposed', 'accepted', 'rejected', 'withdrawn', 'cancelled')),
  current_terms_id  uuid,
  pending_terms_id  uuid,
  created_by        uuid not null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  version           integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, debtor_owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, creditor_owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  check (debtor_owner_id <> creditor_owner_id),
  check ((status in ('accepted', 'cancelled')) = (current_terms_id is not null)),
  check (status <> 'proposed' or pending_terms_id is not null),
  check (status in ('proposed', 'accepted') or pending_terms_id is null)
);
create index financial_agreements_household_idx on public.financial_agreements (household_id, status);
comment on table public.financial_agreements is 'Acuerdo entre las dos personas: quién le debe a quién. No mueve dinero; sus condiciones están en agreement_terms.';
comment on column public.financial_agreements.current_terms_id is 'Versión aceptada que vale ahora (D15).';
comment on column public.financial_agreements.pending_terms_id is 'Propuesta esperando respuesta de la otra persona.';

create table public.agreement_terms (
  id                 uuid primary key default gen_random_uuid(),
  household_id       uuid not null references public.households (id),
  agreement_id       uuid not null,
  version_no         integer not null check (version_no >= 1),
  change_kind        text not null default 'terms' check (change_kind in ('terms', 'cancel')),
  concept            text not null check (char_length(btrim(concept)) between 1 and 120),
  amount             numeric(14, 2) not null check (amount > 0),
  payment_mode       text not null check (payment_mode in ('single', 'installments', 'tbd')),
  installment_amount numeric(14, 2) check (installment_amount is null or installment_amount > 0),
  recurrence         text check (recurrence is null or recurrence in ('weekly', 'biweekly', 'semimonthly', 'monthly')),
  first_due_on       date,
  notes              text check (notes is null or char_length(notes) <= 500),
  status             text not null default 'proposed'
                       check (status in ('proposed', 'accepted', 'rejected', 'withdrawn', 'superseded')),
  proposed_by        uuid not null,
  proposed_at        timestamptz not null default now(),
  decided_by         uuid,
  decided_at         timestamptz,
  paid_at_acceptance numeric(14, 2),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  version            integer not null default 1,
  unique (household_id, id),
  unique (agreement_id, version_no),
  foreign key (household_id, agreement_id) references public.financial_agreements (household_id, id),
  foreign key (household_id, proposed_by) references public.household_members (household_id, id),
  foreign key (household_id, decided_by) references public.household_members (household_id, id),
  check (payment_mode <> 'single' or (first_due_on is not null and installment_amount is null and recurrence is null)),
  check (payment_mode <> 'installments'
         or (first_due_on is not null and installment_amount is not null and recurrence is not null and installment_amount <= amount)),
  check (payment_mode <> 'tbd' or (first_due_on is null and installment_amount is null and recurrence is null)),
  check ((status = 'proposed') = (decided_at is null)),
  check ((decided_at is null) = (decided_by is null)),
  check (status not in ('accepted', 'rejected', 'superseded') or decided_by <> proposed_by),
  check (status <> 'withdrawn' or decided_by = proposed_by),
  check ((status in ('accepted', 'superseded')) = (paid_at_acceptance is not null))
);
comment on table public.agreement_terms is 'Versiones de las condiciones de un acuerdo. Cada cambio es una versión nueva que la otra persona acepta (D15).';
comment on column public.agreement_terms.change_kind is '''terms'': condiciones nuevas. ''cancel'': propuesta de cancelar el acuerdo de común acuerdo.';
comment on column public.agreement_terms.paid_at_acceptance is 'Lo pagado del acuerdo al aceptar esta versión: su calendario cubre solo lo que faltaba.';

alter table public.financial_agreements
  add constraint financial_agreements_current_fk foreign key (household_id, current_terms_id)
    references public.agreement_terms (household_id, id) deferrable initially deferred,
  add constraint financial_agreements_pending_fk foreign key (household_id, pending_terms_id)
    references public.agreement_terms (household_id, id) deferrable initially deferred;

create table public.agreement_events (
  id                  uuid primary key default gen_random_uuid(),
  seq                 bigint generated always as identity,
  household_id        uuid not null references public.households (id),
  agreement_id        uuid not null,
  event_type          text not null check (event_type in (
                        'proposed', 'accepted', 'rejected', 'withdrawn', 'payment_confirmed', 'payment_disputed')),
  terms_id            uuid,
  transaction_id      uuid,
  transaction_version integer,
  actor_member_id     uuid not null,
  note                text check (note is null or char_length(note) <= 300),
  created_at          timestamptz not null default now(),
  unique (household_id, id),
  foreign key (household_id, agreement_id) references public.financial_agreements (household_id, id),
  foreign key (household_id, terms_id) references public.agreement_terms (household_id, id),
  foreign key (household_id, actor_member_id) references public.household_members (household_id, id),
  check ((event_type in ('payment_confirmed', 'payment_disputed')) = (transaction_id is not null)),
  check ((transaction_id is null) = (transaction_version is null)),
  check ((transaction_id is null) = (terms_id is not null))
);
create index agreement_events_agreement_idx on public.agreement_events (agreement_id, seq);
create index agreement_events_tx_idx on public.agreement_events (transaction_id, transaction_version) where transaction_id is not null;
comment on table public.agreement_events is 'Historial de un acuerdo: propuestas, respuestas y confirmación de pagos (D34). Solo se agregan filas.';

alter table public.transactions add column agreement_id uuid;
alter table public.transactions
  add constraint transactions_agreement_fk foreign key (household_id, agreement_id)
    references public.financial_agreements (household_id, id);
create index transactions_agreement_idx on public.transactions (agreement_id) where agreement_id is not null;
comment on column public.transactions.agreement_id is 'Acuerdo que paga este movimiento (pago de quien debe a quien cobra).';

alter table public.agreement_events
  add constraint agreement_events_tx_fk foreign key (household_id, transaction_id)
    references public.transactions (household_id, id);

-- ---------------------------------------------------------------------
-- 2. Auxiliares
-- ---------------------------------------------------------------------

-- Lo pagado de un acuerdo: suma de sus pagos vigentes.
create function private.agreement_paid(p_agreement_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(t.amount), 0)::numeric(14, 2)
  from public.transactions t
  where t.agreement_id = p_agreement_id and t.status = 'posted';
$$;

-- ¿Puede este movimiento ser un pago del acuerdo? Sale de quien debe y
-- llega a quien cobra, como "Le pagué / Me devolvió".
create function private.agreement_link_ok(p_agreement_id uuid, p_type text, p_account_id uuid, p_to_account_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_type = 'settlement' and exists (
    select 1 from public.financial_agreements g
    join public.accounts a on a.id = p_account_id and a.owner_id = g.debtor_owner_id
    join public.accounts b on b.id = p_to_account_id and b.owner_id = g.creditor_owner_id
    where g.id = p_agreement_id);
$$;

-- Estado de confirmación de un pago (D34):
--   confirmed  quien cobra lo registró o lo editó por última vez, o lo confirmó
--   disputed   quien cobra dijo que no lo reconoce (en esta versión del pago)
--   pending    falta que quien cobra lo confirme
-- Editar el pago crea una versión nueva: se vuelve a confirmar.
create function private.payment_confirmation(p_tx public.transactions)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_tx.updated_by = (select o.member_id from public.financial_agreements g
                            join public.economic_owners o on o.id = g.creditor_owner_id
                            where g.id = p_tx.agreement_id) then 'confirmed'
    else coalesce((select case e.event_type when 'payment_confirmed' then 'confirmed' else 'disputed' end
                   from public.agreement_events e
                   where e.transaction_id = p_tx.id and e.transaction_version = p_tx.version
                   order by e.seq desc limit 1), 'pending')
  end;
$$;

-- Fechas de pago de los acuerdos aceptados hasta p_until. El calendario de
-- la versión vigente cubre lo que faltaba al aceptarla; lo pagado después
-- se aplica a las fechas en orden. La última fecha lleva el resto.
create function private.agreement_installments(p_household_id uuid, p_until date, p_agreement_id uuid default null)
returns table (
  agreement_id      uuid,
  seq               integer,
  due_date          date,
  debtor_owner_id   uuid,
  creditor_owner_id uuid,
  concept           text,
  expected_amount   numeric,
  confirmed_amount  numeric,
  pending_amount    numeric,
  status            text,
  agreement_version integer
)
language sql
stable
security definer
set search_path = ''
as $$
  with base as (
    select g.id, g.version, g.debtor_owner_id, g.creditor_owner_id, t.concept, t.payment_mode, t.first_due_on,
           t.recurrence, t.installment_amount,
           greatest(t.amount - t.paid_at_acceptance, 0) as base_amount,
           greatest(private.agreement_paid(g.id) - t.paid_at_acceptance, 0) as consumed
    from public.financial_agreements g
    join public.agreement_terms t on t.id = g.current_terms_id
    where g.household_id = p_household_id and g.status = 'accepted' and t.payment_mode <> 'tbd'
      and (p_agreement_id is null or g.id = p_agreement_id)
  ),
  plan as (
    select b.*,
           case when b.payment_mode = 'single' then 1
                else ceil(b.base_amount / b.installment_amount)::integer end as n,
           coalesce(b.installment_amount, b.base_amount) as step
    from base b
    where b.base_amount > 0
  ),
  dated as (
    select p.*, d.d as due, (row_number() over (partition by p.id order by d.d))::integer as k
    from plan p
    cross join lateral private.item_due_dates(
      case when p.payment_mode = 'single' then 'once' else p.recurrence end, p.first_due_on, null, p_until) as d(d)
  ),
  amounts as (
    select x.*,
           (case when x.k = x.n then x.base_amount - (x.n - 1) * x.step else x.step end)::numeric(14, 2) as expected,
           greatest(x.consumed - (x.k - 1) * x.step, 0) as applied
    from dated x
    where x.k <= x.n
  )
  select a.id, a.k, a.due, a.debtor_owner_id, a.creditor_owner_id, a.concept, a.expected,
         least(a.applied, a.expected)::numeric(14, 2),
         (a.expected - least(a.applied, a.expected))::numeric(14, 2),
         case when a.applied >= a.expected then 'confirmed' when a.applied > 0 then 'partial' else 'pending' end,
         a.version
  from amounts a;
$$;

-- Valida las condiciones de una versión.
create function private.validate_agreement_terms(
  p_concept text,
  p_amount numeric,
  p_payment_mode text,
  p_installment_amount numeric,
  p_recurrence text,
  p_first_due_on date,
  p_notes text
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_concept is null or char_length(p_concept) not between 1 and 120 then
    perform private.fail('invalid_input', 'concept');
  end if;
  if char_length(p_notes) > 500 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_payment_mode is null or p_payment_mode not in ('single', 'installments', 'tbd') then
    perform private.fail('invalid_input', 'payment_mode');
  end if;
  if p_payment_mode = 'tbd' then
    if p_installment_amount is not null or p_recurrence is not null or p_first_due_on is not null then
      perform private.fail('invalid_input', 'payment_mode');
    end if;
    return;
  end if;
  if p_first_due_on is null or p_first_due_on < date '2000-01-01' or p_first_due_on > private.today_mx() + 3660 then
    perform private.fail('invalid_input', 'first_due_on');
  end if;
  if p_payment_mode = 'single' then
    if p_installment_amount is not null or p_recurrence is not null then
      perform private.fail('invalid_input', 'payment_mode');
    end if;
    return;
  end if;
  if not private.valid_money(p_installment_amount, false) or p_installment_amount > p_amount then
    perform private.fail('invalid_input', 'installment_amount');
  end if;
  if p_recurrence is null or p_recurrence not in ('weekly', 'biweekly', 'semimonthly', 'monthly') then
    perform private.fail('invalid_input', 'recurrence');
  end if;
  if ceil(p_amount / p_installment_amount) > 240 then
    perform private.fail('invalid_input', 'installments');
  end if;
end;
$$;

-- Bloquea un acuerdo para cambiarlo (versión esperada) y confirma que quien
-- actúa es una de las dos personas del acuerdo.
create function private.lock_agreement(p_me public.household_members, p_agreement_id uuid, p_expected_version integer)
returns public.financial_agreements
language plpgsql
security definer
set search_path = ''
as $$
declare
  g public.financial_agreements;
begin
  select * into g from public.financial_agreements x
  where x.id = p_agreement_id and x.household_id = p_me.household_id
  for update;
  if not found then perform private.fail('not_found'); end if;
  if p_expected_version is null or g.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', g.version)::text);
  end if;
  if not exists (select 1 from public.economic_owners o
                 where o.member_id = p_me.id and o.id in (g.debtor_owner_id, g.creditor_owner_id)) then
    perform private.fail('forbidden');
  end if;
  return g;
end;
$$;

create function private.agreement_terms_json(p_terms public.agreement_terms)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select case when p_terms.id is null then null else jsonb_build_object(
    'id', p_terms.id, 'version_no', p_terms.version_no, 'change_kind', p_terms.change_kind,
    'concept', p_terms.concept, 'amount', p_terms.amount, 'payment_mode', p_terms.payment_mode,
    'installment_amount', p_terms.installment_amount, 'recurrence', p_terms.recurrence,
    'first_due_on', p_terms.first_due_on, 'notes', p_terms.notes, 'status', p_terms.status,
    'proposed_by', p_terms.proposed_by, 'proposed_at', p_terms.proposed_at,
    'decided_by', p_terms.decided_by, 'decided_at', p_terms.decided_at) end;
$$;

-- Resumen de un acuerdo para quien lo consulta (p_member_id).
--   display_status: proposed · accepted · tbd (aceptado "Por definir") ·
--   fulfilled (aceptado y pagado completo) · rejected · withdrawn · cancelled
--   my_action: respond (te toca aceptar o rechazar) · confirm (tienes pagos
--   por confirmar) · null
create function private.agreement_summary(p_agreement_id uuid, p_today date, p_member_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  g public.financial_agreements;
  t public.agreement_terms;
  p public.agreement_terms;
  v_paid numeric;
  v_remaining numeric;
  v_debtor_member uuid;
  v_creditor_member uuid;
  v_pending_conf integer;
  v_disputed integer;
  v_overdue numeric;
  v_next jsonb;
  v_display text;
  v_action text;
begin
  select * into g from public.financial_agreements x where x.id = p_agreement_id;
  if g.current_terms_id is not null then
    select * into t from public.agreement_terms x where x.id = g.current_terms_id;
  else
    select * into t from public.agreement_terms x where x.agreement_id = g.id order by x.version_no desc limit 1;
  end if;
  if g.pending_terms_id is not null then
    select * into p from public.agreement_terms x where x.id = g.pending_terms_id;
  end if;

  v_paid := private.agreement_paid(g.id);
  v_remaining := greatest(t.amount - v_paid, 0);
  select o.member_id into v_debtor_member from public.economic_owners o where o.id = g.debtor_owner_id;
  select o.member_id into v_creditor_member from public.economic_owners o where o.id = g.creditor_owner_id;

  select count(*) filter (where private.payment_confirmation(x) = 'pending'),
         count(*) filter (where private.payment_confirmation(x) = 'disputed')
    into v_pending_conf, v_disputed
  from public.transactions x
  where x.agreement_id = g.id and x.status = 'posted';

  select coalesce(sum(i.pending_amount), 0) into v_overdue
  from private.agreement_installments(g.household_id, p_today, g.id) i
  where i.due_date < p_today;

  select jsonb_build_object('due_date', i.due_date, 'pending_amount', i.pending_amount,
                            'expected_amount', i.expected_amount, 'is_overdue', i.due_date < p_today)
    into v_next
  from private.agreement_installments(g.household_id, p_today + 3660, g.id) i
  where i.status in ('pending', 'partial')
  order by i.due_date
  limit 1;

  v_display := case
    when g.status <> 'accepted' then g.status
    when v_remaining = 0 then 'fulfilled'
    when t.payment_mode = 'tbd' then 'tbd'
    else 'accepted' end;

  v_action := case
    when p.id is not null and p.proposed_by <> p_member_id and p_member_id in (v_debtor_member, v_creditor_member) then 'respond'
    when p_member_id = v_creditor_member and v_pending_conf > 0 then 'confirm'
    else null end;

  return jsonb_build_object(
    'id', g.id,
    'version', g.version,
    'status', g.status,
    'display_status', v_display,
    'debtor_owner_id', g.debtor_owner_id,
    'creditor_owner_id', g.creditor_owner_id,
    'created_by', g.created_by,
    'created_at', g.created_at,
    'terms', private.agreement_terms_json(t),
    'pending', private.agreement_terms_json(p),
    'paid', v_paid,
    'remaining', v_remaining::numeric(14, 2),
    'overdue_amount', v_overdue::numeric(14, 2),
    'next_installment', v_next,
    'payments_to_confirm', v_pending_conf,
    'payments_disputed', v_disputed,
    'my_action', v_action);
end;
$$;

-- Revisión de acuerdos (pruebas y restauración). INV-10:
--   10a pago enlazado que ya no va de quien debe a quien cobra
--   10b lo pagado pasa del importe vigente
--   10c versión vigente o pendiente con un estado que no corresponde
--   10d más de una versión aceptada vigente en un acuerdo
create function private.check_agreement_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'INV-10a', t.id::text
  from public.transactions t
  where t.household_id = p_household_id and t.agreement_id is not null
    and not private.agreement_link_ok(t.agreement_id, t.type, t.account_id, t.to_account_id)
  union all
  select 'INV-10b', g.id::text
  from public.financial_agreements g
  join public.agreement_terms t on t.id = g.current_terms_id
  where g.household_id = p_household_id and private.agreement_paid(g.id) > t.amount
  union all
  select 'INV-10c', g.id::text
  from public.financial_agreements g
  left join public.agreement_terms c on c.id = g.current_terms_id
  left join public.agreement_terms p on p.id = g.pending_terms_id
  where g.household_id = p_household_id
    and ((c.id is not null and (c.status <> 'accepted' or c.agreement_id <> g.id or c.change_kind <> 'terms'))
      or (p.id is not null and (p.status <> 'proposed' or p.agreement_id <> g.id)))
  union all
  select 'INV-10d', t.agreement_id::text
  from public.agreement_terms t
  where t.household_id = p_household_id and t.status = 'accepted' and t.change_kind = 'terms'
  group by t.agreement_id
  having count(*) > 1;
$$;

-- ---------------------------------------------------------------------
-- 3. Triggers
-- ---------------------------------------------------------------------

-- Enlace de un movimiento con un acuerdo. Al reemplazar (2D) un pago de
-- acuerdo, el reemplazo hereda el acuerdo si sigue yendo de quien debe a
-- quien cobra. El enlace no se cambia después.
create function private.check_agreement_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old uuid;
begin
  if tg_op = 'INSERT' and new.agreement_id is null and new.replaces_transaction_id is not null then
    select t.agreement_id into v_old from public.transactions t where t.id = new.replaces_transaction_id;
    if v_old is not null and private.agreement_link_ok(v_old, new.type, new.account_id, new.to_account_id) then
      new.agreement_id := v_old;
    end if;
  end if;

  if tg_op = 'UPDATE' and new.agreement_id is distinct from old.agreement_id then
    perform private.fail('agreement_linked');
  end if;
  if new.agreement_id is null then
    return new;
  end if;
  if not exists (select 1 from public.financial_agreements g where g.id = new.agreement_id and g.household_id = new.household_id)
     or not private.agreement_link_ok(new.agreement_id, new.type, new.account_id, new.to_account_id) then
    perform private.fail('agreement_linked');
  end if;
  if tg_op = 'INSERT' and new.replaces_transaction_id is null
     and not exists (select 1 from public.financial_agreements g where g.id = new.agreement_id and g.status = 'accepted') then
    perform private.fail('agreement_state');
  end if;
  return new;
end;
$$;

-- Lo pagado nunca pasa del importe vigente del acuerdo.
create function private.check_agreement_paid()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_amount numeric;
begin
  select t.amount into v_amount
  from public.financial_agreements g
  join public.agreement_terms t on t.id = g.current_terms_id
  where g.id = new.agreement_id;
  if v_amount is null or private.agreement_paid(new.agreement_id) > v_amount then
    perform private.fail('agreement_exceeded');
  end if;
  return null;
end;
$$;

create trigger agreement_link
  before insert or update of agreement_id, type, account_id, to_account_id on public.transactions
  for each row execute function private.check_agreement_link();

create trigger agreement_paid
  after insert or update of amount, status, agreement_id on public.transactions
  for each row when (new.agreement_id is not null)
  execute function private.check_agreement_paid();

create trigger set_updated_at before update on public.financial_agreements for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.agreement_terms      for each row execute function private.set_updated_at();
create trigger audit after insert or update or delete on public.financial_agreements for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.agreement_terms      for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.agreement_events     for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.financial_agreements for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.agreement_terms      for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.agreement_events     for each row execute function private.broadcast_change();

-- ---------------------------------------------------------------------
-- 4. Planeación: las fechas de los acuerdos
-- ---------------------------------------------------------------------

-- Igual que en 2B más los pagos de acuerdos de quien debe. No cuentan si
-- quien cobra también es parte de la vista ("Juntos"): queda entre ustedes.
create or replace function private.view_occurrences(p_household_id uuid, p_owners uuid[], p_until date)
returns table (
  item_id         uuid,
  due_date        date,
  direction       text,
  purpose         text,
  title           text,
  owner_id        uuid,
  expected_amount numeric,
  confirmed_amount numeric,
  pending_amount  numeric,
  status          text,
  amount_is_estimate boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select r.item_id, r.due_date, i.direction, i.purpose, i.title, i.owner_id,
         r.expected_amount, r.confirmed_amount, r.pending_amount, r.status, i.amount_is_estimate
  from private.occurrence_rows(p_household_id, p_until) r
  join public.scheduled_items i on i.id = r.item_id
  where i.owner_id = any (p_owners)
    and r.status in ('pending', 'partial')
    and not (i.purpose = 'contribution'
             and exists (select 1 from public.economic_owners o
                         where o.id = any (p_owners) and o.kind = 'shared' and o.household_id = p_household_id))
  union all
  select x.agreement_id, x.due_date, 'outflow', 'agreement_payment',
         left('Pago a ' || oc.display_name || ' · ' || x.concept, 120), x.debtor_owner_id,
         x.expected_amount, x.confirmed_amount, x.pending_amount, x.status, false
  from private.agreement_installments(p_household_id, p_until) x
  join public.economic_owners oc on oc.id = x.creditor_owner_id
  where x.debtor_owner_id = any (p_owners)
    and not (x.creditor_owner_id = any (p_owners))
    and x.status in ('pending', 'partial');
$$;

-- Igual que en 2B más las fechas de los acuerdos: para quien paga
-- ('agreement_payment') y para quien cobra ('agreement_receivable', solo
-- informativo: no entra al disponible, D23).
create or replace function public.planned_occurrences(
  p_household_id uuid,
  p_from date,
  p_to date,
  p_as_of date default null
)
returns table (
  item_id            uuid,
  due_date           date,
  fortnight_start    date,
  occurrence_id      uuid,
  occurrence_version integer,
  title              text,
  purpose            text,
  direction          text,
  owner_id           uuid,
  account_id         uuid,
  to_account_id      uuid,
  category_id        uuid,
  amount_is_estimate boolean,
  expected_amount    numeric,
  confirmed_amount   numeric,
  pending_amount     numeric,
  status             text,
  is_overdue         boolean,
  is_waived          boolean,
  item_version       integer
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_me public.household_members;
  v_today date;
begin
  v_me := private.require_active_member(p_household_id);
  v_today := coalesce(p_as_of, private.today_mx());
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 400 then
    perform private.fail('invalid_input', 'range');
  end if;

  return query
  select z.* from (
    select r.item_id, r.due_date, private.fortnight_start(r.due_date), r.occurrence_id, r.occurrence_version,
           i.title, i.purpose, i.direction, i.owner_id, i.account_id, i.to_account_id, i.category_id,
           i.amount_is_estimate, r.expected_amount, r.confirmed_amount, r.pending_amount, r.status,
           (r.status in ('pending', 'partial') and r.due_date < v_today), r.is_waived, i.version
    from private.occurrence_rows(p_household_id, p_to) r
    join public.scheduled_items i on i.id = r.item_id
    where r.due_date >= p_from
       or (r.status in ('pending', 'partial') and r.due_date < v_today)
    union all
    select x.agreement_id, x.due_date, private.fortnight_start(x.due_date), null::uuid, 0,
           v.title, v.purpose, v.direction, v.owner_id, null::uuid, null::uuid, null::uuid,
           false, x.expected_amount, x.confirmed_amount, x.pending_amount, x.status,
           (x.status in ('pending', 'partial') and x.due_date < v_today), false, x.agreement_version
    from private.agreement_installments(p_household_id, p_to) x
    join public.economic_owners od on od.id = x.debtor_owner_id
    join public.economic_owners oc on oc.id = x.creditor_owner_id
    cross join lateral (values
      ('agreement_payment', 'outflow', x.debtor_owner_id, left('Pago a ' || oc.display_name || ' · ' || x.concept, 120)),
      ('agreement_receivable', 'inflow', x.creditor_owner_id, left('Cobro a ' || od.display_name || ' · ' || x.concept, 120))
    ) as v (purpose, direction, owner_id, title)
    where x.due_date >= p_from
       or (x.status in ('pending', 'partial') and x.due_date < v_today)
  ) z
  order by z.due_date, z.direction desc, z.title;
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Exportación personal (2D) con los acuerdos (sección L)
-- ---------------------------------------------------------------------

alter function private.build_personal_export(uuid) rename to build_personal_export_2d;

create function private.agreements_export(p_member_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', g.id,
    'status', g.status,
    'debtor', od.display_name,
    'creditor', oc.display_name,
    'created_at', g.created_at,
    'terms', (select coalesce(jsonb_agg(private.agreement_terms_json(t) order by t.version_no), '[]'::jsonb)
              from public.agreement_terms t where t.agreement_id = g.id),
    'events', (select coalesce(jsonb_agg(jsonb_build_object(
                 'event_type', e.event_type, 'terms_id', e.terms_id, 'transaction_id', e.transaction_id,
                 'transaction_version', e.transaction_version, 'actor', ap.display_name, 'note', e.note,
                 'created_at', e.created_at) order by e.seq), '[]'::jsonb)
               from public.agreement_events e
               join public.household_members am on am.id = e.actor_member_id
               join public.profiles ap on ap.id = am.user_id
               where e.agreement_id = g.id),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object(
                   'transaction_id', t.id, 'operation_date', t.operation_date, 'amount', t.amount,
                   'status', t.status, 'confirmation', case when t.status = 'posted' then private.payment_confirmation(t) end)
                   order by t.operation_date, t.created_at), '[]'::jsonb)
                 from public.transactions t where t.agreement_id = g.id)
  ) order by g.created_at), '[]'::jsonb)
  from public.financial_agreements g
  join public.economic_owners od on od.id = g.debtor_owner_id
  join public.economic_owners oc on oc.id = g.creditor_owner_id
  where p_member_id in (od.member_id, oc.member_id);
$$;

create function private.build_personal_export(p_member_id uuid)
returns table (data jsonb, paths text[])
language sql
stable
security definer
set search_path = ''
as $$
  select x.data || jsonb_build_object('agreements', private.agreements_export(p_member_id)), x.paths
  from private.build_personal_export_2d(p_member_id) x;
$$;

-- ---------------------------------------------------------------------
-- 6. RPC
-- ---------------------------------------------------------------------

-- Proponer un acuerdo. Quien propone es una de las dos personas.
create function public.propose_agreement(
  p_request_id uuid,
  p_household_id uuid,
  p_debtor_owner_id uuid,
  p_creditor_owner_id uuid,
  p_concept text,
  p_amount numeric,
  p_payment_mode text,
  p_installment_amount numeric default null,
  p_recurrence text default null,
  p_first_due_on date default null,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  od public.economic_owners;
  oc public.economic_owners;
  v_concept text := nullif(btrim(coalesce(p_concept, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_agreement uuid := gen_random_uuid();
  v_terms uuid := gen_random_uuid();
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'propose_agreement', jsonb_build_object(
    'debtor', p_debtor_owner_id, 'creditor', p_creditor_owner_id, 'concept', v_concept, 'amount', p_amount,
    'payment_mode', p_payment_mode, 'installment_amount', p_installment_amount, 'recurrence', p_recurrence,
    'first_due_on', p_first_due_on, 'notes', v_notes), p_household_id);
  if v_replay is not null then return v_replay; end if;

  select * into od from public.economic_owners o where o.id = p_debtor_owner_id and o.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  select * into oc from public.economic_owners o where o.id = p_creditor_owner_id and o.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  if od.kind <> 'member' or oc.kind <> 'member' or od.id = oc.id or od.status <> 'active' or oc.status <> 'active'
     or not exists (select 1 from public.household_members m where m.id = od.member_id and m.status = 'active')
     or not exists (select 1 from public.household_members m where m.id = oc.member_id and m.status = 'active') then
    perform private.fail('invalid_input', 'owners');
  end if;
  if v_me.id not in (od.member_id, oc.member_id) then perform private.fail('forbidden'); end if;

  perform private.validate_agreement_terms(v_concept, p_amount, p_payment_mode, p_installment_amount,
                                           p_recurrence, p_first_due_on, v_notes);

  insert into public.financial_agreements (id, household_id, debtor_owner_id, creditor_owner_id, status,
                                           pending_terms_id, created_by)
  values (v_agreement, p_household_id, od.id, oc.id, 'proposed', v_terms, v_me.id);
  insert into public.agreement_terms (id, household_id, agreement_id, version_no, change_kind, concept, amount,
                                      payment_mode, installment_amount, recurrence, first_due_on, notes, proposed_by)
  values (v_terms, p_household_id, v_agreement, 1, 'terms', v_concept, p_amount, p_payment_mode,
          p_installment_amount, p_recurrence, p_first_due_on, v_notes, v_me.id);
  insert into public.agreement_events (household_id, agreement_id, event_type, terms_id, actor_member_id)
  values (p_household_id, v_agreement, 'proposed', v_terms, v_me.id);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'agreement_id', v_agreement, 'terms_id', v_terms, 'version', 1, 'status', 'proposed'));
end;
$$;

-- Aceptar o rechazar la propuesta pendiente (la inicial, un cambio o una
-- cancelación). Solo la otra persona; quien propuso no puede.
create function public.respond_agreement(
  p_request_id uuid,
  p_agreement_id uuid,
  p_expected_version integer,
  p_accept boolean,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  g public.financial_agreements;
  t public.agreement_terms;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_paid numeric;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.financial_agreements x where x.id = p_agreement_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'respond_agreement', jsonb_build_object(
    'agreement_id', p_agreement_id, 'expected_version', p_expected_version, 'accept', p_accept, 'note', v_note), v_household);
  if v_replay is not null then return v_replay; end if;

  g := private.lock_agreement(v_me, p_agreement_id, p_expected_version);
  if g.pending_terms_id is null then perform private.fail('agreement_state'); end if;
  if p_accept is null then perform private.fail('invalid_input', 'accept'); end if;
  if char_length(v_note) > 300 then perform private.fail('invalid_input', 'note'); end if;
  select * into t from public.agreement_terms x where x.id = g.pending_terms_id for update;
  if t.proposed_by = v_me.id then perform private.fail('forbidden'); end if;

  if p_accept then
    v_paid := private.agreement_paid(g.id);
    if t.change_kind = 'cancel' then
      update public.agreement_terms
      set status = 'accepted', decided_by = v_me.id, decided_at = now(), paid_at_acceptance = v_paid, version = version + 1
      where id = t.id;
      update public.financial_agreements
      set status = 'cancelled', pending_terms_id = null, version = version + 1
      where id = g.id
      returning * into g;
    else
      if t.amount < v_paid then perform private.fail('agreement_exceeded'); end if;
      update public.agreement_terms set status = 'superseded', version = version + 1 where id = g.current_terms_id;
      update public.agreement_terms
      set status = 'accepted', decided_by = v_me.id, decided_at = now(), paid_at_acceptance = v_paid, version = version + 1
      where id = t.id;
      update public.financial_agreements
      set status = 'accepted', current_terms_id = t.id, pending_terms_id = null, version = version + 1
      where id = g.id
      returning * into g;
    end if;
  else
    update public.agreement_terms
    set status = 'rejected', decided_by = v_me.id, decided_at = now(), version = version + 1
    where id = t.id;
    update public.financial_agreements
    set status = case when status = 'proposed' then 'rejected' else status end, pending_terms_id = null, version = version + 1
    where id = g.id
    returning * into g;
  end if;

  insert into public.agreement_events (household_id, agreement_id, event_type, terms_id, actor_member_id, note)
  values (v_household, g.id, case when p_accept then 'accepted' else 'rejected' end, t.id, v_me.id, v_note);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'agreement_id', g.id, 'version', g.version, 'status', g.status, 'terms_id', t.id));
end;
$$;

-- Proponer condiciones nuevas para un acuerdo aceptado (D15). Mientras no
-- se acepten, siguen valiendo las anteriores.
create function public.propose_agreement_change(
  p_request_id uuid,
  p_agreement_id uuid,
  p_expected_version integer,
  p_concept text,
  p_amount numeric,
  p_payment_mode text,
  p_installment_amount numeric default null,
  p_recurrence text default null,
  p_first_due_on date default null,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  g public.financial_agreements;
  v_concept text := nullif(btrim(coalesce(p_concept, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_terms uuid := gen_random_uuid();
  v_no integer;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.financial_agreements x where x.id = p_agreement_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'propose_agreement_change', jsonb_build_object(
    'agreement_id', p_agreement_id, 'expected_version', p_expected_version, 'concept', v_concept, 'amount', p_amount,
    'payment_mode', p_payment_mode, 'installment_amount', p_installment_amount, 'recurrence', p_recurrence,
    'first_due_on', p_first_due_on, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  g := private.lock_agreement(v_me, p_agreement_id, p_expected_version);
  if g.status <> 'accepted' then perform private.fail('agreement_state'); end if;
  if g.pending_terms_id is not null then perform private.fail('agreement_pending'); end if;
  perform private.validate_agreement_terms(v_concept, p_amount, p_payment_mode, p_installment_amount,
                                           p_recurrence, p_first_due_on, v_notes);
  if p_amount < private.agreement_paid(g.id) then perform private.fail('agreement_exceeded'); end if;

  select max(t.version_no) + 1 into v_no from public.agreement_terms t where t.agreement_id = g.id;
  insert into public.agreement_terms (id, household_id, agreement_id, version_no, change_kind, concept, amount,
                                      payment_mode, installment_amount, recurrence, first_due_on, notes, proposed_by)
  values (v_terms, v_household, g.id, v_no, 'terms', v_concept, p_amount, p_payment_mode,
          p_installment_amount, p_recurrence, p_first_due_on, v_notes, v_me.id);
  update public.financial_agreements set pending_terms_id = v_terms, version = version + 1
  where id = g.id
  returning * into g;
  insert into public.agreement_events (household_id, agreement_id, event_type, terms_id, actor_member_id)
  values (v_household, g.id, 'proposed', v_terms, v_me.id);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'agreement_id', g.id, 'version', g.version, 'terms_id', v_terms, 'version_no', v_no));
end;
$$;

-- Proponer cancelar un acuerdo aceptado (de común acuerdo).
create function public.propose_agreement_cancel(
  p_request_id uuid,
  p_agreement_id uuid,
  p_expected_version integer,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  g public.financial_agreements;
  c public.agreement_terms;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_terms uuid := gen_random_uuid();
  v_no integer;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.financial_agreements x where x.id = p_agreement_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'propose_agreement_cancel', jsonb_build_object(
    'agreement_id', p_agreement_id, 'expected_version', p_expected_version, 'note', v_note), v_household);
  if v_replay is not null then return v_replay; end if;

  g := private.lock_agreement(v_me, p_agreement_id, p_expected_version);
  if g.status <> 'accepted' then perform private.fail('agreement_state'); end if;
  if g.pending_terms_id is not null then perform private.fail('agreement_pending'); end if;
  if char_length(v_note) > 300 then perform private.fail('invalid_input', 'note'); end if;

  select * into c from public.agreement_terms t where t.id = g.current_terms_id;
  select max(t.version_no) + 1 into v_no from public.agreement_terms t where t.agreement_id = g.id;
  insert into public.agreement_terms (id, household_id, agreement_id, version_no, change_kind, concept, amount,
                                      payment_mode, installment_amount, recurrence, first_due_on, notes, proposed_by)
  values (v_terms, v_household, g.id, v_no, 'cancel', c.concept, c.amount, c.payment_mode,
          c.installment_amount, c.recurrence, c.first_due_on, c.notes, v_me.id);
  update public.financial_agreements set pending_terms_id = v_terms, version = version + 1
  where id = g.id
  returning * into g;
  insert into public.agreement_events (household_id, agreement_id, event_type, terms_id, actor_member_id, note)
  values (v_household, g.id, 'proposed', v_terms, v_me.id, v_note);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'agreement_id', g.id, 'version', g.version, 'terms_id', v_terms, 'version_no', v_no));
end;
$$;

-- Retirar la propuesta propia que aún no se contesta.
create function public.withdraw_agreement_proposal(
  p_request_id uuid,
  p_agreement_id uuid,
  p_expected_version integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  g public.financial_agreements;
  t public.agreement_terms;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.financial_agreements x where x.id = p_agreement_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'withdraw_agreement_proposal', jsonb_build_object(
    'agreement_id', p_agreement_id, 'expected_version', p_expected_version), v_household);
  if v_replay is not null then return v_replay; end if;

  g := private.lock_agreement(v_me, p_agreement_id, p_expected_version);
  if g.pending_terms_id is null then perform private.fail('agreement_state'); end if;
  select * into t from public.agreement_terms x where x.id = g.pending_terms_id for update;
  if t.proposed_by <> v_me.id then perform private.fail('forbidden'); end if;

  update public.agreement_terms
  set status = 'withdrawn', decided_by = v_me.id, decided_at = now(), version = version + 1
  where id = t.id;
  update public.financial_agreements
  set status = case when status = 'proposed' then 'withdrawn' else status end, pending_terms_id = null, version = version + 1
  where id = g.id
  returning * into g;
  insert into public.agreement_events (household_id, agreement_id, event_type, terms_id, actor_member_id)
  values (v_household, g.id, 'withdrawn', t.id, v_me.id);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'agreement_id', g.id, 'version', g.version, 'status', g.status));
end;
$$;

-- Registrar un pago del acuerdo: "Le pagué / Me devolvió" enlazado. Lo
-- puede registrar cualquiera de las dos personas; cuenta desde ahora (D34).
create function public.pay_agreement(
  p_request_id uuid,
  p_agreement_id uuid,
  p_operation_date date,
  p_account_id uuid,
  p_to_account_id uuid,
  p_amount numeric,
  p_description text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  g public.financial_agreements;
  c public.agreement_terms;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_type text;
  v_tx public.transactions;
  v_paid numeric;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.financial_agreements x where x.id = p_agreement_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'pay_agreement', jsonb_build_object(
    'agreement_id', p_agreement_id, 'operation_date', p_operation_date, 'account_id', p_account_id,
    'to_account_id', p_to_account_id, 'amount', p_amount, 'description', v_desc), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into g from public.financial_agreements x where x.id = p_agreement_id for update;
  if g.status <> 'accepted' then perform private.fail('agreement_state'); end if;
  if char_length(v_desc) > 120 then perform private.fail('invalid_input', 'text'); end if;
  select * into c from public.agreement_terms t where t.id = g.current_terms_id;
  v_desc := coalesce(v_desc, left('Pago del acuerdo: ' || c.concept, 120));

  v_type := private.prepare_capture(v_me, 'repayment', p_amount, p_operation_date, p_account_id,
                                    p_to_account_id, null, null, true);
  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                   description, recorded_by, updated_by, request_id, agreement_id)
  values (v_household, v_type, p_operation_date, p_amount, p_account_id, p_to_account_id,
          v_desc, v_me.id, v_me.id, p_request_id, g.id)
  returning * into v_tx;
  perform private.write_entries(v_tx.id);

  v_paid := private.agreement_paid(g.id);
  return private.idem_finish(p_request_id, jsonb_build_object(
    'transaction_id', v_tx.id, 'version', v_tx.version, 'paid', v_paid,
    'remaining', greatest(c.amount - v_paid, 0)::numeric(14, 2),
    'confirmation', private.payment_confirmation(v_tx)));
end;
$$;

-- Quien recibe confirma un pago o dice que no lo reconoce (D34).
create function public.confirm_agreement_payment(
  p_request_id uuid,
  p_transaction_id uuid,
  p_expected_version integer,
  p_confirm boolean,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_tx public.transactions;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_creditor_member uuid;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.transactions t
  where t.id = p_transaction_id and t.agreement_id is not null;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'confirm_agreement_payment', jsonb_build_object(
    'transaction_id', p_transaction_id, 'expected_version', p_expected_version, 'confirm', p_confirm,
    'note', v_note), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_tx from public.transactions t where t.id = p_transaction_id for update;
  if v_tx.status <> 'posted' then perform private.fail('transaction_void'); end if;
  if p_expected_version is null or v_tx.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_tx.version)::text);
  end if;
  select o.member_id into v_creditor_member
  from public.financial_agreements g join public.economic_owners o on o.id = g.creditor_owner_id
  where g.id = v_tx.agreement_id;
  if v_creditor_member is distinct from v_me.id then perform private.fail('forbidden'); end if;
  if p_confirm is null then perform private.fail('invalid_input', 'confirm'); end if;
  if char_length(v_note) > 300 then perform private.fail('invalid_input', 'note'); end if;
  if private.payment_confirmation(v_tx) = 'confirmed' then perform private.fail('invalid_input', 'already_confirmed'); end if;

  insert into public.agreement_events (household_id, agreement_id, event_type, transaction_id, transaction_version,
                                       actor_member_id, note)
  values (v_household, v_tx.agreement_id, case when p_confirm then 'payment_confirmed' else 'payment_disputed' end,
          v_tx.id, v_tx.version, v_me.id, v_note);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'transaction_id', v_tx.id, 'agreement_id', v_tx.agreement_id,
    'confirmation', case when p_confirm then 'confirmed' else 'disputed' end));
end;
$$;

-- Acuerdos del espacio y saldos entre ustedes. pairs: cuánto le debe una
-- persona a la otra según el libro, cuánto explican los acuerdos abiertos
-- (propuestos o aceptados con algo pendiente) y cuánto queda sin acuerdo.
create function public.agreements_overview(p_household_id uuid, p_as_of date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_today date;
  v_items jsonb;
  v_pairs jsonb;
begin
  v_me := private.require_active_member(p_household_id);
  v_today := coalesce(p_as_of, private.today_mx());

  select coalesce(jsonb_agg(q.s order by q.rank, q.created_at desc), '[]'::jsonb) into v_items
  from (
    select private.agreement_summary(g.id, v_today, v_me.id) as s,
           case when g.status in ('proposed', 'accepted') then 0 else 1 end as rank,
           g.created_at
    from public.financial_agreements g
    where g.household_id = p_household_id
  ) q;

  select coalesce(jsonb_agg(jsonb_build_object(
           'debtor_owner_id', x.debtor, 'creditor_owner_id', x.creditor, 'balance', x.balance,
           'covered', least(x.covered, x.balance)::numeric(14, 2),
           'uncovered', greatest(x.balance - x.covered, 0)::numeric(14, 2))
         order by x.balance desc), '[]'::jsonb)
    into v_pairs
  from (
    select a.counterpart_owner_id as debtor, a.owner_id as creditor, b.balance,
           coalesce((select sum((e ->> 'remaining')::numeric)
                     from jsonb_array_elements(v_items) e
                     where (e ->> 'debtor_owner_id')::uuid = a.counterpart_owner_id
                       and (e ->> 'creditor_owner_id')::uuid = a.owner_id
                       and e ->> 'display_status' in ('proposed', 'accepted', 'tbd')), 0) as covered
    from public.accounts a
    join public.account_balances b on b.account_id = a.id
    where a.household_id = p_household_id and a.kind = 'owner_balance' and b.balance > 0
  ) x;

  return jsonb_build_object(
    'as_of', v_today,
    'agreements', v_items,
    'pairs', v_pairs,
    'actions_for_me', (select count(*) from jsonb_array_elements(v_items) e where e ->> 'my_action' is not null));
end;
$$;

-- Detalle de un acuerdo: resumen, versiones, historial, pagos y fechas.
create function public.agreement_detail(p_agreement_id uuid, p_as_of date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_today date;
begin
  select g.household_id into v_household from public.financial_agreements g where g.id = p_agreement_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_today := coalesce(p_as_of, private.today_mx());

  return private.agreement_summary(p_agreement_id, v_today, v_me.id) || jsonb_build_object(
    'versions', (select coalesce(jsonb_agg(private.agreement_terms_json(t) order by t.version_no desc), '[]'::jsonb)
                 from public.agreement_terms t where t.agreement_id = p_agreement_id),
    'events', (select coalesce(jsonb_agg(jsonb_build_object(
                 'id', e.id, 'event_type', e.event_type, 'terms_id', e.terms_id, 'version_no', t.version_no,
                 'change_kind', t.change_kind, 'transaction_id', e.transaction_id,
                 'actor_member_id', e.actor_member_id, 'note', e.note, 'created_at', e.created_at)
                 order by e.seq desc), '[]'::jsonb)
               from public.agreement_events e
               left join public.agreement_terms t on t.id = e.terms_id
               where e.agreement_id = p_agreement_id),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object(
                   'transaction_id', x.id, 'version', x.version, 'operation_date', x.operation_date,
                   'amount', x.amount, 'status', x.status, 'account_id', x.account_id, 'to_account_id', x.to_account_id,
                   'recorded_by', x.recorded_by, 'recorded_at', x.recorded_at,
                   'confirmation', case when x.status = 'posted' then private.payment_confirmation(x) end,
                   'confirmation_note', (select e.note from public.agreement_events e
                                         where e.transaction_id = x.id and e.transaction_version = x.version
                                         order by e.seq desc limit 1))
                   order by x.operation_date desc, x.created_at desc), '[]'::jsonb)
                 from public.transactions x where x.agreement_id = p_agreement_id),
    'installments', (select coalesce(jsonb_agg(jsonb_build_object(
                       'seq', i.seq, 'due_date', i.due_date, 'expected_amount', i.expected_amount,
                       'confirmed_amount', i.confirmed_amount, 'pending_amount', i.pending_amount,
                       'status', i.status, 'is_overdue', i.status in ('pending', 'partial') and i.due_date < v_today)
                       order by i.seq), '[]'::jsonb)
                     from private.agreement_installments(v_household, v_today + 3660, p_agreement_id) i
                     where i.seq <= 120));
end;
$$;

-- ---------------------------------------------------------------------
-- 7. Seguridad: RLS y permisos
-- ---------------------------------------------------------------------

alter table public.financial_agreements enable row level security;
alter table public.agreement_terms enable row level security;
alter table public.agreement_events enable row level security;
create policy financial_agreements_select on public.financial_agreements
  for select to authenticated using (private.is_active_member(household_id));
create policy agreement_terms_select on public.agreement_terms
  for select to authenticated using (private.is_active_member(household_id));
create policy agreement_events_select on public.agreement_events
  for select to authenticated using (private.is_active_member(household_id));

revoke all on public.financial_agreements, public.agreement_terms, public.agreement_events from public, anon, authenticated;
grant select on public.financial_agreements, public.agreement_terms, public.agreement_events to authenticated;

revoke execute on all functions in schema public from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;

grant execute on function
  -- Fase 1
  public.create_household(uuid, text),
  public.create_invitation(uuid, uuid, text, text),
  public.revoke_invitation(uuid, uuid),
  public.accept_invitation(uuid, text),
  public.leave_household(uuid, uuid),
  public.remove_member(uuid, uuid, uuid),
  public.create_sync_probe(uuid, uuid, text),
  public.update_sync_probe(uuid, uuid, integer, text),
  public.get_operation_result(uuid),
  -- Fase 2A
  public.create_account(uuid, uuid, uuid, text, text, numeric, date, boolean, text, text, uuid),
  public.update_account(uuid, uuid, integer, text, boolean, text, text),
  public.set_account_archived(uuid, uuid, integer, boolean),
  public.create_category(uuid, uuid, text, text, text, text),
  public.update_category(uuid, uuid, integer, text, text, text, boolean),
  public.create_counterparty(uuid, uuid, text, text, text),
  public.record_transaction(uuid, uuid, text, date, numeric, uuid, uuid, uuid, text, text),
  public.update_transaction(uuid, uuid, integer, date, numeric, uuid, uuid, uuid, text, text),
  public.void_transaction(uuid, uuid, integer, text),
  public.propose_correction(uuid, uuid, text, date, numeric, uuid, uuid, uuid, text, text, text),
  public.resolve_correction(uuid, uuid, boolean, text),
  public.cancel_correction(uuid, uuid),
  public.shared_savings_history(uuid, integer),
  -- Fase 2B
  public.availability(uuid, text, uuid, date),
  public.projected_balance(uuid, text, uuid, date, date),
  public.planned_occurrences(uuid, date, date, date),
  public.create_scheduled_item(uuid, uuid, text, text, uuid, numeric, text, date, date, boolean, uuid, uuid, uuid, text),
  public.update_scheduled_item(uuid, uuid, integer, text, numeric, date, boolean, uuid, uuid, uuid, text),
  public.set_scheduled_item_archived(uuid, uuid, integer, boolean),
  public.confirm_occurrence(uuid, uuid, date, integer, numeric, date, uuid, uuid, uuid, text, boolean),
  public.update_occurrence(uuid, uuid, date, integer, text, numeric),
  public.create_allocation(uuid, uuid, uuid, text, text, numeric, boolean),
  public.update_allocation(uuid, uuid, integer, text, text, numeric, boolean),
  public.release_allocation(uuid, uuid, integer),
  -- Fase 2C
  public.card_commitments(uuid, date, date),
  public.card_overview(uuid, date),
  public.create_credit_card(uuid, uuid, uuid, text, integer, text, integer, numeric, text, text, date, numeric, date, date, numeric, jsonb),
  public.update_credit_card(uuid, uuid, integer, integer, text, integer, numeric),
  public.register_card_statement(uuid, uuid, date, integer, numeric, date, numeric, numeric, numeric),
  public.remove_card_statement(uuid, uuid, integer),
  public.record_installment_purchase(uuid, uuid, date, numeric, uuid, uuid, integer, text, text),
  public.add_existing_installment_plan(uuid, uuid, text, numeric, integer),
  -- Fase 2D
  public.reconcile_account(uuid, uuid, date, numeric, text),
  public.undo_reconciliation(uuid, uuid, integer),
  public.account_reconciliation_overview(uuid, date),
  public.replace_transaction(uuid, uuid, integer, date, numeric, uuid, uuid, uuid, text, text, text),
  public.account_history(uuid, integer),
  public.add_attachment(uuid, uuid, text, text, text),
  public.remove_attachment(uuid, uuid, integer),
  public.mark_export_downloaded(uuid, uuid),
  -- Fase 3A
  public.create_debt(uuid, uuid, uuid, text, text, numeric, date, text, numeric, numeric, date, date, numeric, text, date, uuid, text),
  public.save_debt(uuid, uuid, integer, text, numeric, numeric, date, date, text),
  public.create_debt_schedule(uuid, uuid, numeric, text, date, date, uuid),
  public.pay_debt(uuid, uuid, date, uuid, numeric, numeric, date, integer, boolean, text),
  public.void_debt_payment(uuid, uuid, text),
  public.debt_payments(uuid, integer),
  public.debts_overview(uuid, date),
  -- Fase 3B
  public.propose_agreement(uuid, uuid, uuid, uuid, text, numeric, text, numeric, text, date, text),
  public.respond_agreement(uuid, uuid, integer, boolean, text),
  public.propose_agreement_change(uuid, uuid, integer, text, numeric, text, numeric, text, date, text),
  public.propose_agreement_cancel(uuid, uuid, integer, text),
  public.withdraw_agreement_proposal(uuid, uuid, integer),
  public.pay_agreement(uuid, uuid, date, uuid, uuid, numeric, text),
  public.confirm_agreement_payment(uuid, uuid, integer, boolean, text),
  public.agreements_overview(uuid, date),
  public.agreement_detail(uuid, date)
  to authenticated;

-- Auxiliares que evalúan las políticas RLS (se ejecutan como el usuario).
grant execute on function
  private.is_active_member(uuid),
  private.is_active_admin(uuid),
  private.shares_household_with(uuid),
  private.topic_household_id(text),
  private.attachment_household(text),
  private.can_read_exported_file(text)
  to authenticated;
