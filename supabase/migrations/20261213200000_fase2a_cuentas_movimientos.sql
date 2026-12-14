-- =====================================================================
-- FINANCIA · Fase 2 · Entrega 2A · Cuentas y movimientos (el libro)
--
-- Referencias: docs/PLAN_FASE_2.md (2A), docs/PROPUESTA_ARQUITECTURA_FINANCIA.md
-- (C.1, C.3, C.6, E.1, E.13) y docs/DECISIONES.md (D2, D3a, D3b, D7, D10, D22).
--
-- Reglas clave:
--   * Partida doble invisible: cada movimiento suma 0 en total y por titular.
--     Se verifica al escribir (private.check_transaction) y, como red de
--     seguridad, con triggers diferidos al confirmar la transacción.
--   * Los saldos NO se guardan: se calculan de las líneas (vista account_balances).
--   * Nada financiero se borra: los movimientos se anulan.
--   * Toda escritura por RPC idempotente; identidad desde auth.uid().
--   * D22: el apoyo entre integrantes es gasto de quien da e ingreso de quien
--     recibe, con categorías marcadas "entre integrantes".
--   * D3b pospuesta: no hay gastos repartidos; todo gasto es de quien paga.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. El fondo común se llama "Ahorro común" (D3a)
-- ---------------------------------------------------------------------
update public.economic_owners
set display_name = 'Ahorro común', version = version + 1
where kind = 'shared' and display_name = 'Fondo común';

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------

create table public.categories (
  id                 uuid primary key default gen_random_uuid(),
  household_id       uuid not null references public.households (id),
  name               text not null check (char_length(btrim(name)) between 1 and 60),
  kind               text not null check (kind in ('income', 'expense', 'owner_transfer', 'opening_balance', 'adjustment')),
  system_key         text check (system_key in (
                       'opening_balance', 'adjustment', 'contribution', 'withdrawal',
                       'support_given', 'support_received', 'interest_fees')),
  is_member_internal boolean not null default false,
  icon               text check (icon is null or char_length(icon) <= 40),
  color              text check (color is null or color ~ '^#[0-9a-fA-F]{6}$'),
  archived_at        timestamptz,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  version            integer not null default 1,
  unique (household_id, id),
  check (
       (system_key is null               and kind in ('income', 'expense'))
    or (system_key = 'opening_balance'   and kind = 'opening_balance')
    or (system_key = 'adjustment'        and kind = 'adjustment')
    or (system_key in ('contribution', 'withdrawal') and kind = 'owner_transfer')
    or (system_key = 'support_given'     and kind = 'expense')
    or (system_key = 'support_received'  and kind = 'income')
    or (system_key = 'interest_fees'     and kind = 'expense')
  ),
  check (is_member_internal = coalesce(system_key in ('support_given', 'support_received'), false)),
  check (system_key is null or archived_at is null)
);
create unique index categories_system_uidx on public.categories (household_id, system_key) where system_key is not null;
create unique index categories_name_uidx on public.categories (household_id, kind, lower(btrim(name))) where archived_at is null;
comment on table public.categories is 'Categorías de ingreso y gasto, más categorías de sistema (saldo inicial, traspasos, apoyos).';
comment on column public.categories.is_member_internal is 'D22: apoyo entre integrantes. Se muestra en la vista personal y se omite en la vista conjunta.';

create table public.counterparties (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  name         text not null check (char_length(btrim(name)) between 1 and 80),
  kind         text not null check (kind in ('person', 'institution')),
  notes        text check (notes is null or char_length(notes) <= 500),
  archived_at  timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id)
);
create unique index counterparties_name_uidx on public.counterparties (household_id, lower(btrim(name))) where archived_at is null;
comment on table public.counterparties is 'Personas o instituciones fuera del espacio (préstamo a un amigo, banco).';

create table public.accounts (
  id                   uuid primary key default gen_random_uuid(),
  household_id         uuid not null references public.households (id),
  name                 text not null check (char_length(btrim(name)) between 1 and 60),
  kind                 text not null check (kind in (
                         'cash', 'checking', 'savings', 'credit_card', 'loan',
                         'owner_balance', 'external_balance')),
  owner_id             uuid not null,
  currency             char(3) not null default 'MXN' check (currency = 'MXN'),
  is_liquid            boolean not null default false,
  counterpart_owner_id uuid,
  counterparty_id      uuid,
  institution          text check (institution is null or char_length(institution) <= 60),
  last4                text check (last4 is null or last4 ~ '^[0-9]{4}$'),
  archived_at          timestamptz,
  created_by           uuid,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  version              integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, counterpart_owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, counterparty_id) references public.counterparties (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  check ((kind = 'owner_balance') = (counterpart_owner_id is not null)),
  check ((kind = 'external_balance') = (counterparty_id is not null)),
  check (counterpart_owner_id is null or counterpart_owner_id <> owner_id),
  check (is_liquid = false or kind in ('cash', 'checking', 'savings')),
  check (kind = 'owner_balance' or created_by is not null)
);
create unique index accounts_owner_balance_uidx on public.accounts (owner_id, counterpart_owner_id) where kind = 'owner_balance';
create index accounts_household_idx on public.accounts (household_id, owner_id);
comment on table public.accounts is 'Cuentas de dinero, tarjetas, préstamos y saldos entre titulares. El saldo se calcula (account_balances).';
comment on column public.accounts.is_liquid is 'Cuenta como disponible (D7): efectivo y débito sí; ahorro solo si se marca.';

create table public.transactions (
  id                      uuid primary key default gen_random_uuid(),
  household_id            uuid not null references public.households (id),
  type                    text not null check (type in (
                            'income', 'expense', 'transfer', 'owner_contribution', 'owner_withdrawal',
                            'member_support', 'card_payment', 'card_charge', 'loan_given', 'loan_received',
                            'loan_payment', 'settlement', 'paid_on_behalf', 'tanda_contribution',
                            'tanda_payout', 'custody_receipt', 'opening_balance', 'adjustment')),
  operation_date          date not null,
  amount                  numeric(14, 2) not null check (amount <> 0),
  currency                char(3) not null default 'MXN' check (currency = 'MXN'),
  account_id              uuid not null,
  to_account_id           uuid,
  category_id             uuid,
  description             text check (description is null or char_length(description) <= 120),
  notes                   text check (notes is null or char_length(notes) <= 1000),
  status                  text not null default 'posted' check (status in ('posted', 'void')),
  void_reason             text check (void_reason is null or char_length(void_reason) <= 200),
  voided_by               uuid,
  voided_at               timestamptz,
  replaces_transaction_id uuid,
  recorded_by             uuid not null,
  updated_by              uuid not null,
  request_id              uuid not null,
  recorded_at             timestamptz not null default now(),
  created_at              timestamptz not null default now(),
  updated_at              timestamptz not null default now(),
  version                 integer not null default 1,
  unique (household_id, id),
  unique (household_id, request_id),
  foreign key (household_id, account_id) references public.accounts (household_id, id),
  foreign key (household_id, to_account_id) references public.accounts (household_id, id),
  foreign key (household_id, category_id) references public.categories (household_id, id),
  foreign key (household_id, recorded_by) references public.household_members (household_id, id),
  foreign key (household_id, updated_by) references public.household_members (household_id, id),
  foreign key (household_id, voided_by) references public.household_members (household_id, id),
  foreign key (household_id, replaces_transaction_id) references public.transactions (household_id, id),
  check ((status = 'void') = (voided_at is not null)),
  check (type = 'opening_balance' or amount > 0)
);
create index transactions_household_date_idx on public.transactions (household_id, operation_date desc, created_at desc);
create index transactions_account_idx on public.transactions (household_id, account_id);
create index transactions_to_account_idx on public.transactions (household_id, to_account_id);
comment on table public.transactions is 'Movimiento: datos capturados (importe, cuentas, categoría). Sus efectos contables están en transaction_entries.';
comment on column public.transactions.amount is 'Importe capturado, siempre positivo. En saldo inicial: efecto con signo sobre la cuenta.';

create table public.transaction_entries (
  id             uuid primary key default gen_random_uuid(),
  household_id   uuid not null references public.households (id),
  transaction_id uuid not null,
  account_id     uuid,
  category_id    uuid,
  owner_id       uuid not null,
  amount         numeric(14, 2) not null check (amount <> 0),
  created_at     timestamptz not null default now(),
  unique (household_id, id),
  foreign key (household_id, transaction_id) references public.transactions (household_id, id),
  foreign key (household_id, account_id) references public.accounts (household_id, id),
  foreign key (household_id, category_id) references public.categories (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  check ((account_id is null) <> (category_id is null))
);
create index transaction_entries_tx_idx on public.transaction_entries (transaction_id);
create index transaction_entries_account_idx on public.transaction_entries (account_id);
create index transaction_entries_owner_idx on public.transaction_entries (household_id, owner_id);
comment on table public.transaction_entries is 'Líneas del libro. Suman 0 por movimiento y por titular. Signo: + aumenta lo que se tiene o gasta.';

create table public.correction_proposals (
  id              uuid primary key default gen_random_uuid(),
  household_id    uuid not null references public.households (id),
  transaction_id  uuid not null,
  base_version    integer not null,
  action          text not null check (action in ('edit', 'void')),
  proposed        jsonb not null default '{}'::jsonb,
  message         text check (message is null or char_length(message) <= 500),
  status          text not null default 'pending' check (status in ('pending', 'accepted', 'rejected', 'cancelled')),
  proposed_by     uuid not null,
  resolved_by     uuid,
  resolved_at     timestamptz,
  resolution_note text check (resolution_note is null or char_length(resolution_note) <= 300),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  version         integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, transaction_id) references public.transactions (household_id, id),
  foreign key (household_id, proposed_by) references public.household_members (household_id, id),
  foreign key (household_id, resolved_by) references public.household_members (household_id, id),
  check ((status = 'pending') = (resolved_at is null))
);
create unique index correction_proposals_pending_uidx on public.correction_proposals (transaction_id) where status = 'pending';
comment on table public.correction_proposals is 'D2: la otra persona propone corregir o anular un movimiento; quien puede editarlo acepta o rechaza.';

-- ---------------------------------------------------------------------
-- 2. Auxiliares
-- ---------------------------------------------------------------------

create function private.today_mx()
returns date
language sql
stable
set search_path = ''
as $$
  select (now() at time zone 'America/Mexico_City')::date;
$$;

-- Saldo "en lenguaje cotidiano" → efecto con signo en la cuenta.
-- Tarjetas y préstamos: lo que debes (positivo) es saldo negativo.
create function private.natural_to_balance(p_kind text, p_amount numeric)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case when p_kind in ('credit_card', 'loan') then -p_amount else p_amount end;
$$;

-- ¿La persona (miembro) puede actuar por este titular? Persona: solo ella.
-- Ahorro común: cualquier integrante activo.
create function private.can_act_for_owner(p_household_id uuid, p_member_id uuid, p_owner_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.economic_owners o
    where o.id = p_owner_id
      and o.household_id = p_household_id
      and (o.kind = 'shared' or (o.kind = 'member' and o.member_id = p_member_id))
  );
$$;

create function private.system_category(p_household_id uuid, p_key text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select c.id into v_id from public.categories c
  where c.household_id = p_household_id and c.system_key = p_key;
  if v_id is null then
    perform private.fail('invalid_category', p_key);
  end if;
  return v_id;
end;
$$;

-- Categorías iniciales de un espacio.
create function private.seed_categories(p_household_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.categories (household_id, name, kind, system_key, is_member_internal)
  values
    (p_household_id, 'Saldo inicial',              'opening_balance', 'opening_balance',  false),
    (p_household_id, 'Ajuste',                     'adjustment',      'adjustment',       false),
    (p_household_id, 'Aportación al ahorro común', 'owner_transfer',  'contribution',     false),
    (p_household_id, 'Retiro del ahorro común',    'owner_transfer',  'withdrawal',       false),
    (p_household_id, 'Apoyo dado',                 'expense',         'support_given',    true),
    (p_household_id, 'Apoyo recibido',             'income',          'support_received', true),
    (p_household_id, 'Intereses y comisiones',     'expense',         'interest_fees',    false)
  on conflict do nothing;

  insert into public.categories (household_id, name, kind)
  select p_household_id, x.name, x.kind
  from (values
    ('Súper y despensa', 'expense'), ('Comida fuera', 'expense'), ('Transporte', 'expense'),
    ('Gasolina', 'expense'), ('Vivienda', 'expense'), ('Servicios', 'expense'),
    ('Teléfono e internet', 'expense'), ('Salud', 'expense'), ('Educación', 'expense'),
    ('Ropa y calzado', 'expense'), ('Entretenimiento', 'expense'), ('Suscripciones', 'expense'),
    ('Regalos', 'expense'), ('Mascotas', 'expense'), ('Cuidado personal', 'expense'),
    ('Hogar', 'expense'), ('Otros gastos', 'expense'),
    ('Sueldo', 'income'), ('Honorarios', 'income'), ('Ventas', 'income'),
    ('Rendimientos', 'income'), ('Reembolsos', 'income'), ('Otros ingresos', 'income')
  ) as x(name, kind)
  where not exists (
    select 1 from public.categories c
    where c.household_id = p_household_id and c.kind = x.kind
      and lower(btrim(c.name)) = lower(x.name) and c.archived_at is null
  );
end;
$$;

create function private.seed_categories_trigger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.seed_categories(new.id);
  return null;
end;
$$;

-- Par de cuentas espejo "A: saldo con B" / "B: saldo con A" (se crea una vez).
create function private.ensure_owner_balance_pair(p_household_id uuid, p_owner_a uuid, p_owner_b uuid)
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a uuid;
  v_b uuid;
  v_name_a text;
  v_name_b text;
begin
  select o.display_name into v_name_a from public.economic_owners o where o.id = p_owner_a and o.household_id = p_household_id;
  select o.display_name into v_name_b from public.economic_owners o where o.id = p_owner_b and o.household_id = p_household_id;
  if v_name_a is null or v_name_b is null then
    perform private.fail('not_found');
  end if;

  insert into public.accounts (household_id, name, kind, owner_id, counterpart_owner_id)
  values (p_household_id, left('Saldo con ' || v_name_b, 60), 'owner_balance', p_owner_a, p_owner_b)
  on conflict (owner_id, counterpart_owner_id) where kind = 'owner_balance' do nothing;
  insert into public.accounts (household_id, name, kind, owner_id, counterpart_owner_id)
  values (p_household_id, left('Saldo con ' || v_name_a, 60), 'owner_balance', p_owner_b, p_owner_a)
  on conflict (owner_id, counterpart_owner_id) where kind = 'owner_balance' do nothing;

  select a.id into v_a from public.accounts a where a.owner_id = p_owner_a and a.counterpart_owner_id = p_owner_b and a.kind = 'owner_balance';
  select a.id into v_b from public.accounts a where a.owner_id = p_owner_b and a.counterpart_owner_id = p_owner_a and a.kind = 'owner_balance';
  return array[v_a, v_b];
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Invariantes del libro (C.6: INV-1, 2, 3, 5)
-- ---------------------------------------------------------------------

create function private.check_transaction(p_transaction_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  if not exists (select 1 from public.transactions t where t.id = p_transaction_id) then
    return;
  end if;

  select count(*) into v_count from public.transaction_entries e where e.transaction_id = p_transaction_id;
  if v_count < 2 then
    perform private.fail('ledger_unbalanced', 'min_entries');
  end if;

  -- INV-1: suma total 0
  if (select sum(e.amount) from public.transaction_entries e where e.transaction_id = p_transaction_id) <> 0 then
    perform private.fail('ledger_unbalanced', 'total');
  end if;

  -- INV-2: suma 0 por titular
  if exists (
    select 1 from public.transaction_entries e
    where e.transaction_id = p_transaction_id
    group by e.owner_id having sum(e.amount) <> 0
  ) then
    perform private.fail('ledger_unbalanced', 'owner');
  end if;

  -- INV-5: la línea de una cuenta lleva el titular de la cuenta
  if exists (
    select 1 from public.transaction_entries e
    join public.accounts a on a.id = e.account_id
    where e.transaction_id = p_transaction_id and e.owner_id <> a.owner_id
  ) then
    perform private.fail('ledger_unbalanced', 'account_owner');
  end if;

  -- INV-3: las cuentas espejo de cada par suman 0
  if exists (
    select 1 from public.transaction_entries e
    join public.accounts a on a.id = e.account_id and a.kind = 'owner_balance'
    where e.transaction_id = p_transaction_id
    group by least(a.owner_id, a.counterpart_owner_id), greatest(a.owner_id, a.counterpart_owner_id)
    having sum(e.amount) <> 0
  ) then
    perform private.fail('ledger_unbalanced', 'mirror');
  end if;

  -- Los traspasos de patrimonio solo existen entre 2 o más titulares
  if exists (
    select 1 from public.transaction_entries e
    join public.categories c on c.id = e.category_id
    where e.transaction_id = p_transaction_id and c.kind = 'owner_transfer'
  ) and (
    select count(distinct e.owner_id) from public.transaction_entries e where e.transaction_id = p_transaction_id
  ) < 2 then
    perform private.fail('ledger_unbalanced', 'owner_transfer');
  end if;
end;
$$;

create function private.check_transaction_trigger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'transactions' then
    perform private.check_transaction(new.id);
  elsif tg_op = 'DELETE' then
    perform private.check_transaction(old.transaction_id);
  else
    perform private.check_transaction(new.transaction_id);
  end if;
  return null;
end;
$$;

-- Revisión completa de un espacio (pruebas y verificación de respaldos).
create function private.check_ledger_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'INV-1', t.id::text from public.transactions t
  join public.transaction_entries e on e.transaction_id = t.id
  where t.household_id = p_household_id
  group by t.id having sum(e.amount) <> 0 or count(*) < 2
  union all
  select 'INV-2', e.transaction_id::text || ':' || e.owner_id::text from public.transaction_entries e
  where e.household_id = p_household_id
  group by e.transaction_id, e.owner_id having sum(e.amount) <> 0
  union all
  select 'INV-3', a.id::text from public.accounts a
  join public.accounts m on m.owner_id = a.counterpart_owner_id and m.counterpart_owner_id = a.owner_id and m.kind = 'owner_balance'
  where a.household_id = p_household_id and a.kind = 'owner_balance' and a.owner_id < a.counterpart_owner_id
    and (
      coalesce((select sum(e.amount) from public.transaction_entries e join public.transactions t on t.id = e.transaction_id
                where e.account_id = a.id and t.status = 'posted'), 0)
    + coalesce((select sum(e.amount) from public.transaction_entries e join public.transactions t on t.id = e.transaction_id
                where e.account_id = m.id and t.status = 'posted'), 0)
    ) <> 0
  union all
  select 'INV-5', e.id::text from public.transaction_entries e
  join public.accounts a on a.id = e.account_id
  where e.household_id = p_household_id and e.owner_id <> a.owner_id
  union all
  select 'INV-6', e.id::text from public.transaction_entries e
  join public.transactions t on t.id = e.transaction_id
  where e.household_id = p_household_id and t.household_id <> e.household_id
  union all
  select 'TX-sin-lineas', t.id::text from public.transactions t
  where t.household_id = p_household_id
    and not exists (select 1 from public.transaction_entries e where e.transaction_id = t.id);
$$;

-- ---------------------------------------------------------------------
-- 4. Captura: validación y escritura de líneas
-- ---------------------------------------------------------------------

-- Tipo de captura a partir del tipo guardado (para editar).
create function private.kind_of_type(p_type text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_type
    when 'opening_balance'    then 'opening'
    when 'income'             then 'income'
    when 'expense'            then 'expense'
    when 'transfer'           then 'transfer'
    when 'card_payment'       then 'transfer'
    when 'loan_payment'       then 'transfer'
    when 'owner_contribution' then 'contribution'
    when 'owner_withdrawal'   then 'withdrawal'
    when 'member_support'     then 'support'
    when 'loan_given'         then 'loan'
    when 'paid_on_behalf'     then 'loan'
    when 'settlement'         then 'repayment'
    else null
  end;
$$;

-- Valida una captura y devuelve el tipo de movimiento resultante.
-- p_prev: el movimiento antes de editar (null al crear): permite conservar
-- una cuenta o categoría archivada si no cambia.
-- p_check_actor: false solo para validar una propuesta de corrección.
create function private.prepare_capture(
  p_me public.household_members,
  p_kind text,
  p_amount numeric,
  p_date date,
  p_account_id uuid,
  p_to_account_id uuid,
  p_category_id uuid,
  p_prev public.transactions,
  p_check_actor boolean
)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_hh uuid := p_me.household_id;
  a public.accounts;
  b public.accounts;
  oa public.economic_owners;
  ob public.economic_owners;
  c public.categories;
  v_money constant text[] := array['cash', 'checking', 'savings'];
  v_can_a boolean;
  v_can_b boolean;
begin
  if p_kind is null or p_kind not in ('opening', 'income', 'expense', 'transfer', 'contribution', 'withdrawal', 'support', 'loan', 'repayment') then
    perform private.fail('invalid_input', 'kind');
  end if;

  -- Importe
  if p_amount is null or p_amount <> round(p_amount, 2) or abs(p_amount) > 999999999999.99 then
    perform private.fail('invalid_input', 'amount');
  end if;
  if p_kind = 'opening' then
    if p_amount = 0 then perform private.fail('invalid_input', 'amount'); end if;
  elsif p_amount <= 0 then
    perform private.fail('invalid_input', 'amount');
  end if;

  -- Fecha
  if p_date is null or p_date < date '2000-01-01' or p_date > private.today_mx() + 366 then
    perform private.fail('invalid_input', 'operation_date');
  end if;

  -- Cuenta principal (siempre del mismo espacio)
  select * into a from public.accounts x where x.id = p_account_id and x.household_id = v_hh;
  if not found then perform private.fail('not_found'); end if;
  if a.kind = 'owner_balance' then perform private.fail('invalid_account', 'system'); end if;
  if a.archived_at is not null and (p_prev.id is null or p_prev.account_id is distinct from a.id) then
    perform private.fail('account_archived');
  end if;
  select * into oa from public.economic_owners o where o.id = a.owner_id;
  v_can_a := not p_check_actor or private.can_act_for_owner(v_hh, p_me.id, oa.id);

  -- Cuenta destino
  if p_to_account_id is not null then
    select * into b from public.accounts x where x.id = p_to_account_id and x.household_id = v_hh;
    if not found then perform private.fail('not_found'); end if;
    if b.kind = 'owner_balance' then perform private.fail('invalid_account', 'system'); end if;
    if b.archived_at is not null and (p_prev.id is null or p_prev.to_account_id is distinct from b.id) then
      perform private.fail('account_archived');
    end if;
    if b.id = a.id then perform private.fail('invalid_input', 'same_account'); end if;
    select * into ob from public.economic_owners o where o.id = b.owner_id;
    v_can_b := not p_check_actor or private.can_act_for_owner(v_hh, p_me.id, ob.id);
  end if;

  -- Categoría
  if p_category_id is not null then
    select * into c from public.categories x where x.id = p_category_id and x.household_id = v_hh;
    if not found then perform private.fail('not_found'); end if;
    if c.archived_at is not null and (p_prev.id is null or p_prev.category_id is distinct from c.id) then
      perform private.fail('invalid_category', 'archived');
    end if;
  end if;

  -- Qué datos usa cada tipo de captura
  if p_kind in ('opening', 'income', 'expense') and p_to_account_id is not null then
    perform private.fail('invalid_input', 'to_account_id');
  end if;
  if p_kind not in ('opening', 'income', 'expense') and p_to_account_id is null then
    perform private.fail('invalid_input', 'to_account_id');
  end if;
  if p_kind in ('income', 'expense') and p_category_id is null then
    perform private.fail('invalid_category', 'required');
  end if;
  if p_kind not in ('income', 'expense') and p_category_id is not null then
    perform private.fail('invalid_input', 'category_id');
  end if;

  case p_kind
  when 'opening' then
    if not v_can_a then perform private.fail('forbidden'); end if;
    return 'opening_balance';

  when 'income' then
    if a.kind <> all (v_money) then perform private.fail('invalid_account', 'kind'); end if;
    if c.kind <> 'income' or c.is_member_internal then perform private.fail('invalid_category'); end if;
    if not v_can_a then perform private.fail('forbidden'); end if;
    return 'income';

  when 'expense' then
    if a.kind <> all (v_money || array['credit_card']) then perform private.fail('invalid_account', 'kind'); end if;
    if c.kind <> 'expense' or c.is_member_internal then perform private.fail('invalid_category'); end if;
    if not v_can_a then perform private.fail('forbidden'); end if;
    return 'expense';

  when 'transfer' then
    -- Entre cuentas del MISMO titular (débito→efectivo, pago de tarjeta, etc.)
    if a.owner_id <> b.owner_id then perform private.fail('invalid_account', 'different_owner'); end if;
    if not v_can_a then perform private.fail('forbidden'); end if;
    return case b.kind when 'credit_card' then 'card_payment' when 'loan' then 'loan_payment' else 'transfer' end;

  when 'contribution' then
    if oa.kind <> 'member' or ob.kind <> 'shared' then perform private.fail('invalid_account', 'owners'); end if;
    if a.kind <> all (v_money) or b.kind <> all (v_money) then perform private.fail('invalid_account', 'kind'); end if;
    if not v_can_a then perform private.fail('forbidden'); end if;
    return 'owner_contribution';

  when 'withdrawal' then
    if oa.kind <> 'shared' or ob.kind <> 'member' then perform private.fail('invalid_account', 'owners'); end if;
    if a.kind <> all (v_money) or b.kind <> all (v_money) then perform private.fail('invalid_account', 'kind'); end if;
    if not v_can_b then perform private.fail('forbidden'); end if;
    return 'owner_withdrawal';

  when 'support' then
    if oa.kind <> 'member' or ob.kind <> 'member' or oa.id = ob.id then perform private.fail('invalid_account', 'owners'); end if;
    if a.kind <> all (v_money || array['credit_card']) or b.kind <> all (v_money) then perform private.fail('invalid_account', 'kind'); end if;
    if not (v_can_a or v_can_b) then perform private.fail('forbidden'); end if;
    return 'member_support';

  when 'loan' then
    if oa.kind <> 'member' or ob.kind <> 'member' or oa.id = ob.id then perform private.fail('invalid_account', 'owners'); end if;
    if a.kind <> all (v_money || array['credit_card']) then perform private.fail('invalid_account', 'kind'); end if;
    if not (v_can_a or v_can_b) then perform private.fail('forbidden'); end if;
    if b.kind = any (v_money) then return 'loan_given'; end if;
    if b.kind in ('credit_card', 'loan') then return 'paid_on_behalf'; end if;
    perform private.fail('invalid_account', 'kind');

  when 'repayment' then
    if oa.kind <> 'member' or ob.kind <> 'member' or oa.id = ob.id then perform private.fail('invalid_account', 'owners'); end if;
    if a.kind <> all (v_money || array['credit_card']) or b.kind <> all (v_money || array['credit_card', 'loan']) then
      perform private.fail('invalid_account', 'kind');
    end if;
    if not (v_can_a or v_can_b) then perform private.fail('forbidden'); end if;
    return 'settlement';
  end case;

  perform private.fail('invalid_input', 'kind');
end;
$$;

-- Escribe (o reescribe) las líneas de un movimiento a partir de sus datos.
create function private.write_entries(p_transaction_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  t public.transactions;
  a public.accounts;
  b public.accounts;
  v_cat uuid;
  v_cat2 uuid;
  v_pair uuid[];
begin
  select * into t from public.transactions x where x.id = p_transaction_id;
  delete from public.transaction_entries e where e.transaction_id = p_transaction_id;

  select * into a from public.accounts x where x.id = t.account_id;
  if t.to_account_id is not null then
    select * into b from public.accounts x where x.id = t.to_account_id;
  end if;

  case t.type
  when 'opening_balance' then
    v_cat := private.system_category(t.household_id, 'opening_balance');
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,  a.owner_id,  t.amount),
      (t.household_id, t.id, null, v_cat, a.owner_id, -t.amount);

  when 'income' then
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,          a.owner_id,  t.amount),
      (t.household_id, t.id, null, t.category_id, a.owner_id, -t.amount);

  when 'expense' then
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,          a.owner_id, -t.amount),
      (t.household_id, t.id, null, t.category_id, a.owner_id,  t.amount);

  when 'transfer', 'card_payment', 'loan_payment' then
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null, a.owner_id, -t.amount),
      (t.household_id, t.id, b.id, null, b.owner_id,  t.amount);

  when 'owner_contribution', 'owner_withdrawal' then
    v_cat := private.system_category(t.household_id, case t.type when 'owner_contribution' then 'contribution' else 'withdrawal' end);
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,  a.owner_id, -t.amount),
      (t.household_id, t.id, null, v_cat, a.owner_id,  t.amount),
      (t.household_id, t.id, null, v_cat, b.owner_id, -t.amount),
      (t.household_id, t.id, b.id, null,  b.owner_id,  t.amount);

  when 'member_support' then
    -- D22: gasto de quien da, ingreso de quien recibe.
    v_cat  := private.system_category(t.household_id, 'support_given');
    v_cat2 := private.system_category(t.household_id, 'support_received');
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,   a.owner_id, -t.amount),
      (t.household_id, t.id, null, v_cat,  a.owner_id,  t.amount),
      (t.household_id, t.id, null, v_cat2, b.owner_id, -t.amount),
      (t.household_id, t.id, b.id, null,   b.owner_id,  t.amount);

  when 'loan_given', 'paid_on_behalf', 'settlement' then
    -- Quien da el dinero aumenta lo que le deben (o baja lo que debe).
    v_pair := private.ensure_owner_balance_pair(t.household_id, a.owner_id, b.owner_id);
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id,      null, a.owner_id, -t.amount),
      (t.household_id, t.id, v_pair[1], null, a.owner_id,  t.amount),
      (t.household_id, t.id, v_pair[2], null, b.owner_id, -t.amount),
      (t.household_id, t.id, b.id,      null, b.owner_id,  t.amount);

  else
    perform private.fail('invalid_input', 'type');
  end case;

  perform private.check_transaction(p_transaction_id);
end;
$$;

-- D2: puede editar o anular quien registró, la persona titular involucrada,
-- o cualquiera si el movimiento solo toca el ahorro común.
create function private.can_edit_transaction(p_member_id uuid, p_tx public.transactions)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_tx.recorded_by = p_member_id
      or exists (
           select 1 from public.transaction_entries e
           join public.economic_owners o on o.id = e.owner_id
           where e.transaction_id = p_tx.id and o.kind = 'member' and o.member_id = p_member_id)
      or not exists (
           select 1 from public.transaction_entries e
           join public.economic_owners o on o.id = e.owner_id
           where e.transaction_id = p_tx.id and o.kind = 'member');
$$;

-- Aplica una edición (D10). Devuelve la nueva versión.
create function private.apply_edit(
  p_me public.household_members,
  p_transaction_id uuid,
  p_expected_version integer,
  p_operation_date date,
  p_amount numeric,
  p_account_id uuid,
  p_to_account_id uuid,
  p_category_id uuid,
  p_description text,
  p_notes text
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tx public.transactions;
  v_kind text;
  v_type text;
  v_amount numeric := p_amount;
  v_account_kind text;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
begin
  select * into v_tx from public.transactions t
  where t.id = p_transaction_id and t.household_id = p_me.household_id
  for update;
  if not found then perform private.fail('not_found'); end if;
  if v_tx.status <> 'posted' then perform private.fail('transaction_void'); end if;
  if v_tx.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_tx.version)::text);
  end if;
  if not private.can_edit_transaction(p_me.id, v_tx) then
    perform private.fail('forbidden');
  end if;
  if char_length(v_desc) > 120 or char_length(v_notes) > 1000 then
    perform private.fail('invalid_input', 'text');
  end if;

  v_kind := private.kind_of_type(v_tx.type);
  if v_kind is null then perform private.fail('invalid_input', 'type'); end if;

  if v_kind = 'opening' then
    -- El saldo inicial pertenece a su cuenta: no se mueve a otra.
    if p_account_id is distinct from v_tx.account_id then
      perform private.fail('invalid_input', 'account_id');
    end if;
    select a.kind into v_account_kind from public.accounts a where a.id = v_tx.account_id;
    v_amount := private.natural_to_balance(v_account_kind, p_amount);
  end if;

  v_type := private.prepare_capture(p_me, v_kind, v_amount, p_operation_date, p_account_id,
                                    p_to_account_id, p_category_id, v_tx, true);

  update public.transactions
  set type = v_type, operation_date = p_operation_date, amount = v_amount,
      account_id = p_account_id, to_account_id = p_to_account_id, category_id = p_category_id,
      description = v_desc, notes = v_notes, updated_by = p_me.id, version = version + 1
  where id = p_transaction_id;

  perform private.write_entries(p_transaction_id);
  return v_tx.version + 1;
end;
$$;

create function private.apply_void(
  p_me public.household_members,
  p_transaction_id uuid,
  p_expected_version integer,
  p_reason text
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tx public.transactions;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  select * into v_tx from public.transactions t
  where t.id = p_transaction_id and t.household_id = p_me.household_id
  for update;
  if not found then perform private.fail('not_found'); end if;
  if v_tx.status <> 'posted' then perform private.fail('transaction_void'); end if;
  if v_tx.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_tx.version)::text);
  end if;
  if not private.can_edit_transaction(p_me.id, v_tx) then
    perform private.fail('forbidden');
  end if;
  if char_length(v_reason) > 200 then perform private.fail('invalid_input', 'reason'); end if;

  update public.transactions
  set status = 'void', void_reason = v_reason, voided_by = p_me.id, voided_at = now(),
      updated_by = p_me.id, version = version + 1
  where id = p_transaction_id;

  -- Una propuesta pendiente sobre un movimiento anulado ya no aplica.
  update public.correction_proposals
  set status = 'cancelled', resolved_by = p_me.id, resolved_at = now(),
      resolution_note = 'Movimiento anulado', version = version + 1
  where transaction_id = p_transaction_id and status = 'pending';

  return v_tx.version + 1;
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Triggers
-- ---------------------------------------------------------------------

create trigger seed_categories after insert on public.households
  for each row execute function private.seed_categories_trigger();

create constraint trigger check_ledger
  after insert or update or delete on public.transaction_entries
  deferrable initially deferred
  for each row execute function private.check_transaction_trigger();

create constraint trigger check_ledger
  after insert or update on public.transactions
  deferrable initially deferred
  for each row execute function private.check_transaction_trigger();

create trigger set_updated_at before update on public.categories           for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.counterparties       for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.accounts             for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.transactions         for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.correction_proposals for each row execute function private.set_updated_at();

create trigger audit after insert or update or delete on public.categories           for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.counterparties       for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.accounts             for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.transactions         for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.transaction_entries  for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.correction_proposals for each row execute function private.audit_row();

-- Las líneas no se anuncian una por una: basta el aviso del movimiento.
create trigger broadcast after insert or update or delete on public.categories           for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.counterparties       for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.accounts             for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.transactions         for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.correction_proposals for each row execute function private.broadcast_change();

-- ---------------------------------------------------------------------
-- 6. Vistas y consultas (solo lectura; respetan RLS: security_invoker)
-- ---------------------------------------------------------------------

create view public.account_balances
with (security_invoker = true)
as
select a.id as account_id,
       a.household_id,
       coalesce(sum(e.amount) filter (where t.status = 'posted'), 0)::numeric(14, 2) as balance
from public.accounts a
left join public.transaction_entries e on e.account_id = a.id
left join public.transactions t on t.id = e.transaction_id
group by a.id, a.household_id;
comment on view public.account_balances is 'Saldo de cada cuenta = suma de sus líneas de movimientos vigentes.';

create view public.owner_totals
with (security_invoker = true)
as
select o.id as owner_id,
       o.household_id,
       coalesce(sum(b.balance) filter (where a.is_liquid), 0)::numeric(14, 2)                                        as liquid,
       coalesce(sum(b.balance) filter (where a.kind = 'savings' and not a.is_liquid), 0)::numeric(14, 2)               as savings,
       coalesce(sum(b.balance) filter (where a.kind in ('credit_card', 'loan')), 0)::numeric(14, 2)                     as debts,
       coalesce(sum(b.balance) filter (where a.kind in ('owner_balance', 'external_balance') and b.balance > 0), 0)::numeric(14, 2) as receivable,
       coalesce(sum(b.balance) filter (where a.kind in ('owner_balance', 'external_balance') and b.balance < 0), 0)::numeric(14, 2) as payable,
       coalesce(sum(b.balance), 0)::numeric(14, 2)                                                                     as net_worth
from public.economic_owners o
left join public.accounts a on a.owner_id = o.id
left join public.account_balances b on b.account_id = a.id
group by o.id, o.household_id;
comment on view public.owner_totals is 'Resumen por titular: disponible líquido, ahorro, deudas, te deben, debes y patrimonio.';

-- Historial mensual del ahorro común (D3a): saldo al cierre de cada mes,
-- aportaciones y retiros por persona, ingresos y gastos del ahorro común.
create function public.shared_savings_history(p_household_id uuid, p_months integer default 12)
returns table (
  month_start     date,
  closing_balance numeric,
  contributions   jsonb,
  withdrawals     jsonb,
  income          numeric,
  expenses        numeric
)
language sql
stable
security invoker
set search_path = ''
as $$
  with months as (
    select (date_trunc('month', (now() at time zone 'America/Mexico_City'))::date - make_interval(months => g))::date as m
    from generate_series(0, greatest(1, least(coalesce(p_months, 12), 60)) - 1) as g
  ),
  shared_accounts as (
    select a.id from public.accounts a
    join public.economic_owners o on o.id = a.owner_id
    where a.household_id = p_household_id and o.kind = 'shared' and a.kind in ('cash', 'checking', 'savings')
  ),
  shared_entries as (
    select e.amount, t.operation_date
    from public.transaction_entries e
    join public.transactions t on t.id = e.transaction_id
    where e.household_id = p_household_id and t.status = 'posted'
      and e.account_id in (select id from shared_accounts)
  ),
  moves as (
    select t.type, t.amount, date_trunc('month', t.operation_date)::date as m,
           fa.owner_id as from_owner, ta.owner_id as to_owner, t.account_id
    from public.transactions t
    join public.accounts fa on fa.id = t.account_id
    left join public.accounts ta on ta.id = t.to_account_id
    where t.household_id = p_household_id and t.status = 'posted'
  )
  select
    m.m,
    coalesce((select sum(s.amount) from shared_entries s where s.operation_date < (m.m + interval '1 month')::date), 0)::numeric(14, 2),
    coalesce((select jsonb_object_agg(x.owner_id, x.total) from (
               select v.from_owner as owner_id, sum(v.amount)::numeric(14, 2) as total from moves v
               where v.m = m.m and v.type = 'owner_contribution' group by v.from_owner) x), '{}'::jsonb),
    coalesce((select jsonb_object_agg(x.owner_id, x.total) from (
               select v.to_owner as owner_id, sum(v.amount)::numeric(14, 2) as total from moves v
               where v.m = m.m and v.type = 'owner_withdrawal' group by v.to_owner) x), '{}'::jsonb),
    coalesce((select sum(v.amount) from moves v
              where v.m = m.m and v.type = 'income' and v.account_id in (select id from shared_accounts)), 0)::numeric(14, 2),
    coalesce((select sum(v.amount) from moves v
              where v.m = m.m and v.type = 'expense' and v.account_id in (select id from shared_accounts)), 0)::numeric(14, 2)
  from months m
  order by m.m;
$$;

-- ---------------------------------------------------------------------
-- 7. RPC: cuentas
-- ---------------------------------------------------------------------

-- Crea una cuenta con su saldo inicial (en lenguaje cotidiano: en tarjetas
-- y préstamos, lo que debes; en "me deben", lo que te deben).
create function public.create_account(
  p_request_id uuid,
  p_household_id uuid,
  p_owner_id uuid,
  p_kind text,
  p_name text,
  p_opening_balance numeric default 0,
  p_opening_date date default null,
  p_is_liquid boolean default null,
  p_institution text default null,
  p_last4 text default null,
  p_counterparty_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_owner public.economic_owners;
  v_name text := btrim(coalesce(p_name, ''));
  v_institution text := nullif(btrim(coalesce(p_institution, '')), '');
  v_last4 text := nullif(btrim(coalesce(p_last4, '')), '');
  v_date date := coalesce(p_opening_date, private.today_mx());
  v_liquid boolean;
  v_account uuid;
  v_tx uuid;
  v_balance numeric;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_account', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'kind', p_kind, 'name', v_name,
    'opening_balance', p_opening_balance, 'opening_date', p_opening_date, 'is_liquid', p_is_liquid,
    'institution', v_institution, 'last4', v_last4, 'counterparty_id', p_counterparty_id), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if p_kind is null or p_kind not in ('cash', 'checking', 'savings', 'credit_card', 'loan', 'external_balance') then
    perform private.fail('invalid_input', 'kind');
  end if;
  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if char_length(v_institution) > 60 then perform private.fail('invalid_input', 'institution'); end if;
  if v_last4 is not null and v_last4 !~ '^[0-9]{4}$' then perform private.fail('invalid_input', 'last4'); end if;

  select * into v_owner from public.economic_owners o where o.id = p_owner_id and o.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  if v_owner.kind not in ('member', 'shared') or v_owner.status <> 'active' then
    perform private.fail('invalid_input', 'owner');
  end if;
  if not private.can_act_for_owner(p_household_id, v_me.id, v_owner.id) then
    perform private.fail('forbidden');
  end if;

  if p_kind = 'external_balance' then
    if p_counterparty_id is null or not exists (
      select 1 from public.counterparties c
      where c.id = p_counterparty_id and c.household_id = p_household_id and c.archived_at is null) then
      perform private.fail('invalid_input', 'counterparty_id');
    end if;
  elsif p_counterparty_id is not null then
    perform private.fail('invalid_input', 'counterparty_id');
  end if;

  if exists (
    select 1 from public.accounts a
    where a.household_id = p_household_id and a.owner_id = p_owner_id and a.archived_at is null
      and lower(btrim(a.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  v_liquid := case
    when p_kind in ('cash', 'checking') then true
    when p_kind = 'savings' then coalesce(p_is_liquid, false)
    else false
  end;

  insert into public.accounts (household_id, name, kind, owner_id, is_liquid, counterparty_id, institution, last4, created_by)
  values (p_household_id, v_name, p_kind, p_owner_id, v_liquid, p_counterparty_id, v_institution, v_last4, v_me.id)
  returning id into v_account;

  if coalesce(p_opening_balance, 0) <> 0 then
    v_balance := private.natural_to_balance(p_kind, p_opening_balance);
    perform private.prepare_capture(v_me, 'opening', v_balance, v_date, v_account, null, null, null, true);
    insert into public.transactions (household_id, type, operation_date, amount, account_id, description,
                                     recorded_by, updated_by, request_id)
    values (p_household_id, 'opening_balance', v_date, v_balance, v_account, 'Saldo inicial',
            v_me.id, v_me.id, p_request_id)
    returning id into v_tx;
    perform private.write_entries(v_tx);
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object('account_id', v_account, 'opening_transaction_id', v_tx));
end;
$$;

create function public.update_account(
  p_request_id uuid,
  p_account_id uuid,
  p_expected_version integer,
  p_name text,
  p_is_liquid boolean default null,
  p_institution text default null,
  p_last4 text default null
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
  v_acc public.accounts;
  v_name text := btrim(coalesce(p_name, ''));
  v_institution text := nullif(btrim(coalesce(p_institution, '')), '');
  v_last4 text := nullif(btrim(coalesce(p_last4, '')), '');
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'update_account', jsonb_build_object(
    'account_id', p_account_id, 'expected_version', p_expected_version, 'name', v_name,
    'is_liquid', p_is_liquid, 'institution', v_institution, 'last4', v_last4), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_acc from public.accounts a where a.id = p_account_id for update;
  if v_acc.kind = 'owner_balance' then perform private.fail('forbidden'); end if;
  if not private.can_act_for_owner(v_household, v_me.id, v_acc.owner_id) then perform private.fail('forbidden'); end if;
  if v_acc.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_acc.version)::text);
  end if;
  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if char_length(v_institution) > 60 then perform private.fail('invalid_input', 'institution'); end if;
  if v_last4 is not null and v_last4 !~ '^[0-9]{4}$' then perform private.fail('invalid_input', 'last4'); end if;
  if exists (
    select 1 from public.accounts a
    where a.household_id = v_household and a.owner_id = v_acc.owner_id and a.archived_at is null
      and a.id <> v_acc.id and lower(btrim(a.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  update public.accounts
  set name = v_name,
      is_liquid = case when v_acc.kind = 'savings' then coalesce(p_is_liquid, v_acc.is_liquid) else v_acc.is_liquid end,
      institution = v_institution, last4 = v_last4, version = version + 1
  where id = p_account_id;

  return private.idem_finish(p_request_id, jsonb_build_object('account_id', p_account_id, 'version', v_acc.version + 1));
end;
$$;

-- Archivar (ocultar) una cuenta con saldo 0, o reactivarla.
create function public.set_account_archived(p_request_id uuid, p_account_id uuid, p_expected_version integer, p_archived boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_acc public.accounts;
  v_balance numeric;
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'set_account_archived', jsonb_build_object(
    'account_id', p_account_id, 'expected_version', p_expected_version, 'archived', p_archived), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_acc from public.accounts a where a.id = p_account_id for update;
  if v_acc.kind = 'owner_balance' then perform private.fail('forbidden'); end if;
  if not private.can_act_for_owner(v_household, v_me.id, v_acc.owner_id) then perform private.fail('forbidden'); end if;
  if v_acc.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_acc.version)::text);
  end if;
  if p_archived is null then perform private.fail('invalid_input', 'archived'); end if;

  if p_archived then
    select b.balance into v_balance from public.account_balances b where b.account_id = p_account_id;
    if coalesce(v_balance, 0) <> 0 then perform private.fail('account_not_empty'); end if;
  elsif exists (
    select 1 from public.accounts a
    where a.household_id = v_household and a.owner_id = v_acc.owner_id and a.archived_at is null
      and a.id <> v_acc.id and lower(btrim(a.name)) = lower(btrim(v_acc.name))) then
    perform private.fail('duplicate_name');
  end if;

  update public.accounts
  set archived_at = case when p_archived then coalesce(archived_at, now()) else null end, version = version + 1
  where id = p_account_id;

  return private.idem_finish(p_request_id, jsonb_build_object('account_id', p_account_id, 'version', v_acc.version + 1));
end;
$$;

-- ---------------------------------------------------------------------
-- 8. RPC: categorías y contrapartes
-- ---------------------------------------------------------------------

create function public.create_category(p_request_id uuid, p_household_id uuid, p_kind text, p_name text,
                                       p_icon text default null, p_color text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_name text := btrim(coalesce(p_name, ''));
  v_id uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_category', jsonb_build_object(
    'household_id', p_household_id, 'kind', p_kind, 'name', v_name, 'icon', p_icon, 'color', p_color), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if p_kind is null or p_kind not in ('income', 'expense') then perform private.fail('invalid_input', 'kind'); end if;
  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if p_icon is not null and char_length(p_icon) > 40 then perform private.fail('invalid_input', 'icon'); end if;
  if p_color is not null and p_color !~ '^#[0-9a-fA-F]{6}$' then perform private.fail('invalid_input', 'color'); end if;
  if exists (select 1 from public.categories c where c.household_id = p_household_id and c.kind = p_kind
             and c.archived_at is null and lower(btrim(c.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  insert into public.categories (household_id, name, kind, icon, color)
  values (p_household_id, v_name, p_kind, p_icon, p_color)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

-- Renombrar, cambiar icono/color o archivar. Las de sistema no se tocan.
create function public.update_category(p_request_id uuid, p_category_id uuid, p_expected_version integer,
                                       p_name text, p_icon text default null, p_color text default null,
                                       p_archived boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_cat public.categories;
  v_name text := btrim(coalesce(p_name, ''));
begin
  perform private.require_uid();
  select c.household_id into v_household from public.categories c where c.id = p_category_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'update_category', jsonb_build_object(
    'category_id', p_category_id, 'expected_version', p_expected_version, 'name', v_name,
    'icon', p_icon, 'color', p_color, 'archived', p_archived), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_cat from public.categories c where c.id = p_category_id for update;
  if v_cat.system_key is not null then perform private.fail('forbidden'); end if;
  if v_cat.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_cat.version)::text);
  end if;
  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if p_icon is not null and char_length(p_icon) > 40 then perform private.fail('invalid_input', 'icon'); end if;
  if p_color is not null and p_color !~ '^#[0-9a-fA-F]{6}$' then perform private.fail('invalid_input', 'color'); end if;
  if not coalesce(p_archived, false) and exists (
    select 1 from public.categories c where c.household_id = v_household and c.kind = v_cat.kind
      and c.archived_at is null and c.id <> v_cat.id and lower(btrim(c.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  update public.categories
  set name = v_name, icon = p_icon, color = p_color,
      archived_at = case when coalesce(p_archived, false) then coalesce(archived_at, now()) else null end,
      version = version + 1
  where id = p_category_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', p_category_id, 'version', v_cat.version + 1));
end;
$$;

create function public.create_counterparty(p_request_id uuid, p_household_id uuid, p_name text, p_kind text,
                                           p_notes text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_name text := btrim(coalesce(p_name, ''));
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_id uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_counterparty', jsonb_build_object(
    'household_id', p_household_id, 'name', v_name, 'kind', p_kind, 'notes', v_notes), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if p_kind is null or p_kind not in ('person', 'institution') then perform private.fail('invalid_input', 'kind'); end if;
  if char_length(v_name) not between 1 and 80 then perform private.fail('invalid_input', 'name'); end if;
  if char_length(v_notes) > 500 then perform private.fail('invalid_input', 'notes'); end if;
  if exists (select 1 from public.counterparties c where c.household_id = p_household_id
             and c.archived_at is null and lower(btrim(c.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  insert into public.counterparties (household_id, name, kind, notes)
  values (p_household_id, v_name, p_kind, v_notes)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

-- ---------------------------------------------------------------------
-- 9. RPC: movimientos
-- ---------------------------------------------------------------------

-- Captura un movimiento. p_kind:
--   income       ingreso a una cuenta propia (categoría de ingreso)
--   expense      gasto desde una cuenta o tarjeta propia (categoría de gasto)
--   transfer     entre cuentas del mismo titular (incluye pago de tarjeta o préstamo)
--   contribution aportación de una persona al ahorro común
--   withdrawal   retiro del ahorro común hacia una persona
--   support      apoyo sin devolución entre integrantes (D22)
--   loan         préstamo a la otra persona, o pago de una deuda suya
--   repayment    pago de lo que se le debía a la otra persona
create function public.record_transaction(
  p_request_id uuid,
  p_household_id uuid,
  p_kind text,
  p_operation_date date,
  p_amount numeric,
  p_account_id uuid,
  p_to_account_id uuid default null,
  p_category_id uuid default null,
  p_description text default null,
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
  v_type text;
  v_id uuid;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'record_transaction', jsonb_build_object(
    'household_id', p_household_id, 'kind', p_kind, 'operation_date', p_operation_date, 'amount', p_amount,
    'account_id', p_account_id, 'to_account_id', p_to_account_id, 'category_id', p_category_id,
    'description', v_desc, 'notes', v_notes), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if p_kind = 'opening' then perform private.fail('invalid_input', 'kind'); end if;
  if char_length(v_desc) > 120 or char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'text'); end if;

  v_type := private.prepare_capture(v_me, p_kind, p_amount, p_operation_date, p_account_id,
                                    p_to_account_id, p_category_id, null, true);

  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                   category_id, description, notes, recorded_by, updated_by, request_id)
  values (p_household_id, v_type, p_operation_date, p_amount, p_account_id, p_to_account_id,
          p_category_id, v_desc, v_notes, v_me.id, v_me.id, p_request_id)
  returning id into v_id;

  perform private.write_entries(v_id);
  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'type', v_type, 'version', 1));
end;
$$;

-- Edita un movimiento (D10, D2). Mismo tipo de captura; versión esperada.
-- En saldos iniciales, p_amount va en lenguaje cotidiano (como en create_account).
create function public.update_transaction(
  p_request_id uuid,
  p_transaction_id uuid,
  p_expected_version integer,
  p_operation_date date,
  p_amount numeric,
  p_account_id uuid,
  p_to_account_id uuid default null,
  p_category_id uuid default null,
  p_description text default null,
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
  v_version integer;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.transactions t where t.id = p_transaction_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'update_transaction', jsonb_build_object(
    'transaction_id', p_transaction_id, 'expected_version', p_expected_version,
    'operation_date', p_operation_date, 'amount', p_amount, 'account_id', p_account_id,
    'to_account_id', p_to_account_id, 'category_id', p_category_id,
    'description', p_description, 'notes', p_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  v_version := private.apply_edit(v_me, p_transaction_id, p_expected_version, p_operation_date, p_amount,
                                  p_account_id, p_to_account_id, p_category_id, p_description, p_notes);

  return private.idem_finish(p_request_id, jsonb_build_object('id', p_transaction_id, 'version', v_version));
end;
$$;

-- Anula un movimiento (también es el "Deshacer" de la captura).
create function public.void_transaction(p_request_id uuid, p_transaction_id uuid, p_expected_version integer,
                                        p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_version integer;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.transactions t where t.id = p_transaction_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'void_transaction', jsonb_build_object(
    'transaction_id', p_transaction_id, 'expected_version', p_expected_version, 'reason', p_reason), v_household);
  if v_replay is not null then return v_replay; end if;

  v_version := private.apply_void(v_me, p_transaction_id, p_expected_version, p_reason);
  return private.idem_finish(p_request_id, jsonb_build_object('id', p_transaction_id, 'version', v_version));
end;
$$;

-- ---------------------------------------------------------------------
-- 10. RPC: propuestas de corrección (D2)
-- ---------------------------------------------------------------------

create function public.propose_correction(
  p_request_id uuid,
  p_transaction_id uuid,
  p_action text,
  p_operation_date date default null,
  p_amount numeric default null,
  p_account_id uuid default null,
  p_to_account_id uuid default null,
  p_category_id uuid default null,
  p_description text default null,
  p_notes text default null,
  p_message text default null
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
  v_message text := nullif(btrim(coalesce(p_message, '')), '');
  v_proposed jsonb := '{}'::jsonb;
  v_kind text;
  v_amount numeric := p_amount;
  v_id uuid;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.transactions t where t.id = p_transaction_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'propose_correction', jsonb_build_object(
    'transaction_id', p_transaction_id, 'action', p_action, 'operation_date', p_operation_date,
    'amount', p_amount, 'account_id', p_account_id, 'to_account_id', p_to_account_id,
    'category_id', p_category_id, 'description', p_description, 'notes', p_notes,
    'message', v_message), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_tx from public.transactions t where t.id = p_transaction_id;
  if v_tx.status <> 'posted' then perform private.fail('transaction_void'); end if;
  if p_action is null or p_action not in ('edit', 'void') then perform private.fail('invalid_input', 'action'); end if;
  if char_length(v_message) > 500 then perform private.fail('invalid_input', 'message'); end if;
  if exists (select 1 from public.correction_proposals p where p.transaction_id = p_transaction_id and p.status = 'pending') then
    perform private.fail('proposal_pending');
  end if;

  if p_action = 'edit' then
    v_kind := private.kind_of_type(v_tx.type);
    if v_kind = 'opening' then
      if p_account_id is distinct from v_tx.account_id then perform private.fail('invalid_input', 'account_id'); end if;
      v_amount := private.natural_to_balance((select a.kind from public.accounts a where a.id = v_tx.account_id), p_amount);
    end if;
    -- Validación anticipada de los datos (sin exigir permiso sobre las cuentas).
    perform private.prepare_capture(v_me, v_kind, v_amount, p_operation_date, p_account_id,
                                    p_to_account_id, p_category_id, v_tx, false);
    if char_length(btrim(coalesce(p_description, ''))) > 120 or char_length(btrim(coalesce(p_notes, ''))) > 1000 then
      perform private.fail('invalid_input', 'text');
    end if;
    v_proposed := jsonb_build_object(
      'operation_date', p_operation_date, 'amount', p_amount, 'account_id', p_account_id,
      'to_account_id', p_to_account_id, 'category_id', p_category_id,
      'description', p_description, 'notes', p_notes);
  end if;

  insert into public.correction_proposals (household_id, transaction_id, base_version, action, proposed, message, proposed_by)
  values (v_household, p_transaction_id, v_tx.version, p_action, v_proposed, v_message, v_me.id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

-- Aceptar o rechazar una propuesta (quien puede editar el movimiento).
-- Al aceptar se aplica la corrección; si el movimiento cambió desde que se
-- propuso, se rechaza con conflicto para no pisar el cambio.
create function public.resolve_correction(p_request_id uuid, p_proposal_id uuid, p_accept boolean,
                                          p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_prop public.correction_proposals;
  v_tx public.transactions;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_version integer;
begin
  perform private.require_uid();
  select p.household_id into v_household from public.correction_proposals p where p.id = p_proposal_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'resolve_correction', jsonb_build_object(
    'proposal_id', p_proposal_id, 'accept', p_accept, 'note', v_note), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_prop from public.correction_proposals p where p.id = p_proposal_id for update;
  if v_prop.status <> 'pending' then perform private.fail('proposal_closed'); end if;
  if p_accept is null then perform private.fail('invalid_input', 'accept'); end if;
  if char_length(v_note) > 300 then perform private.fail('invalid_input', 'note'); end if;
  if v_prop.proposed_by = v_me.id then perform private.fail('forbidden'); end if;

  select * into v_tx from public.transactions t where t.id = v_prop.transaction_id;
  if not private.can_edit_transaction(v_me.id, v_tx) then perform private.fail('forbidden'); end if;

  if p_accept then
    if v_prop.action = 'void' then
      v_version := private.apply_void(v_me, v_tx.id, v_prop.base_version, coalesce(v_prop.message, 'Corrección aceptada'));
    else
      v_version := private.apply_edit(
        v_me, v_tx.id, v_prop.base_version,
        (v_prop.proposed ->> 'operation_date')::date,
        (v_prop.proposed ->> 'amount')::numeric,
        (v_prop.proposed ->> 'account_id')::uuid,
        (v_prop.proposed ->> 'to_account_id')::uuid,
        (v_prop.proposed ->> 'category_id')::uuid,
        v_prop.proposed ->> 'description',
        v_prop.proposed ->> 'notes');
    end if;
  end if;

  -- apply_void ya cierra propuestas pendientes; aquí se registra la decisión.
  update public.correction_proposals
  set status = case when p_accept then 'accepted' else 'rejected' end,
      resolved_by = v_me.id, resolved_at = now(), resolution_note = v_note, version = version + 1
  where id = p_proposal_id;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', p_proposal_id, 'accepted', p_accept, 'transaction_version', v_version));
end;
$$;

create function public.cancel_correction(p_request_id uuid, p_proposal_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_prop public.correction_proposals;
begin
  perform private.require_uid();
  select p.household_id into v_household from public.correction_proposals p where p.id = p_proposal_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'cancel_correction', jsonb_build_object('proposal_id', p_proposal_id), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_prop from public.correction_proposals p where p.id = p_proposal_id for update;
  if v_prop.proposed_by <> v_me.id then perform private.fail('forbidden'); end if;
  if v_prop.status <> 'pending' then perform private.fail('proposal_closed'); end if;

  update public.correction_proposals
  set status = 'cancelled', resolved_by = v_me.id, resolved_at = now(), version = version + 1
  where id = p_proposal_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', p_proposal_id));
end;
$$;

-- ---------------------------------------------------------------------
-- 11. create_household: el titular común se llama "Ahorro común" (D3a)
-- ---------------------------------------------------------------------
create or replace function public.create_household(p_request_id uuid, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_name text := btrim(coalesce(p_name, ''));
  v_replay jsonb;
  v_household uuid;
  v_member uuid;
  v_display text;
begin
  v_replay := private.idem_begin(p_request_id, 'create_household', jsonb_build_object('name', v_name), null);
  if v_replay is not null then
    return v_replay;
  end if;

  if char_length(v_name) not between 1 and 80 then
    perform private.fail('invalid_input', 'name');
  end if;
  if exists (select 1 from public.household_members m where m.user_id = v_uid and m.status = 'active') then
    perform private.fail('already_member');
  end if;

  insert into public.households (name, created_by) values (v_name, v_uid) returning id into v_household;

  insert into public.household_members (household_id, user_id, role, status)
  values (v_household, v_uid, 'admin', 'active')
  returning id into v_member;

  select p.display_name into v_display from public.profiles p where p.id = v_uid;

  insert into public.economic_owners (household_id, kind, member_id, display_name)
  values (v_household, 'member', v_member, v_display);
  insert into public.economic_owners (household_id, kind, display_name)
  values (v_household, 'shared', 'Ahorro común');

  update public.operation_requests set household_id = v_household
  where actor_user_id = v_uid and request_id = p_request_id;

  return private.idem_finish(p_request_id, jsonb_build_object('household_id', v_household, 'member_id', v_member));
end;
$$;

-- ---------------------------------------------------------------------
-- 12. Categorías para los espacios que ya existen
-- ---------------------------------------------------------------------
select private.seed_categories(h.id) from public.households h;

-- ---------------------------------------------------------------------
-- 13. Row Level Security (D1: todo visible para integrantes activos)
-- ---------------------------------------------------------------------

alter table public.categories           enable row level security;
alter table public.counterparties       enable row level security;
alter table public.accounts             enable row level security;
alter table public.transactions         enable row level security;
alter table public.transaction_entries  enable row level security;
alter table public.correction_proposals enable row level security;

create policy categories_select on public.categories
  for select to authenticated using (private.is_active_member(household_id));
create policy counterparties_select on public.counterparties
  for select to authenticated using (private.is_active_member(household_id));
create policy accounts_select on public.accounts
  for select to authenticated using (private.is_active_member(household_id));
create policy transactions_select on public.transactions
  for select to authenticated using (private.is_active_member(household_id));
create policy transaction_entries_select on public.transaction_entries
  for select to authenticated using (private.is_active_member(household_id));
create policy correction_proposals_select on public.correction_proposals
  for select to authenticated using (private.is_active_member(household_id));

-- ---------------------------------------------------------------------
-- 14. Permisos explícitos
-- ---------------------------------------------------------------------

revoke all on public.categories, public.counterparties, public.accounts, public.transactions,
  public.transaction_entries, public.correction_proposals, public.account_balances, public.owner_totals
  from public, anon, authenticated;

grant select on public.categories, public.counterparties, public.accounts, public.transactions,
  public.transaction_entries, public.correction_proposals, public.account_balances, public.owner_totals
  to authenticated;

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
  public.shared_savings_history(uuid, integer)
  to authenticated;

-- Auxiliares que evalúan las políticas RLS (se ejecutan como el usuario).
grant execute on function
  private.is_active_member(uuid),
  private.is_active_admin(uuid),
  private.shares_household_with(uuid),
  private.topic_household_id(text)
  to authenticated;
