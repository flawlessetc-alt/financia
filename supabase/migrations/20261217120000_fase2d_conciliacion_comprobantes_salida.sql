-- =====================================================================
-- FINANCIA · Fase 2 · Entrega 2D
-- Conciliación (E.13, D10, D33), reemplazo de movimientos, historial por
-- cuenta, comprobantes en Storage privado (D.6, I.4) y exportación personal
-- al salir del espacio (sección L, D14, D31, D32).
--
-- Reglas:
--   * Conciliar compara el saldo del banco con el de la app a una fecha. Si
--     difiere, se registra un AJUSTE explícito (tipo 'adjustment', categoría
--     de sistema "Ajuste") con importe CON SIGNO (efecto en la cuenta).
--   * Después de conciliar, los movimientos de esa cuenta con fecha hasta la
--     conciliación no cambian importe, fecha, cuentas ni tipo: se anulan y se
--     reemplazan (replace_transaction, enlazado con replaces_transaction_id).
--     Descripción, notas y categoría sí se pueden corregir (no mueven saldos).
--   * Solo la conciliación más reciente de cada cuenta se puede deshacer (D33).
--   * Comprobantes: bucket privado "attachments", ruta
--     {household_id}/transactions/{uuid}.{ext}; máximo 5 MB; JPG, PNG, WEBP,
--     HEIC o PDF; no se borran desde la app (se retiran).
--   * Al salir o ser quitada, la base guarda la exportación personal de esa
--     persona (personal_exports): solo ella la ve, 90 días (D31). Durante ese
--     plazo puede descargar los comprobantes listados en ella (D32).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Ajustes con signo
-- ---------------------------------------------------------------------

do $$
declare
  v_name text;
begin
  select c.conname into v_name
  from pg_constraint c
  where c.conrelid = 'public.transactions'::regclass and c.contype = 'c'
    and pg_get_constraintdef(c.oid) like '%opening_balance%amount > %';
  if v_name is null then
    raise exception 'No se encontró la restricción de importe positivo de transactions';
  end if;
  execute format('alter table public.transactions drop constraint %I', v_name);
end $$;

alter table public.transactions
  add constraint transactions_amount_sign check (type in ('opening_balance', 'adjustment') or amount > 0);
comment on column public.transactions.amount is
  'Importe capturado, siempre positivo. En saldo inicial y ajuste por conciliación: efecto con signo sobre la cuenta.';

-- ---------------------------------------------------------------------
-- 2. Tablas
-- ---------------------------------------------------------------------

create table public.account_reconciliations (
  id                        uuid primary key default gen_random_uuid(),
  household_id              uuid not null references public.households (id),
  account_id                uuid not null,
  statement_date            date not null,
  statement_balance         numeric(14, 2) not null,
  system_own_balance        numeric(14, 2) not null,
  system_custody_balance    numeric(14, 2) not null default 0,
  difference                numeric(14, 2) not null,
  adjustment_transaction_id uuid,
  status                    text not null default 'active' check (status in ('active', 'undone')),
  notes                     text check (notes is null or char_length(notes) <= 500),
  reconciled_by             uuid not null,
  undone_by                 uuid,
  undone_at                 timestamptz,
  created_at                timestamptz not null default now(),
  updated_at                timestamptz not null default now(),
  version                   integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, account_id) references public.accounts (household_id, id),
  foreign key (household_id, adjustment_transaction_id) references public.transactions (household_id, id),
  foreign key (household_id, reconciled_by) references public.household_members (household_id, id),
  foreign key (household_id, undone_by) references public.household_members (household_id, id),
  check (difference = statement_balance - system_own_balance - system_custody_balance),
  check ((difference = 0) = (adjustment_transaction_id is null)),
  check ((status = 'undone') = (undone_at is not null)),
  check ((undone_at is null) = (undone_by is null))
);
create unique index account_reconciliations_active_idx
  on public.account_reconciliations (account_id, statement_date) where status = 'active';
create unique index account_reconciliations_adjustment_idx
  on public.account_reconciliations (adjustment_transaction_id) where adjustment_transaction_id is not null;
comment on table public.account_reconciliations is
  'Conciliación: saldo del banco (con el signo de la app) contra el saldo propio + custodias a una fecha; el ajuste cuadra la diferencia.';

create table public.attachments (
  id             uuid primary key default gen_random_uuid(),
  household_id   uuid not null references public.households (id),
  transaction_id uuid not null,
  storage_path   text not null unique,
  file_name      text not null check (char_length(file_name) between 1 and 200),
  mime_type      text not null check (mime_type in ('image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif', 'application/pdf')),
  size_bytes     integer not null check (size_bytes > 0 and size_bytes <= 5242880),
  sha256         text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  uploaded_by    uuid not null,
  removed_at     timestamptz,
  removed_by     uuid,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  version        integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, transaction_id) references public.transactions (household_id, id),
  foreign key (household_id, uploaded_by) references public.household_members (household_id, id),
  foreign key (household_id, removed_by) references public.household_members (household_id, id),
  check (storage_path like household_id::text || '/transactions/%'),
  check ((removed_at is null) = (removed_by is null))
);
create index attachments_transaction_idx on public.attachments (transaction_id);
comment on table public.attachments is 'Comprobante (foto o PDF) de un movimiento. El archivo vive en el bucket privado "attachments".';

-- Pertenece a la persona que salió, no al espacio (sección L).
create table public.personal_exports (
  id                  uuid primary key default gen_random_uuid(),
  user_id             uuid not null references public.profiles (id),
  source_household_id uuid not null references public.households (id),
  member_id           uuid not null unique references public.household_members (id),
  reason              text not null check (reason in ('voluntary', 'removed')),
  cutoff_at           timestamptz not null,
  generated_at        timestamptz not null default now(),
  expires_at          timestamptz not null,
  data                jsonb,
  attachment_paths    text[] not null default '{}',
  downloaded_at       timestamptz,
  purged_at           timestamptz,
  check ((purged_at is null) = (data is not null)),
  check (expires_at > generated_at)
);
create index personal_exports_user_idx on public.personal_exports (user_id);
comment on table public.personal_exports is
  'Exportación personal generada al salir del espacio (D31). Solo la ve su titular, 90 días; después se vacía (purged_at).';

-- ---------------------------------------------------------------------
-- 3. Auxiliares
-- ---------------------------------------------------------------------

-- Saldo de una cuenta al cierre de un día (movimientos vigentes).
create function private.account_balance_at(p_account_id uuid, p_date date)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(e.amount), 0)::numeric(14, 2)
  from public.transaction_entries e
  join public.transactions t on t.id = e.transaction_id
  where e.account_id = p_account_id and t.status = 'posted' and t.operation_date <= p_date;
$$;

-- Fecha de la conciliación vigente más reciente de una cuenta (o null).
create function private.reconciled_until(p_account_id uuid)
returns date
language sql
stable
security definer
set search_path = ''
as $$
  select max(r.statement_date) from public.account_reconciliations r
  where r.account_id = p_account_id and r.status = 'active';
$$;

create function private.is_reconciled(p_account_id uuid, p_date date)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_account_id is not null and p_date is not null
     and p_date <= coalesce(private.reconciled_until(p_account_id), date '1900-01-01');
$$;

-- D10: lo conciliado no se edita (se anula y se reemplaza). El ajuste de una
-- conciliación vigente tampoco se anula por fuera de undo_reconciliation.
create function private.check_reconciled_lock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.type = 'adjustment' and new.status is distinct from old.status and exists (
    select 1 from public.account_reconciliations r
    where r.adjustment_transaction_id = old.id and r.status = 'active'
  ) then
    perform private.fail('reconciled', 'adjustment');
  end if;

  if (new.amount, new.operation_date, new.account_id, new.to_account_id, new.type)
     is distinct from (old.amount, old.operation_date, old.account_id, old.to_account_id, old.type) then
    if private.is_reconciled(old.account_id, old.operation_date)
       or private.is_reconciled(old.to_account_id, old.operation_date)
       or private.is_reconciled(new.account_id, new.operation_date)
       or private.is_reconciled(new.to_account_id, new.operation_date) then
      perform private.fail('reconciled');
    end if;
  end if;
  return new;
end;
$$;

-- '{household_id}/...' → household_id; otro formato → null. Lo usa RLS de Storage.
create function private.attachment_household(p_name text)
returns uuid
language sql
immutable
set search_path = ''
as $$
  select case
    when p_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/' then split_part(p_name, '/', 1)::uuid
  end;
$$;

-- D32: quien salió puede leer los comprobantes de su exportación vigente.
create function private.can_read_exported_file(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.personal_exports x
    where x.user_id = (select auth.uid())
      and x.purged_at is null
      and x.expires_at > now()
      and p_name = any (x.attachment_paths)
  );
$$;

-- Vacía las exportaciones vencidas (EXIT-05). Se llama al generar una nueva
-- y al marcar una descarga; RLS además oculta las vencidas sin vaciar.
create function private.purge_expired_exports()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update public.personal_exports
  set data = null, attachment_paths = '{}', purged_at = now()
  where purged_at is null and expires_at <= now();
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- Contenido de la exportación personal (L.3) al momento de salir.
create function private.build_personal_export(p_member_id uuid)
returns table (data jsonb, paths text[])
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  m public.household_members;
  v_owner uuid;
  v_shared uuid;
  v_ids uuid[];
  v_accounts uuid[];
  v_paths text[];
begin
  select * into m from public.household_members x where x.id = p_member_id;
  select o.id into v_owner from public.economic_owners o
  where o.household_id = m.household_id and o.kind = 'member' and o.member_id = m.id;
  select o.id into v_shared from public.economic_owners o
  where o.household_id = m.household_id and o.kind = 'shared';

  -- Movimientos donde fue titular de alguna línea o que registró.
  select coalesce(array_agg(t.id), '{}') into v_ids
  from public.transactions t
  where t.household_id = m.household_id
    and (t.recorded_by = m.id
         or exists (select 1 from public.transaction_entries e where e.transaction_id = t.id and e.owner_id = v_owner));

  select coalesce(array_agg(a.id), '{}') into v_accounts
  from public.accounts a where a.owner_id = v_owner;

  -- Comprobantes de movimientos donde fue titular, o que subió.
  select coalesce(array_agg(f.storage_path order by f.created_at), '{}') into v_paths
  from public.attachments f
  where f.household_id = m.household_id and f.removed_at is null
    and (f.uploaded_by = m.id
         or exists (select 1 from public.transaction_entries e where e.transaction_id = f.transaction_id and e.owner_id = v_owner));

  return query
  select jsonb_build_object(
    'format', 'financia-exportacion-personal-1',
    'cutoff_at', now(),
    'household', (select jsonb_build_object('id', h.id, 'name', h.name) from public.households h where h.id = m.household_id),
    'person', (select jsonb_build_object('member_id', m.id, 'display_name', p.display_name, 'role', m.role,
                                         'status', m.status, 'joined_at', m.joined_at, 'left_at', m.left_at)
               from public.profiles p where p.id = m.user_id),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('member_id', x.id, 'display_name', p.display_name, 'status', x.status)
                                         order by x.joined_at), '[]'::jsonb)
               from public.household_members x join public.profiles p on p.id = x.user_id
               where x.household_id = m.household_id),
    'totals', (select to_jsonb(t) - 'household_id' from public.owner_totals t where t.owner_id = v_owner),
    'shared_totals', (select to_jsonb(t) - 'household_id' from public.owner_totals t where t.owner_id = v_shared),
    'accounts', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', a.id, 'name', a.name, 'kind', a.kind, 'institution', a.institution, 'last4', a.last4,
                    'archived_at', a.archived_at, 'balance', b.balance,
                    'natural_balance', private.natural_to_balance(a.kind, b.balance)) order by a.kind, a.name), '[]'::jsonb)
                 from public.accounts a join public.account_balances b on b.account_id = a.id
                 where a.owner_id = v_owner),
    'transactions', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', t.id, 'operation_date', t.operation_date, 'type', t.type, 'status', t.status,
                    'amount', t.amount, 'description', t.description, 'notes', t.notes,
                    'category', c.name, 'account', a.name, 'to_account', b.name,
                    'recorded_by', rp.display_name, 'recorded_at', t.recorded_at,
                    'voided_at', t.voided_at, 'void_reason', t.void_reason,
                    'replaces_transaction_id', t.replaces_transaction_id,
                    'my_effect', (select sum(e.amount) from public.transaction_entries e
                                  where e.transaction_id = t.id and e.owner_id = v_owner and e.account_id is not null))
                    order by t.operation_date, t.created_at), '[]'::jsonb)
                 from public.transactions t
                 join public.accounts a on a.id = t.account_id
                 left join public.accounts b on b.id = t.to_account_id
                 left join public.categories c on c.id = t.category_id
                 join public.household_members rm on rm.id = t.recorded_by
                 join public.profiles rp on rp.id = rm.user_id
                 where t.id = any (v_ids)),
    'attachments', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', f.id, 'transaction_id', f.transaction_id, 'file_name', f.file_name,
                    'mime_type', f.mime_type, 'size_bytes', f.size_bytes, 'storage_path', f.storage_path,
                    'uploaded_at', f.created_at) order by f.created_at), '[]'::jsonb)
                 from public.attachments f where f.storage_path = any (v_paths)),
    'audit', (select coalesce(jsonb_agg(jsonb_build_object(
                    'table', l.table_name, 'record_id', l.record_id, 'action', l.action, 'occurred_at', l.occurred_at,
                    'old_values', l.old_values, 'new_values', l.new_values) order by l.occurred_at, l.id), '[]'::jsonb)
              from public.audit_logs l
              where l.household_id = m.household_id and l.table_name in ('transactions', 'accounts')
                and l.record_id = any (v_ids || v_accounts))
  ), v_paths;
end;
$$;

-- Al dejar de ser integrante activo: exportación personal (una sola, EXIT-06).
create function private.create_exit_export()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.purge_expired_exports();
  insert into public.personal_exports (user_id, source_household_id, member_id, reason, cutoff_at, expires_at, data, attachment_paths)
  select new.user_id, new.household_id, new.id,
         case when new.status = 'left' then 'voluntary' else 'removed' end,
         now(), now() + interval '90 days', x.data, x.paths
  from private.build_personal_export(new.id) x
  on conflict (member_id) do nothing;
  return null;
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Triggers
-- ---------------------------------------------------------------------

create trigger reconciled_lock before update on public.transactions
  for each row execute function private.check_reconciled_lock();

create trigger personal_export after update of status on public.household_members
  for each row when (old.status = 'active' and new.status <> 'active')
  execute function private.create_exit_export();

create trigger set_updated_at before update on public.account_reconciliations for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.attachments             for each row execute function private.set_updated_at();

create trigger audit after insert or update or delete on public.account_reconciliations for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.attachments             for each row execute function private.audit_row();

create trigger broadcast after insert or update or delete on public.account_reconciliations for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.attachments             for each row execute function private.broadcast_change();
-- personal_exports: sin auditoría ni aviso al espacio. Es de la persona que
-- salió (no del espacio) y copiar su contenido en audit_logs duplicaría los
-- datos; la salida queda auditada en household_members.

-- ---------------------------------------------------------------------
-- 5. Storage: bucket privado y políticas
-- ---------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('attachments', 'attachments', false, 5242880,
        array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif', 'application/pdf'])
on conflict (id) do nothing;

create policy financia_attachments_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'attachments'
    and (private.is_active_member(private.attachment_household(name)) or private.can_read_exported_file(name))
  );

create policy financia_attachments_upload on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'attachments'
    and name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/transactions/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|heic|pdf)$'
    and private.is_active_member(private.attachment_household(name))
  );
-- Sin políticas de UPDATE ni DELETE: los archivos no se cambian ni se borran desde la app.

-- ---------------------------------------------------------------------
-- 6. Conciliación
-- ---------------------------------------------------------------------

create function public.reconcile_account(
  p_request_id uuid,
  p_account_id uuid,
  p_statement_date date,
  p_bank_balance numeric,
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
  v_acc public.accounts;
  v_until date;
  v_bank numeric;
  v_sys numeric;
  v_diff numeric;
  v_cat uuid;
  v_tx uuid;
  v_id uuid;
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'reconcile_account', jsonb_build_object(
    'account_id', p_account_id, 'statement_date', p_statement_date, 'bank_balance', p_bank_balance, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_acc from public.accounts a where a.id = p_account_id for update;
  if v_acc.kind not in ('cash', 'checking', 'savings', 'credit_card', 'loan') then
    perform private.fail('invalid_account', 'kind');
  end if;
  if not private.can_act_for_owner(v_household, v_me.id, v_acc.owner_id) then perform private.fail('forbidden'); end if;
  if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;
  if p_statement_date is null or p_statement_date < date '2000-01-01' or p_statement_date > private.today_mx() then
    perform private.fail('invalid_input', 'statement_date');
  end if;
  if p_bank_balance is null or p_bank_balance <> round(p_bank_balance, 2) or abs(p_bank_balance) > 999999999999.99 then
    perform private.fail('invalid_input', 'amount');
  end if;
  if char_length(v_notes) > 500 then perform private.fail('invalid_input', 'text'); end if;

  v_until := private.reconciled_until(p_account_id);
  if v_until is not null and p_statement_date <= v_until then
    perform private.fail('invalid_input', 'before_last_reconciliation');
  end if;

  -- El banco se captura en lenguaje cotidiano (tarjeta: lo que debes).
  v_bank := private.natural_to_balance(v_acc.kind, p_bank_balance);
  v_sys := private.account_balance_at(p_account_id, p_statement_date);
  v_diff := v_bank - v_sys;

  if v_diff <> 0 then
    v_cat := private.system_category(v_household, 'adjustment');
    insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id,
                                     description, recorded_by, updated_by, request_id)
    values (v_household, 'adjustment', p_statement_date, v_diff, p_account_id, v_cat,
            'Ajuste por conciliación', v_me.id, v_me.id, gen_random_uuid())
    returning id into v_tx;
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (v_household, v_tx, p_account_id, null,  v_acc.owner_id,  v_diff),
      (v_household, v_tx, null,         v_cat, v_acc.owner_id, -v_diff);
    perform private.check_transaction(v_tx);
  end if;

  insert into public.account_reconciliations (household_id, account_id, statement_date, statement_balance,
                                              system_own_balance, system_custody_balance, difference,
                                              adjustment_transaction_id, notes, reconciled_by)
  values (v_household, p_account_id, p_statement_date, v_bank, v_sys, 0, v_diff, v_tx, v_notes, v_me.id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'reconciliation_id', v_id, 'version', 1,
    'difference', private.natural_to_balance(v_acc.kind, v_diff),
    'adjustment_transaction_id', v_tx));
end;
$$;

-- D33: solo la conciliación más reciente de la cuenta; su ajuste se anula.
create function public.undo_reconciliation(p_request_id uuid, p_reconciliation_id uuid, p_expected_version integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_rec public.account_reconciliations;
  v_acc public.accounts;
begin
  perform private.require_uid();
  select r.household_id into v_household from public.account_reconciliations r where r.id = p_reconciliation_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'undo_reconciliation', jsonb_build_object(
    'reconciliation_id', p_reconciliation_id, 'expected_version', p_expected_version), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_rec from public.account_reconciliations r where r.id = p_reconciliation_id;
  select * into v_acc from public.accounts a where a.id = v_rec.account_id for update;
  if not private.can_act_for_owner(v_household, v_me.id, v_acc.owner_id) then perform private.fail('forbidden'); end if;

  select * into v_rec from public.account_reconciliations r where r.id = p_reconciliation_id for update;
  if v_rec.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_rec.version)::text);
  end if;
  if v_rec.status <> 'active' then perform private.fail('invalid_input', 'undone'); end if;
  if v_rec.statement_date <> private.reconciled_until(v_rec.account_id) then
    perform private.fail('invalid_input', 'not_latest');
  end if;

  update public.account_reconciliations
  set status = 'undone', undone_at = now(), undone_by = v_me.id, version = version + 1
  where id = p_reconciliation_id;

  if v_rec.adjustment_transaction_id is not null then
    update public.transactions
    set status = 'void', void_reason = 'Conciliación deshecha', voided_by = v_me.id, voided_at = now(),
        updated_by = v_me.id, version = version + 1
    where id = v_rec.adjustment_transaction_id and status = 'posted';
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object('reconciliation_id', p_reconciliation_id, 'version', v_rec.version + 1));
end;
$$;

-- Estado de conciliación de una cuenta, en lenguaje cotidiano (tarjeta:
-- lo que debes). drift: cuánto cambió la cuenta en lo ya conciliado.
create function public.account_reconciliation_overview(p_account_id uuid, p_date date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_acc public.accounts;
  v_date date;
  v_until date;
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  perform private.require_active_member(v_household);
  select * into v_acc from public.accounts a where a.id = p_account_id;

  v_date := coalesce(p_date, private.today_mx());
  if v_date < date '2000-01-01' or v_date > private.today_mx() then
    perform private.fail('invalid_input', 'date');
  end if;
  v_until := private.reconciled_until(p_account_id);

  return jsonb_build_object(
    'account_id', v_acc.id,
    'kind', v_acc.kind,
    'date', v_date,
    'balance_at_date', private.natural_to_balance(v_acc.kind, private.account_balance_at(v_acc.id, v_date)),
    'reconciled_until', v_until,
    'reconciliations', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.id,
               'statement_date', r.statement_date,
               'bank_balance', private.natural_to_balance(v_acc.kind, r.statement_balance),
               'app_balance', private.natural_to_balance(v_acc.kind, r.system_own_balance + r.system_custody_balance),
               'difference', private.natural_to_balance(v_acc.kind, r.difference),
               'adjustment_transaction_id', r.adjustment_transaction_id,
               'status', r.status,
               'notes', r.notes,
               'reconciled_by', r.reconciled_by,
               'created_at', r.created_at,
               'undone_at', r.undone_at,
               'version', r.version,
               'is_latest', r.status = 'active' and r.statement_date = v_until,
               'drift', case when r.status = 'active' then
                          private.natural_to_balance(v_acc.kind, private.account_balance_at(v_acc.id, r.statement_date) - r.statement_balance)
                        end)
             order by r.statement_date desc, r.created_at desc)
      from public.account_reconciliations r where r.account_id = v_acc.id), '[]'::jsonb)
  );
end;
$$;

-- Anular y reemplazar (E.13): el original queda anulado y el nuevo enlazado.
-- Sirve para lo conciliado (que ya no se edita) y para cualquier corrección.
create function public.replace_transaction(
  p_request_id uuid,
  p_transaction_id uuid,
  p_expected_version integer,
  p_operation_date date,
  p_amount numeric,
  p_account_id uuid,
  p_to_account_id uuid default null,
  p_category_id uuid default null,
  p_description text default null,
  p_notes text default null,
  p_reason text default null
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
  v_old public.transactions;
  v_kind text;
  v_type text;
  v_amount numeric := p_amount;
  v_account_kind text;
  v_id uuid;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  perform private.require_uid();
  select t.household_id into v_household from public.transactions t where t.id = p_transaction_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'replace_transaction', jsonb_build_object(
    'transaction_id', p_transaction_id, 'expected_version', p_expected_version, 'operation_date', p_operation_date,
    'amount', p_amount, 'account_id', p_account_id, 'to_account_id', p_to_account_id, 'category_id', p_category_id,
    'description', v_desc, 'notes', v_notes, 'reason', v_reason), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_old from public.transactions t where t.id = p_transaction_id for update;
  if v_old.installment_plan_id is not null then perform private.fail('installment_linked'); end if;
  v_kind := private.kind_of_type(v_old.type);
  if v_kind is null then perform private.fail('invalid_input', 'type'); end if;
  if char_length(v_desc) > 120 or char_length(v_notes) > 1000 or char_length(v_reason) > 200 then
    perform private.fail('invalid_input', 'text');
  end if;

  if v_kind = 'opening' then
    if p_account_id is distinct from v_old.account_id then perform private.fail('invalid_input', 'account_id'); end if;
    select a.kind into v_account_kind from public.accounts a where a.id = v_old.account_id;
    v_amount := private.natural_to_balance(v_account_kind, p_amount);
  end if;

  -- Anula el original (valida estado, versión y permiso D2).
  perform private.apply_void(v_me, p_transaction_id, p_expected_version, coalesce(v_reason, 'Reemplazado por una corrección'));

  v_type := private.prepare_capture(v_me, v_kind, v_amount, p_operation_date, p_account_id,
                                    p_to_account_id, p_category_id, v_old, true);

  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id, category_id,
                                   description, notes, replaces_transaction_id, recorded_by, updated_by, request_id)
  values (v_household, v_type, p_operation_date, v_amount, p_account_id, p_to_account_id, p_category_id,
          v_desc, v_notes, p_transaction_id, v_me.id, v_me.id, p_request_id)
  returning id into v_id;

  perform private.write_entries(v_id);
  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_id, 'type', v_type, 'version', 1, 'replaced_id', p_transaction_id, 'replaced_version', v_old.version + 1));
end;
$$;

-- ---------------------------------------------------------------------
-- 7. Historial por cuenta
-- ---------------------------------------------------------------------

create function public.account_history(p_account_id uuid, p_limit integer default 100)
returns table (
  id              bigint,
  table_name      text,
  record_id       uuid,
  action          text,
  actor_member_id uuid,
  occurred_at     timestamptz,
  old_values      jsonb,
  new_values      jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_household uuid;
  v_key text := p_account_id::text;
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  perform private.require_active_member(v_household);

  return query
  select l.id, l.table_name, l.record_id, l.action, l.actor_member_id, l.occurred_at, l.old_values, l.new_values
  from public.audit_logs l
  where l.household_id = v_household
    and (
      (l.table_name = 'accounts' and l.record_id = p_account_id)
      or (l.table_name = 'transactions'
          and v_key in (l.new_values ->> 'account_id', l.new_values ->> 'to_account_id',
                        l.old_values ->> 'account_id', l.old_values ->> 'to_account_id'))
      or (l.table_name in ('account_reconciliations', 'credit_card_details', 'card_statements', 'installment_plans', 'allocations')
          and v_key in (l.new_values ->> 'account_id', l.old_values ->> 'account_id'))
    )
  order by l.occurred_at desc, l.id desc
  limit least(greatest(coalesce(p_limit, 100), 1), 500);
end;
$$;

-- ---------------------------------------------------------------------
-- 8. Comprobantes
-- ---------------------------------------------------------------------

-- Registra un archivo ya subido a Storage. El tamaño y el tipo se toman de
-- Storage, no del navegador. Subir el mismo contenido dos veces al mismo
-- movimiento devuelve el comprobante existente (IDEM-08).
create function public.add_attachment(
  p_request_id uuid,
  p_transaction_id uuid,
  p_storage_path text,
  p_file_name text,
  p_sha256 text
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
  v_dup public.attachments;
  v_meta jsonb;
  v_size bigint;
  v_mime text;
  v_name text := nullif(btrim(coalesce(p_file_name, '')), '');
  v_id uuid;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.transactions t where t.id = p_transaction_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'add_attachment', jsonb_build_object(
    'transaction_id', p_transaction_id, 'storage_path', p_storage_path, 'file_name', v_name, 'sha256', p_sha256), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_tx from public.transactions t where t.id = p_transaction_id for update;
  if v_tx.status <> 'posted' then perform private.fail('transaction_void'); end if;
  if not private.can_edit_transaction(v_me.id, v_tx) then perform private.fail('forbidden'); end if;

  if v_name is null or char_length(v_name) > 200 then perform private.fail('invalid_input', 'file_name'); end if;
  if p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$' then perform private.fail('invalid_input', 'sha256'); end if;
  if p_storage_path is null
     or private.attachment_household(p_storage_path) is distinct from v_household
     or p_storage_path !~ '^[0-9a-f-]{36}/transactions/[0-9a-f-]{36}\.(jpg|png|webp|heic|pdf)$' then
    perform private.fail('invalid_input', 'storage_path');
  end if;

  select * into v_dup from public.attachments a
  where a.transaction_id = p_transaction_id and a.sha256 = p_sha256 and a.removed_at is null
  limit 1;
  if found then
    return private.idem_finish(p_request_id, jsonb_build_object('id', v_dup.id, 'version', v_dup.version, 'duplicate', true));
  end if;

  if exists (select 1 from public.attachments a where a.storage_path = p_storage_path) then
    perform private.fail('invalid_input', 'storage_path');
  end if;

  select o.metadata into v_meta from storage.objects o
  where o.bucket_id = 'attachments' and o.name = p_storage_path;
  if not found then perform private.fail('invalid_input', 'file'); end if;
  v_size := (v_meta ->> 'size')::bigint;
  v_mime := lower(v_meta ->> 'mimetype');
  if v_size is null or v_size <= 0 or v_size > 5242880
     or v_mime is null or v_mime not in ('image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif', 'application/pdf') then
    perform private.fail('invalid_input', 'file');
  end if;

  if (select count(*) from public.attachments a where a.transaction_id = p_transaction_id and a.removed_at is null) >= 10 then
    perform private.fail('invalid_input', 'too_many');
  end if;

  insert into public.attachments (household_id, transaction_id, storage_path, file_name, mime_type, size_bytes, sha256, uploaded_by)
  values (v_household, p_transaction_id, p_storage_path, v_name, v_mime, v_size, p_sha256, v_me.id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1, 'duplicate', false));
end;
$$;

-- Retira un comprobante (no borra el archivo: D.6).
create function public.remove_attachment(p_request_id uuid, p_attachment_id uuid, p_expected_version integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_att public.attachments;
  v_tx public.transactions;
begin
  perform private.require_uid();
  select a.household_id into v_household from public.attachments a where a.id = p_attachment_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'remove_attachment', jsonb_build_object(
    'attachment_id', p_attachment_id, 'expected_version', p_expected_version), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_att from public.attachments a where a.id = p_attachment_id for update;
  select * into v_tx from public.transactions t where t.id = v_att.transaction_id;
  if v_att.uploaded_by <> v_me.id and not private.can_edit_transaction(v_me.id, v_tx) then
    perform private.fail('forbidden');
  end if;
  if v_att.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_att.version)::text);
  end if;
  if v_att.removed_at is not null then perform private.fail('invalid_input', 'removed'); end if;

  update public.attachments
  set removed_at = now(), removed_by = v_me.id, version = version + 1
  where id = p_attachment_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', p_attachment_id, 'version', v_att.version + 1));
end;
$$;

-- ---------------------------------------------------------------------
-- 9. Exportación personal
-- ---------------------------------------------------------------------

create function public.mark_export_downloaded(p_request_id uuid, p_export_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_replay jsonb;
  v_at timestamptz;
begin
  v_replay := private.idem_begin(p_request_id, 'mark_export_downloaded', jsonb_build_object('export_id', p_export_id), null);
  if v_replay is not null then return v_replay; end if;

  perform private.purge_expired_exports();
  update public.personal_exports
  set downloaded_at = coalesce(downloaded_at, now())
  where id = p_export_id and user_id = v_uid and purged_at is null and expires_at > now()
  returning downloaded_at into v_at;
  if not found then perform private.fail('not_found'); end if;

  return private.idem_finish(p_request_id, jsonb_build_object('export_id', p_export_id, 'downloaded_at', v_at));
end;
$$;

-- ---------------------------------------------------------------------
-- 10. Seguridad: RLS y permisos
-- ---------------------------------------------------------------------

alter table public.account_reconciliations enable row level security;
alter table public.attachments enable row level security;
alter table public.personal_exports enable row level security;

create policy account_reconciliations_select on public.account_reconciliations
  for select to authenticated using (private.is_active_member(household_id));
create policy attachments_select on public.attachments
  for select to authenticated using (private.is_active_member(household_id));
-- Solo su titular; las vencidas se ocultan hasta que se vacían (EXIT-05).
create policy personal_exports_select_own on public.personal_exports
  for select to authenticated
  using (user_id = (select auth.uid()) and (purged_at is not null or expires_at > now()));

revoke all on public.account_reconciliations, public.attachments, public.personal_exports from public, anon, authenticated;
grant select on public.account_reconciliations, public.attachments, public.personal_exports to authenticated;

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
  public.mark_export_downloaded(uuid, uuid)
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
