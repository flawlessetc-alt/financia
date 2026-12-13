# FINANCIA — Propuesta de Arquitectura y Diseño Técnico (Fase 0)

**Versión:** 0.2 (segunda revisión técnica)
**Fecha:** 13 de diciembre de 2026
**Base:** `docs/DOCUMENTO_MAESTRO_FINANCIA.md` v1.0
**Estado:** Propuesta. Nada de lo descrito aquí está implementado. Requiere aprobación antes de iniciar la Fase 1.

---

## Cómo leer este documento

- Correspondencia con el punto 18 del Documento Maestro: A → A (producto) · B → B (arquitectura) · C → C (modelo de datos) · D → D, J y L (seguridad, funciones, salida de integrantes) · E → E, F y G (reglas contables, disponibilidad, tarjetas) · F → H (experiencia de usuario) · G → I (sincronización e idempotencia) · H → M (roadmap y pruebas) · I → N y O (respaldos e infraestructura) · J → P (decisiones). El registro de cambios es la sección K, al final.
- **[DECISIÓN Dn]** = necesita tu aprobación (todas reunidas en P).
- **[AJUSTE]** = cambio propuesto respecto al Documento Maestro, con su justificación.
- **[APROBADO]** = ya aprobado por el propietario en la revisión de la versión 0.1.
- El registro de cambios entre la versión 0.1 y esta está en la sección **K**.
- Las versiones exactas de librerías se verifican al iniciar la Fase 1.
- Los datos sobre límites de planes gratuitos de Supabase y Vercel están marcados "a verificar": se confirmarán contra la documentación oficial vigente al iniciar la Fase 1.

---

## Resumen ejecutivo

1. **Tecnología:** React + TypeScript + Vite + Tailwind + shadcn/ui + Supabase + Vercel. **[APROBADO]**
2. **Contabilidad:** libro de partida doble simplificado e invisible para el usuario. Cada movimiento se compone de líneas que suman cero **en total y por titular económico**. Los titulares son: cada persona, el **fondo común** y cada **fondo de terceros** (una tanda). Esta versión corrige el manejo de aportaciones a la cuenta común y a las tandas, y lo demuestra con un escenario numérico de 16 operaciones cuyos saldos se verificaron (E.3).
3. **Lo planeado está separado de lo real.** Ingresos esperados, pagos programados, ciclos de tarjeta y mensualidades MSI viven en tablas de planeación. Un ingreso esperado nunca toca el saldo real.
4. **Disponibilidad:** fórmulas formales para saldo real, apartado, dinero de terceros, comprometido y disponible hasta el próximo ingreso, con 14 casos de prueba con cifras (F).
5. **Tarjetas:** se modelan por **ciclos de corte**. Cada ciclo genera **un solo** compromiso de pago; las mensualidades MSI son un componente de ese compromiso y el estado de cuenta, cuando se registra, lo reemplaza. Así no hay duplicados por construcción (G).
6. **Idempotencia general:** todas las operaciones que cambian datos importantes pasan por un registro de solicitudes (`operation_requests`) dentro de la misma transacción de base de datos. Un reintento devuelve el resultado original (I).
7. **Seguridad de funciones:** lista de controles obligatoria para cada función, en especial las `SECURITY DEFINER`; claves foráneas compuestas que impiden mezclar datos de dos espacios; batería de pruebas de aislamiento (J).
8. **Salida de un integrante:** quien sale pierde el acceso a los datos del espacio (la regla de seguridad sigue siendo "solo miembros activos"), pero recibe un **paquete de exportación personal** que queda bajo su propiedad. El historial se conserva para quien permanece (L).
9. **Respaldos:** estrategia completa: base de datos, usuarios de Auth, archivos de Storage, configuración y secretos, con procedimiento de restauración probado (N).
10. **Hallazgo pendiente:** el repositorio de GitHub **parece ser público** (se descargó sin credenciales). Hay que verificarlo antes del primer push.
11. **Nuevos ajustes que requieren aprobación:** versión mínima de MSI en el MVP (necesaria para que las tarjetas no generen compromisos falsos) y tratar los traspasos de dinero entre personas como "traspasos", no como ingreso ni gasto.

---

# A. ANÁLISIS DEL PRODUCTO

## A.1 Comprensión de FINANCIA

FINANCIA es una herramienta para **decidir**: responder, con datos confiables, cuánto dinero está realmente libre hoy, qué viene en los próximos días y qué consecuencias tiene una decisión.

| Capa | Pregunta | Módulos |
|---|---|---|
| **Realidad** | ¿Qué pasó y qué tengo? | Movimientos, cuentas, tarjetas, deudas, tandas, despensa |
| **Compromisos** | ¿Qué ya tiene destino? | Pagos programados, ciclos de tarjeta, MSI, acuerdos, apartados |
| **Decisión** | ¿Qué pasa si…? | Planeación quincenal, simulador, metas, asistente |

La capa de decisión **lee** de las otras dos y **nunca escribe** en ellas.

## A.2 Problema que resuelve

- El saldo del banco no dice cuánto dinero está libre.
- En pareja, el dinero se mezcla: quién pagó, de quién era, quién debe a quién, qué es de los dos.
- Tarjetas, MSI y tandas generan compromisos invisibles en el saldo.
- Las apps comunes registran el pasado; FINANCIA anticipa la próxima quincena.

## A.3 Usuarios y titulares

- **Dos personas** con cuentas de acceso individuales en un mismo **espacio financiero**.
- **Titular económico** (de quién es el dinero o la obligación). Puede ser:
  - **Persona A** o **Persona B**.
  - **Fondo común**: el dinero de los dos como pareja (por ejemplo, una cuenta compartida).
  - **Fondo de terceros**: dinero que una persona administra pero no es suyo (cada tanda).
- **Contrapartes**: personas o instituciones externas sin acceso (bancos, participantes de una tanda, amistades a quienes se presta).

## A.4 Alcance

Se conservan los 11 módulos del documento. La división MVP/posterior está en H.2.

## A.5 Principios → reglas técnicas

| Principio | Garantía técnica | Sección |
|---|---|---|
| Esperado ≠ recibido | Planeación en tablas separadas del libro | C, F |
| No mostrar como disponible lo comprometido | Fórmula de disponible con compromisos, apartados y fondos de terceros | F |
| Transferencias no son ingreso ni gasto | Partida doble: sin líneas de categoría de ingreso/gasto | E |
| No duplicar compra y pago de tarjeta | Tarjeta = cuenta de deuda; el pago solo la reduce | E, G |
| No duplicar MSI con el pago de tarjeta | Un compromiso por ciclo; MSI es componente | G |
| Separar dinero propio, común y de terceros | Titulares económicos + cuadre por titular | C, E |
| Quién registra ≠ titular ≠ pagador ≠ beneficiario | Campos separados | C |
| Simulaciones sin efecto | Funciones de solo lectura | E.12 |
| Trazabilidad | Auditoría por trigger, solo inserción | J |
| Sin duplicados por reintentos | Registro de solicitudes idempotente | I |
| Cálculos deterministas | Saldos y proyecciones en SQL | B |

---

# B. ARQUITECTURA

## B.1 Evaluación **[APROBADO]**

| Componente | Comentario |
|---|---|
| React + TypeScript + Vite | Estándar y rápido; TypeScript reduce errores con importes y fechas |
| Tailwind + shadcn/ui | Componentes accesibles copiados al proyecto |
| Supabase | Auth, PostgreSQL, Realtime y Storage en un solo servicio con plan gratuito |
| Vercel | Publicación automática desde GitHub, HTTPS incluido; plan Hobby para uso personal no comercial |
| PWA | Instalable; en iPhone, instalación manual y notificaciones limitadas |

### Reglas de arquitectura

1. **Los cálculos financieros viven en PostgreSQL** (vistas y funciones). Así hay una sola fuente de verdad para la app, las pruebas y el futuro asistente.
2. **Toda escritura importante pasa por funciones RPC** transaccionales con controles de seguridad (J) e idempotencia (I).
3. **Sin servidor propio** en el MVP. Edge Functions solo para exportaciones con archivos (L), notificaciones y asistente (Fase 7).

## B.2 Diagrama

```mermaid
flowchart LR
  subgraph Dispositivos
    W[Windows] --- A[Android] --- I[iPhone]
  end
  subgraph Vercel
    APP[App React + service worker]
  end
  subgraph Supabase
    AUTH[Auth]
    API[API: PostgREST + RPC]
    DB[(PostgreSQL<br/>RLS + funciones + auditoría<br/>+ registro de solicitudes)]
    RT[Realtime<br/>canal privado por espacio]
    ST[Storage privado]
    EF[Edge Functions<br/>exportaciones, avisos, IA]
  end
  GH[GitHub: código + migraciones] --> Vercel
  Dispositivos -->|HTTPS| APP
  APP --> AUTH
  APP -->|lecturas y RPC| API --> DB
  DB --> RT -->|aviso| APP
  APP -->|URL firmada| ST
  EF --> DB & ST
```

## B.3 Complementos del frontend

| Necesidad | Propuesta |
|---|---|
| Datos del servidor, caché, reintentos | TanStack Query |
| Rutas | React Router |
| Formularios y validación | React Hook Form + Zod |
| Fechas | date-fns + date-fns-tz (o `Temporal` si Safari ya lo soporta al iniciar la Fase 1) |
| Iconos | lucide-react |
| PWA | vite-plugin-pwa |
| Gráficas | Recharts (cuando se necesiten) |
| Tipos de la base | Generados con la CLI de Supabase |

Los importes viajan como texto decimal y se muestran formateados. Nunca se suman con `number` en el navegador: los totales los calcula PostgreSQL.

## B.4 Comunicación

| Operación | Mecanismo |
|---|---|
| Sesión | Supabase Auth |
| Listas y detalles | Tablas y vistas (`security_invoker`) filtradas por RLS |
| Saldos, disponible, proyecciones, simulaciones | Funciones SQL de solo lectura |
| Cualquier cambio de datos importantes | Funciones RPC con idempotencia |
| Archivos | Storage con URL firmada de corta duración |
| Cambios del otro usuario | Realtime: aviso → nueva consulta |

## B.5 PWA

- El service worker guarda solo la aplicación (pantallas, estilos, iconos), **no datos financieros**.
- La app abre sin conexión y muestra "Sin conexión".
- Las actualizaciones se ofrecen con un aviso ("Hay una versión nueva — Actualizar").

---

# C. MODELO DE DATOS

## C.1 Decisiones de modelado

1. **Partida doble simplificada.** Un movimiento (`transactions`) tiene 2 o más líneas (`transaction_entries`). Cada línea afecta **una cuenta** o **una categoría**. Las líneas de un movimiento suman 0.
2. **Titulares económicos** (`economic_owners`). Cada línea tiene un titular. **Las líneas de cada titular también suman 0** en cada movimiento. Esta regla impide que el dinero cambie de dueño sin una línea que lo explique.
3. **Convención de signos (interna, invisible):** `+` aumenta lo que el titular tiene, gasta o entrega; `−` aumenta lo que debe, ingresa o recibe. En cuentas: activo positivo; deuda negativa.
4. **Cambio de titular = traspaso explícito.** Cuando el dinero pasa de un titular a otro, se registra una de tres formas:
   - **Traspaso de patrimonio**: categoría de sistema; no es ingreso ni gasto. Ejemplos: aportación al fondo común, retiro del fondo común, apoyo de una persona a la otra.
   - **Saldo entre titulares**: queda una deuda entre ellos (préstamo, reembolso pendiente).
   - **Liquidación** de un saldo existente.
5. **Saldos entre titulares:** cada par de titulares tiene dos cuentas de sistema espejo ("A: saldo con B" y "B: saldo con A"). Positivo = te deben; negativo = debes. **Invariante:** las dos cuentas espejo suman siempre 0.
6. **Fondos de terceros:** cada tanda es un titular. Su dinero físico está en la cuenta de una persona y se representa con una **cuenta de custodia** (`custody_cash`) que indica en qué cuenta física está (`held_in_account_id`). Saldo físico de una cuenta bancaria = saldo propio + custodias guardadas en ella.
7. **Deudas y tarjetas son cuentas** de pasivo. Los detalles (corte, tasa, plazos) van en tablas complementarias.
8. **Lo planeado no está en el libro** (ingresos esperados, pagos programados, ciclos de tarjeta, MSI, calendario de acuerdos). Al confirmarse, se genera un movimiento real enlazado.
9. **Nada financiero se borra:** se anula y queda en el historial.
10. **`household_id` en todas las tablas** y **claves foráneas compuestas** (`household_id`, `id`): una fila nunca puede referirse a otra de otro espacio, aunque una función tuviera un error.
11. **Dinero:** `NUMERIC(14,2)`; **moneda:** `currency CHAR(3)` = `MXN` desde el inicio.
12. **Fechas:** de operación `DATE` (día calendario en México); eventos `TIMESTAMPTZ`; zona de negocio en `households.timezone = 'America/Mexico_City'`.
13. **`version INTEGER`** en toda tabla editable (concurrencia).
14. **Idempotencia** mediante `operation_requests` (sección I), no solo en movimientos.

## C.2 Diagrama entidad-relación — MVP (Fases 1 y 2)

```mermaid
erDiagram
  profiles ||--o{ household_members : "es"
  households ||--o{ household_members : "tiene"
  households ||--o{ household_invitations : "emite"
  households ||--o{ economic_owners : "define titulares"
  household_members ||--o| economic_owners : "es titular persona"
  economic_owners ||--o{ accounts : "es titular de"
  accounts |o--o{ accounts : "custodia guardada en"
  households ||--o{ categories : "define"
  households ||--o{ counterparties : "registra"
  households ||--o{ transactions : "contiene"
  transactions ||--|{ transaction_entries : "se compone de"
  accounts |o--o{ transaction_entries : "afecta"
  categories |o--o{ transaction_entries : "clasifica"
  economic_owners ||--o{ transaction_entries : "titular de la línea"
  households ||--o{ scheduled_items : "planea"
  scheduled_items ||--o{ scheduled_occurrences : "genera"
  scheduled_occurrences |o--o| transactions : "se confirma como"
  accounts ||--o| credit_card_details : "si es tarjeta"
  accounts ||--o{ card_cycles : "ciclos de corte"
  accounts ||--o{ installment_plans : "MSI"
  transactions ||--o| installment_plans : "compra original"
  accounts ||--o{ allocations : "apartados"
  accounts ||--o{ account_reconciliations : "conciliaciones"
  transactions ||--o{ attachments : "comprobantes"
  households ||--o{ operation_requests : "solicitudes"
  households ||--o{ audit_logs : "auditoría"
  profiles ||--o{ personal_exports : "exportaciones propias"
```

## C.3 Entidades del MVP

Columnas comunes, salvo indicación: `id uuid PK`, `household_id uuid FK`, `created_at`, `updated_at`, `version`. Todas las FK a tablas del espacio son **compuestas** (`household_id`, `x_id`).

### profiles
- 1 a 1 con `auth.users`. Campos: `id = auth.users.id`, `display_name`, `avatar_path null`, `locale 'es-MX'`.
- **Acceso:** cada quien lee y edita el suyo. Puede leer el perfil de las personas con quienes comparte o **compartió** un espacio, solo para mostrar nombres en el historial.

### households
- `name`, `timezone`, `base_currency 'MXN'`, `max_members 2`, `created_by`.

### household_members
- `user_id FK → profiles`, `role ('admin','member')`, `status ('active','left','removed')`, `joined_at`, `left_at null`, `left_reason null`.
- Único (`household_id`, `user_id`). Un trigger limita los miembros activos a `max_members`.
- **Sin inserciones directas:** solo `create_household` y `accept_invitation`.

### household_invitations
- `invited_email citext`, `token_hash`, `invited_by`, `status ('pending','accepted','revoked','expired')`, `expires_at` (7 días), `accepted_by null`, `accepted_at null`.

### economic_owners **[AJUSTE: entidad nueva]**
- **Propósito:** los titulares económicos del espacio.
- **Campos:** `kind ('member','shared','fund')`, `member_id null FK → household_members`, `fund_ref_type null ('tanda')`, `fund_ref_id null`, `display_name`, `status ('active','closed')`.
- **Restricciones:** `member` exige `member_id`; único por miembro. Un solo `shared` por espacio. `fund` exige referencia.
- **Creación:** automática. Al crear el espacio: titular A y "Fondo común". Al aceptar la invitación: titular B. Al crear una tanda: su fondo.
- **Responsables de un titular** (para permisos): `member` → esa persona; `shared` → ambas; `fund` → quien administra la tanda.

### counterparties
- `name`, `kind ('person','institution')`, `notes`, `archived_at`.

### accounts
- **Campos:** `name`, `kind`, `owner_id FK → economic_owners`, `currency`, `is_liquid boolean`, `held_in_account_id null` (solo custodia), `counterpart_owner_id null` (solo `owner_balance`), `counterparty_id null` (solo `external_balance`), `institution null`, `last4 null`, `is_system`, `archived_at null`, `created_by`.
- **Restricciones:** según `kind` (tabla siguiente). Una cuenta con saldo distinto de 0 no se archiva. `held_in_account_id` debe apuntar a una cuenta física (`cash`, `checking`, `savings`) de un titular persona o fondo común.

| `kind` | Saldo normal | Titular permitido | ¿Cuenta como disponible? | Uso |
|---|---|---|---|---|
| `cash` | activo | persona, común | sí | Efectivo |
| `checking` | activo | persona, común | sí | Débito / nómina |
| `savings` | activo | persona, común | según `is_liquid` (D7) | Ahorro |
| `credit_card` | pasivo | persona, común | no | Tarjeta de crédito |
| `loan` | pasivo | persona, común | no | Préstamo o crédito bancario |
| `owner_balance` | ± | cualquiera | no | Saldo con otro titular (sistema, espejo) |
| `external_balance` | ± | cualquiera | no | Saldo con una contraparte (préstamo a un amigo; saldo de un participante de tanda) |
| `custody_cash` | activo | fondo | no (es de terceros) | Dinero de una tanda guardado en una cuenta física |

- Las cuentas `owner_balance` se crean en pares, en la misma operación, y nunca se editan directamente.

### categories
- `name`, `kind`, `parent_id null`, `icon`, `color`, `is_system`, `archived_at`.

| `kind` | ¿Ingreso/gasto en reportes? | Ejemplos |
|---|---|---|
| `income` | Ingreso | Sueldo, ventas |
| `expense` | Gasto | Comida, renta, **Intereses y comisiones** (sistema) |
| `owner_transfer` (sistema) | No; sección aparte "Traspasos" | Aportación al fondo común, Retiro del fondo común, Apoyo entre personas |
| `opening_balance` (sistema) | No | Saldo inicial |
| `adjustment` (sistema) | No; sección aparte "Ajustes" | Ajuste por conciliación |

### transactions
- `type` (plantilla de captura): `income`, `expense`, `transfer`, `owner_contribution`, `owner_withdrawal`, `member_support`, `card_payment`, `card_charge` (intereses/comisiones), `loan_given`, `loan_received`, `loan_payment`, `settlement`, `paid_on_behalf`, `tanda_contribution`, `tanda_payout`, `custody_receipt`, `opening_balance`, `adjustment`.
- `operation_date date`, `recorded_at`, `recorded_by FK → household_members`, `paid_by_owner_id null`, `beneficiary_owner_id null`, `description`, `notes`, `status ('posted','void')`, `void_reason`, `voided_by`, `voided_at`, `replaces_transaction_id null`, `request_id uuid` (único por espacio; ver I).
- Enlaces opcionales: `scheduled_occurrence_id`, `installment_plan_id`, `agreement_id` (F3), `tanda_id` (F4), `shopping_trip_id` (F6, único).
- **Invariantes** (trigger diferido al confirmar la transacción de BD): ≥ 2 líneas; Σ total = 0; Σ por titular = 0; una sola moneda.

### transaction_entries
- `transaction_id`, `account_id null`, `category_id null`, `owner_id FK → economic_owners`, `amount numeric(14,2) ≠ 0`, `tanda_member_id null` (F4), `memo`.
- **Restricciones:** exactamente una de cuenta o categoría; si hay cuenta, `owner_id` = titular de la cuenta; las categorías `owner_transfer` solo en movimientos con ≥ 2 titulares.
- **Saldo de cuenta** = Σ líneas de movimientos `posted` (vista `account_balances`).

### scheduled_items / scheduled_occurrences
- **Ítem:** `direction ('inflow','outflow')`, `title`, `expected_amount`, `amount_is_estimate`, `owner_id` (quién recibe o paga), `planned_account_id null`, `category_id null`, `recurrence`, `starts_on`, `ends_on`, `source_type null ('agreement','tanda','debt')`, `source_id null`, `status`.
- **Ocurrencia:** `due_date`, `expected_amount`, `confirmed_amount` (Σ confirmado), `status ('pending','partial','confirmed','skipped')`, `version`. Único (`scheduled_item_id`, `due_date`).
- **Confirmación:** RPC que crea el movimiento real y actualiza la ocurrencia **en la misma transacción**, con idempotencia. Si se anula el movimiento, la ocurrencia vuelve a `pending`/`partial`.
- **Los pagos de tarjeta no son `scheduled_items`**: se derivan de `card_cycles` (G), para que nunca existan dos fuentes del mismo compromiso.

### credit_card_details **[AJUSTE: MVP]**
- `account_id` (único, tipo `credit_card`), `cutoff_day smallint (1–31)`, `due_rule ('days_after_cutoff','fixed_day')`, `due_value smallint`, `credit_limit null` (informativo), `annual_rate null` (F3).

### card_cycles **[AJUSTE: reemplaza `card_statements`]**
- `account_id`, `period_start date`, `cutoff_date date`, `due_date date`, `status ('open','closed','statement','paid','partial','overdue')`.
- Datos del estado de cuenta (nulos hasta registrarlo): `no_interest_payment`, `minimum_payment null`, `statement_balance null`, `statement_registered_at`, `statement_registered_by`.
- Único (`account_id`, `cutoff_date`). Se generan automáticamente a partir de `cutoff_day`. Si el corte cae en un día que el mes no tiene (31 en febrero), se usa el último día del mes. La fecha real del estado de cuenta, si difiere, la corrige el usuario.

### installment_plans (MSI) **[AJUSTE: versión mínima en MVP, D21]**
- `account_id` (tarjeta), `purchase_transaction_id null` (nulo si es un MSI que ya existía al empezar a usar la app), `description`, `total_amount`, `installments_count`, `installments_remaining_at_start`, `installment_amount`, `first_cutoff_date`, `status ('active','completed','cancelled')`.
- Mensualidades derivadas por función: cada una pertenece a un ciclo de corte. La última absorbe los centavos del redondeo (1,000 ÷ 3 → 333.33, 333.33, 333.34).

### allocations (apartados)
- `account_id`, `purpose ('savings_goal','commitment','emergency','other')`, `savings_goal_id null` (F5), `amount > 0`, `title`, `released_at null`.
- Al apartar: Σ apartados activos de la cuenta ≤ saldo propio de la cuenta. Si un gasto posterior deja el apartado por encima del saldo, se muestra una alerta suave.

### account_reconciliations
- `account_id`, `statement_date`, `statement_balance`, `system_own_balance`, `system_custody_balance`, `difference`, `adjustment_transaction_id null`, `reconciled_by`, `reconciled_at`.
- **Regla:** el saldo del banco se compara con **saldo propio + custodias guardadas en la cuenta**.

### attachments
- `storage_path` (`{household_id}/{entity_type}/{uuid}.{ext}`), `mime_type`, `size_bytes`, `sha256`, `entity_type`, `entity_id`, `uploaded_by`, `removed_at null`, `removed_by null`.
- No se borran desde la app: se marcan como retirados (los archivos físicos se depuran según N.6).

### operation_requests **[AJUSTE: entidad nueva, ver I]**
- `request_id uuid`, `actor_user_id`, `household_id null` (nulo en operaciones previas a la membresía), `operation text`, `payload_hash text`, `result jsonb`, `created_at`.
- PK (`actor_user_id`, `request_id`).

### audit_logs
- `id bigint`, `household_id`, `table_name`, `record_id`, `action`, `actor_member_id`, `actor_user_id`, `occurred_at`, `old_values jsonb`, `new_values jsonb`, `request_id null`.
- Solo inserción, mediante triggers.

### personal_exports **[AJUSTE: entidad nueva, ver L]**
- **No tiene `household_id` como dueño**, sino `user_id` (la persona que sale): `source_household_id`, `generated_at`, `cutoff_at`, `storage_path` (bucket privado `personal-exports/{user_id}/…`), `sha256`, `expires_at`, `downloaded_at null`.
- **Acceso:** solo la persona titular de la exportación.

## C.4 Entidades de fases posteriores

| Fase | Entidad | Relación con el núcleo |
|---|---|---|
| 3 | `debts` | 1 a 1 con una cuenta `loan`, `credit_card` o `external_balance`: acreedor, tasa, plazo, periodicidad, estado. Los pagos son movimientos con `debt_id`; **no hay tabla de pagos con importes propios** |
| 3 | `financial_agreements`, `agreement_parties`, `agreement_schedules`, `agreement_events` | El acuerdo **explica** un saldo entre titulares (`owner_balance`); su calendario genera `scheduled_items`; aceptaciones, rechazos, cambios y confirmaciones en `agreement_events`. Pagos y aportaciones = movimientos con `agreement_id` |
| 3 | MSI completo | Adelantos, cancelaciones y reestructuras sobre `installment_plans` |
| 4 | `tandas`, `tanda_members`, `tanda_turns`, `tanda_contributions`, `tanda_payouts`, `tanda_reconciliations` | Cada tanda crea su titular `fund`, su(s) cuenta(s) `custody_cash` y una cuenta `owner_balance`/`external_balance` por participante. Aportaciones y entregas esperadas = planeación; las reales = movimientos con `tanda_id` |
| 5 | `savings_goals`, `purchase_plans`, `purchase_scenarios` | Metas enlazadas a `allocations`; escenarios = fotos JSON, sin escritura en el libro |
| 6 | `pantry_categories`, `pantry_items`, `pantry_movements`, `shopping_lists`, `shopping_list_items`, `shopping_trips` | La visita enlaza **un** movimiento; sin importe contable propio |
| 7 | `financial_reminders`, `push_subscriptions`, `financial_checkins`, `assistant_logs` | Lectura del núcleo |

**No se crean como tabla:** `financial_periods` (las quincenas se calculan), `budgets` (fuera del MVP), `agreement_payments`, `agreement_contributions`, `debt_payments` con importes propios (duplicarían el dinero).

## C.5 Normalización

Tercera forma normal, con desnormalizaciones controladas: `household_id` repetido (RLS y FK compuestas) y fotos JSON en escenarios y cierres. Los saldos no se almacenan; si el volumen lo exigiera, se agregaría una tabla de saldos mantenida por trigger.

## C.6 Invariantes globales

Se verifican con triggers y, además, con una función `check_ledger_invariants()` que se ejecuta en las pruebas y después de cada restauración:

| # | Invariante |
|---|---|
| INV-1 | Cada movimiento suma 0 |
| INV-2 | Cada movimiento suma 0 por titular |
| INV-3 | Cada par de cuentas espejo `owner_balance` suma 0 |
| INV-4 | Para cada tanda: saldo de custodia = Σ saldos con participantes (con signo contrario); patrimonio del fondo = 0 |
| INV-5 | Las líneas con cuenta tienen el titular de la cuenta |
| INV-6 | Ninguna fila referencia otra de un espacio distinto |
| INV-7 | Cada ocurrencia confirmada tiene movimiento `posted` y Σ confirmado = importe confirmado |
| INV-8 | Cada compra con MSI está fuera de las "compras regulares" de su ciclo |

---

# D. SEGURIDAD — RESUMEN

El detalle está en J (funciones y pruebas), L (salida de integrantes) y N (respaldos).

## D.1 Autenticación
Correo y contraseña con verificación (D19). El registro abierto se desactiva después de crear las cuentas necesarias; las demás altas son solo por invitación.

## D.2 Membresías
Crear espacio → invitar → la otra persona verifica su correo → acepta (`accept_invitation`): token válido, vigente, de un solo uso, correo verificado igual al invitado, espacio con cupo. Todo con auditoría e idempotencia.

## D.3 RLS

- RLS activada en **todas** las tablas expuestas; una prueba automática lo comprueba.
- La regla base es `private.is_active_member(household_id)`: **solo miembros activos** leen datos del espacio.
- **Excepción controlada:** las exportaciones personales (`personal_exports`) pertenecen al usuario, no al espacio (L).

| Tabla | SELECT | INSERT / UPDATE / DELETE desde la app |
|---|---|---|
| `households` | miembro activo | solo RPC |
| `household_members`, `household_invitations` | miembro activo (invitaciones: admin) | solo RPC |
| `economic_owners` | miembro activo | solo RPC (automático) |
| `profiles` | propio + compañeros actuales o anteriores | UPDATE propio |
| `accounts`, `categories`, `counterparties` | miembro activo | solo RPC |
| `transactions`, `transaction_entries` | miembro activo | solo RPC |
| `scheduled_*`, `card_cycles`, `credit_card_details`, `installment_plans`, `allocations`, `account_reconciliations` | miembro activo | solo RPC |
| `attachments` | miembro activo | solo RPC |
| `operation_requests` | propio usuario | nadie (solo funciones) |
| `audit_logs` | miembro activo | nadie (solo triggers) |
| `personal_exports` | solo el usuario titular | nadie (solo función de exportación) |
| `storage.objects` bucket `attachments` | miembro activo del espacio de la carpeta | subir: miembro activo; borrar: nadie |
| `storage.objects` bucket `personal-exports` | solo el usuario de la carpeta | nadie |
| `realtime.messages` (canal `household:{id}`) | miembro activo | nadie |

**[AJUSTE]** En la versión 0.1 algunos catálogos aceptaban escritura directa con RLS. Ahora **toda** escritura pasa por RPC, para que la idempotencia y la validación sean uniformes. La única excepción es que cada persona puede actualizar su propio perfil.

## D.4 Matriz de permisos (pendiente de D1 y D2)

"Responsable de un titular": la persona, para su titular; ambas, para el fondo común; quien administra, para un fondo de tanda.

| Acción | Quien registró | Responsable del titular afectado | Otro miembro | Ex-miembro | Usuario ajeno |
|---|---|---|---|---|---|
| Ver datos del espacio | ✔ | ✔ | ✔ (D1) | ✘ (solo su exportación) | ✘ |
| Registrar en cuenta propia o común | ✔ | ✔ | ✔ (común) | ✘ | ✘ |
| Registrar en cuenta de la otra persona | ✔ con aviso | — | — | ✘ | ✘ |
| Editar / anular movimiento | ✔ | ✔ | ✘ (propone corrección) | ✘ | ✘ |
| Crear / editar cuenta | — | ✔ | ✘ (salvo cuentas comunes: ambos) | ✘ | ✘ |
| Aceptar / rechazar acuerdo (F3) | ✘ quien propone | ✔ contraparte | — | ✘ | ✘ |
| Confirmar pago recibido entre personas | ✘ quien paga | ✔ quien recibe | — | ✘ | ✘ |
| Movimientos de una tanda (F4) | — | ✔ administrador | ✘ (solo sus aportaciones) | ✘ | ✘ |
| Invitar, quitar miembros | admin (L) | — | — | ✘ | ✘ |
| Ver auditoría | ✔ | ✔ | ✔ | ✘ | ✘ |
| Editar auditoría | ✘ | ✘ | ✘ | ✘ | ✘ |

## D.5 Credenciales

| Elemento | Dónde vive | Nunca en |
|---|---|---|
| URL y clave publicable | `.env.local`, variables de Vercel `VITE_*` | — (son públicas por diseño; la protección es RLS) |
| Clave `service_role` / secreta | Panel de Supabase; secretos de Edge Functions; gestor de contraseñas | Frontend, repositorio, variables `VITE_*`, `.env.example` |
| Contraseña de la base | Gestor de contraseñas | Repositorio, documentos |
| Clave de cifrado de respaldos | Gestor de contraseñas (y una copia impresa en lugar seguro) | Junto a los respaldos |

`.gitignore` excluye `.env*` excepto `.env.example`. Antes de cada commit se revisa que no haya secretos; en la Fase 1 se propone una verificación automática.

## D.6 Archivos
Buckets privados; URL firmadas de 10 minutos; JPG/PNG/WEBP/HEIC/PDF; 5 MB máximo; compresión en el dispositivo; sin borrado desde la app.

---

# E. REGLAS CONTABLES

## E.1 Representación de cada tipo de operación

| Situación | Líneas (resumen) | ¿Ingreso/gasto? |
|---|---|---|
| Ingreso recibido | Cuenta + / Ingreso − | Ingreso |
| Gasto | Cuenta o tarjeta − (sale o crece la deuda) / Gasto + | Gasto |
| Transferencia entre cuentas del **mismo titular** | Origen − / Destino + | No |
| Persona → **fondo común** (aportación) | Cuenta persona − / Traspaso persona + / Traspaso común − / Cuenta común + | No (traspaso) |
| Fondo común → persona (retiro) | Inverso del anterior | No (traspaso) |
| Persona → persona: **préstamo** | Cuenta A − / Saldo A con B + / Cuenta B + / Saldo B con A − | No |
| Persona → persona: **pago de lo que se debía** | Inverso del préstamo | No |
| Persona → persona: **apoyo sin devolución** | Cuenta A − / Traspaso A + / Traspaso B − / Cuenta B + | No (traspaso) (D22) |
| Gasto compartido pagado por una persona, **con reembolso** | Cuenta A − / Gasto A + / Gasto B + / Saldo A con B + / Saldo B con A − | Gasto, repartido |
| Gasto del fondo común pagado por una persona, **como aportación** | Cuenta A − / Traspaso A + / Traspaso común − / Gasto común + | Gasto del fondo común |
| Gasto del fondo común pagado por una persona, **con reembolso del fondo** | Cuenta A − / Saldo A con común + / Saldo común con A − / Gasto común + | Gasto del fondo común |
| Pago de tarjeta | Cuenta − / Tarjeta + | No |
| Intereses o comisiones de tarjeta | Tarjeta − / Gasto "Intereses y comisiones" + | Gasto |
| Pago de una deuda de otra persona | Ver E.3, Op9 | No |
| Dinero de un tercero recibido en custodia | Custodia + / Saldo fondo con participante − (solo líneas del fondo) | No |
| Aportación propia a un fondo de terceros | Cuenta persona − / Saldo persona con fondo + / Custodia + / Saldo fondo con persona − | No |
| Entrega de un fondo a un tercero | Custodia − / Saldo fondo con participante + | No |
| Entrega de un fondo a una persona del espacio | Custodia − / Saldo fondo con persona + / Cuenta persona + / Saldo persona con fondo − | No |
| Saldo inicial | Cuenta ± / "Saldo inicial" ∓ | No |
| Ajuste por conciliación | Cuenta ± / "Ajuste" ∓ | No (sección "Ajustes") |

## E.2 Por qué el cuadre por titular corrige la versión 0.1

En la versión 0.1, una aportación de A a la cuenta común quedaba así: Débito A −1,000 (A) / Cuenta común +1,000 (común). Por titular, A sumaba −1,000 y el fondo común +1,000: **no cuadraba**. El dinero cambiaba de dueño sin explicación.

**Corrección:** dos líneas de traspaso, una de cada titular, que explican el cambio de dueño sin generar ingreso ni gasto:

| Línea | Titular | Importe |
|---|---|---|
| Débito A | A | −1,000 |
| Traspaso: Aportación al fondo común | A | +1,000 |
| Traspaso: Aportación al fondo común | Común | −1,000 |
| Cuenta común | Común | +1,000 |
| **Suma por titular** | A: 0 · Común: 0 · Total: 0 | ✔ |

En los reportes de A aparece "Aportaste $1,000 al fondo común" (sección Traspasos), no como gasto. Así se responde "¿cuánto aportó cada persona?".

## E.3 Escenario completo con saldos resultantes

**Titulares:** A, B, Común (C), Tanda (T). **Contraparte:** Juan (participante de la tanda).
**Cuentas:**

| Código | Cuenta | Titular | Tipo |
|---|---|---|---|
| DA | Débito A | A | checking |
| EA | Efectivo A | A | cash |
| TA | Tarjeta A (corte día 5, límite día 25) | A | credit_card |
| SAB | A: saldo con B | A | owner_balance |
| SAT | A: saldo con la tanda | A | owner_balance |
| DB | Débito B | B | checking |
| PB | Préstamo bancario B | B | loan |
| SBA | B: saldo con A | B | owner_balance |
| SBT | B: saldo con la tanda | B | owner_balance |
| CC | Cuenta común | C | checking |
| CT | Caja de la tanda (guardada en DA) | T | custody_cash |
| STA | Tanda: saldo con A | T | owner_balance |
| STB | Tanda: saldo con B | T | owner_balance |
| STJ | Tanda: saldo con Juan | T | external_balance |

> Este escenario se verificó numéricamente: las 16 operaciones suman 0 en total y por titular, los saldos espejo suman 0 y el patrimonio final de cada titular coincide con el cálculo independiente por flujos.

**Op0 — Saldos iniciales (1 dic).** Categoría "Saldo inicial" (no es ingreso).

| Línea | Titular | Importe |
|---|---|---|
| DA | A | +20,000 |
| Saldo inicial | A | −20,000 |
| EA | A | +1,000 |
| Saldo inicial | A | −1,000 |
| DB | B | +15,000 |
| Saldo inicial | B | −15,000 |
| PB | B | −5,000 |
| Saldo inicial | B | +5,000 |

Saldos: DA 20,000 · EA 1,000 · DB 15,000 · PB −5,000 (B debe 5,000).

**Op1 — A pasa $1,000 de débito a efectivo (2 dic). Caso 1.**

| Línea | Titular | Importe |
|---|---|---|
| DA | A | −1,000 |
| EA | A | +1,000 |

Saldos: DA 19,000 · EA 2,000. Sin ingreso ni gasto. ✔

**Op2 y Op3 — Cada persona aporta $6,000 a la cuenta común (3 dic).** (Op3 es igual con DB y titular B.)

| Línea | Titular | Importe |
|---|---|---|
| DA | A | −6,000 |
| Traspaso: aportación | A | +6,000 |
| Traspaso: aportación | C | −6,000 |
| CC | C | +6,000 |

Saldos tras Op3: DA 13,000 · DB 9,000 · CC 12,000.

**Op4 — Renta $8,000 desde la cuenta común (5 dic).**

| Línea | Titular | Importe |
|---|---|---|
| CC | C | −8,000 |
| Gasto: Renta | C | +8,000 |

Saldos: CC 4,000.

**Op5 — A paga súper compartido $1,200 con su tarjeta, mitad y mitad, B reembolsará (20 dic).**

| Línea | Titular | Importe |
|---|---|---|
| TA | A | −1,200 |
| Gasto: Súper | A | +600 |
| Gasto: Súper | B | +600 |
| SAB | A | +600 |
| SBA | B | −600 |

Saldos: TA −1,200 · SAB +600 (B le debe 600) · SBA −600.

*Variante (no aplicada a los saldos): si fuera gasto del fondo común pagado como aportación de A:* TA −1,200 (A) / Traspaso +1,200 (A) / Traspaso −1,200 (C) / Gasto Súper +1,200 (C).

**Op6 — A paga su tarjeta $1,200 desde débito (28 dic). Caso 3.**

| Línea | Titular | Importe |
|---|---|---|
| DA | A | −1,200 |
| TA | A | +1,200 |

Saldos: DA 11,800 · TA 0. Gasto total de la compra: **$1,200** (600 de A + 600 de B), no $2,400. ✔

**Op7 — Ingreso de B: esperado $12,000, llegan $11,800 (31 dic). Caso 2.**
Mientras estaba esperado: **sin líneas**; DB seguía en 9,000. ✔ Al confirmar:

| Línea | Titular | Importe |
|---|---|---|
| DB | B | +11,800 |
| Ingreso: Sueldo | B | −11,800 |

Saldos: DB 20,800. La ocurrencia queda `confirmed` con diferencia −200 visible en la planeación.

**Op8 — B le paga a A los $600 (2 ene).**

| Línea | Titular | Importe |
|---|---|---|
| DB | B | −600 |
| SBA | B | +600 |
| DA | A | +600 |
| SAB | A | −600 |

Saldos: DB 20,200 · DA 12,400 · SAB 0 · SBA 0.

**Op9 — A liquida con su tarjeta el préstamo bancario de B, $5,000 (3 ene). Caso 5.**

| Línea | Titular | Importe |
|---|---|---|
| TA | A | −5,000 |
| SAB | A | +5,000 |
| SBA | B | −5,000 |
| PB | B | +5,000 |

Saldos: TA −5,000 (deuda bancaria de A) · SAB +5,000 (B le debe a A) · PB 0. **Dos obligaciones distintas.** ✔ En la Fase 3, este saldo se explica con un acuerdo en estado "Por definir".

**Op10 — A presta $3,000 a B (4 ene). Caso 4.**

| Línea | Titular | Importe |
|---|---|---|
| DA | A | −3,000 |
| SAB | A | +3,000 |
| DB | B | +3,000 |
| SBA | B | −3,000 |

Saldos: DA 9,400 · DB 23,200 · SAB +8,000 · SBA −8,000. Ni ingreso ni gasto. ✔

**Tanda (Caso 6):** A la administra; participan Juan, A y B con $1,000 por ronda; cada turno recibe $3,000; ronda 1 para Juan. El dinero de la tanda se guarda en DA.

**Op11 — Juan entrega $1,000 que A deposita en su débito (6 ene).**

| Línea | Titular | Importe |
|---|---|---|
| CT (guardada en DA) | T | +1,000 |
| STJ | T | −1,000 |

**No hay líneas de A**: el dinero es de la tanda. DA (propio) sigue en 9,400; el banco de A muestra 10,400 = 9,400 propios + 1,000 de la tanda. ✔

**Op12 — A aporta $1,000 propios (6 ene). Corrección del ejemplo de la versión 0.1.**

| Línea | Titular | Importe |
|---|---|---|
| DA | A | −1,000 |
| SAT | A | +1,000 |
| CT (guardada en DA) | T | +1,000 |
| STA | T | −1,000 |

Saldos: DA 8,400 · SAT +1,000 (la tanda le debe a A su turno) · CT 2,000. Banco físico: 8,400 + 2,000 = **10,400, sin cambio**, porque el dinero no salió del banco. Pero ahora 1,000 de esos pesos son de la tanda y el disponible de A baja 1,000. ✔

> **Error corregido:** en la versión 0.1, la aportación propia no reducía el saldo propio de A. Usaba un titular "A (custodia)" que no existía en el modelo y una obligación de A consigo misma. Ahora la tanda es un titular independiente, el dinero de A pasa a la tanda de forma explícita y el banco físico cuadra.

**Op13 — B aporta $1,000 desde su débito al banco de A (6 ene).**

| Línea | Titular | Importe |
|---|---|---|
| DB | B | −1,000 |
| SBT | B | +1,000 |
| CT (guardada en DA) | T | +1,000 |
| STB | T | −1,000 |

Saldos: DB 22,200 · CT 3,000. Banco físico de A: 8,400 + 3,000 = 11,400 (entraron los 1,000 de B). El disponible de A **no** sube. ✔

**Op14 — Entrega del turno a Juan, $3,000 desde el banco de A (7 ene).**

| Línea | Titular | Importe |
|---|---|---|
| CT | T | −3,000 |
| STJ | T | +3,000 |

Saldos: CT 0 · STJ +2,000 (Juan debe 2 aportaciones futuras). Banco físico de A: 8,400. ✔

**Op15 — A compra $6,000 a 6 MSI con su tarjeta (7 ene).**

| Línea | Titular | Importe |
|---|---|---|
| TA | A | −6,000 |
| Gasto: Electrónica | A | +6,000 |

Se crea un plan MSI de 6 × 1,000, con primera mensualidad en el corte del 5 de febrero. Saldos: TA −11,000.

### Saldos finales y verificación

| Titular | Cuenta | Saldo | Lectura |
|---|---|---|---|
| A | DA | 8,400 | |
| A | EA | 2,000 | |
| A | TA | −11,000 | Debe 11,000 a la tarjeta (5,000 del corte + 6,000 MSI) |
| A | SAB | +8,000 | B le debe 8,000 |
| A | SAT | +1,000 | La tanda le debe su turno |
| | **Patrimonio A** | **8,400** | 21,000 inicial − 6,000 aportación − 600 súper − 6,000 MSI ✔ |
| B | DB | 22,200 | |
| B | PB | 0 | Préstamo bancario liquidado |
| B | SBA | −8,000 | Le debe 8,000 a A |
| B | SBT | +1,000 | La tanda le debe su turno |
| | **Patrimonio B** | **15,200** | 10,000 inicial − 6,000 aportación − 600 súper + 11,800 sueldo ✔ |
| C | CC | 4,000 | |
| | **Patrimonio común** | **4,000** | 12,000 aportado − 8,000 renta ✔ |
| T | CT | 0 | |
| T | STA / STB / STJ | −1,000 / −1,000 / +2,000 | Debe turno a A y B; Juan le debe 2,000 |
| | **Patrimonio tanda** | **0** | Un fondo de terceros nunca tiene patrimonio propio ✔ |

**Comprobaciones:** espejos SAB + SBA = 0, SAT + STA = 0, SBT + STB = 0 ✔. Total del hogar (A + B + C) = 27,600 = 31,000 inicial + 11,800 ingresos − 15,200 gastos (8,000 renta + 1,200 súper + 6,000 MSI) ✔. Aportaciones, préstamos, transferencias y la tanda no alteran el total consolidado ✔.

## E.4 Ingresos esperados
Viven en `scheduled_occurrences`. No generan líneas. Al confirmar, se registra el importe real; la diferencia contra lo esperado queda visible.

## E.5 Transferencias entre personas
La app **pregunta qué es**: "Le presté", "Le pagué lo que le debía", "Aportación al fondo común" o "Apoyo / regalo". Nunca se asume ingreso ni gasto (Documento Maestro, Módulo 2). El apoyo entre personas es un traspaso de patrimonio (D22).

## E.6 Tarjetas
Ver G.

## E.7 Préstamos
- **Desembolso** (cuenta +, deuda −), **obligación** (saldo de la deuda) y **pagos** (deuda +, cuenta −) son líneas distintas.
- Los intereses se registran como gasto cuando se conocen (D8).
- Entre personas, la obligación es el saldo espejo.

## E.8 Deudas pagadas por otra persona
Ver Op9: la deuda original baja, nace la deuda de quien pagó con su tarjeta y queda el saldo entre personas.

## E.9 Gastos compartidos
El sistema permite las tres modalidades de E.1. **D3** define cuál es la predeterminada y cómo se reparte.

## E.10 Tandas
- El fondo nunca tiene patrimonio propio (INV-4).
- **Faltantes cubiertos por quien administra:** registro explícito, nunca en silencio. Ejemplo: Pedro (contraparte) no aporta y A pone $1,000 por él. La tanda registra la aportación de Pedro y Pedro le queda debiendo a A:

  | Línea | Titular | Importe |
  |---|---|---|
  | DA | A | −1,000 |
  | A: saldo con Pedro (`external_balance`) | A | +1,000 |
  | CT (guardada en DA) | T | +1,000 |
  | Tanda: saldo con Pedro (`external_balance`) | T | −1,000 |

  Por titular: A 0 · T 0. El disponible de A baja 1,000 y aparece "Pedro te debe $1,000".
- **Conciliación de la tanda:** esperado vs recibido vs entregado vs custodia, por ronda y participante.
- **Conciliación bancaria:** el saldo del banco de A se compara con saldo propio + custodias guardadas en esa cuenta.

## E.11 Despensa
La visita se enlaza a un movimiento (restricción única); no tiene importe contable propio. El desperdicio requiere confirmación.

## E.12 Simulaciones
Funciones SQL `STABLE` (de solo lectura) que reciben cambios hipotéticos y devuelven la proyección. Un solo motor para Planeación (Módulo 3) y Simulador (Módulo 7). Solo guardan algo si el usuario pide guardar el escenario (`purchase_scenarios`, F5).

## E.13 Ediciones y anulaciones (D10)
- Se puede editar mientras la cuenta no tenga una conciliación posterior a la fecha del movimiento. La edición reemplaza las líneas en una sola operación, valida los invariantes, incrementa `version` y queda en auditoría.
- Después de conciliar: anular y crear un reemplazo enlazado (`replaces_transaction_id`).
- Anular un movimiento enlazado a una ocurrencia la regresa a pendiente; si está enlazado a un plan MSI, el plan pasa a `cancelled`.

---

# F. DISPONIBILIDAD FINANCIERA

## F.1 Indicadores

Notación: **O** = conjunto de titulares de la vista ("Yo" = {A}; "Fondo común" = {C}; "Juntos" = {A, B, C}). **h** = fecha límite del horizonte. **hoy** = fecha actual en hora de México.

| Indicador | Nombre en pantalla | Fórmula |
|---|---|---|
| **Saldo real** | "Tienes" | Σ saldos de cuentas con titular ∈ O y `kind ∈ {cash, checking}` o `savings` con `is_liquid` |
| **Apartado** | "Apartado" | Σ apartados activos sobre esas cuentas |
| **Dinero de terceros** | "De otros (en tu cuenta)" | Σ `custody_cash` guardadas en cuentas de O. **Informativo**: no se resta porque ya **no** está en el saldo real (pertenece al fondo) |
| **Comprometido (hasta h)** | "Para pagos antes de tu próximo ingreso" | Σ pendiente de compromisos con titular ∈ O y `due_date ≤ h` (incluye vencidos), **excluyendo** compromisos cuyo acreedor también ∈ O |
| **Disponible hasta h** | "Puedes usar" | Saldo real − Apartado − Comprometido |
| **Ingresos esperados (hasta h′)** | "Esperas recibir" | Σ ocurrencias `inflow` pendientes con titular ∈ O |
| **Proyectado a una fecha d** | "Te quedarían" (marcado como estimado) | Saldo real − Apartado + Σ ingresos esperados ≤ d − Σ compromisos ≤ d |
| **Deuda total** | "Debes en total" | Σ saldos negativos de `credit_card`, `loan`, `external_balance` y `owner_balance` con titulares fuera de O. Informativo |
| **Te deben** | "Te deben" | Σ saldos positivos de `owner_balance`/`external_balance` con titulares fuera de O. **No cuenta como disponible** hasta cobrarse |
| **Crédito disponible en tarjetas** | "Crédito sin usar" | Límite − deuda. **Nunca suma al disponible** (D5) |

**Compromisos que se consideran** (todos de la capa de planeación):
1. Ocurrencias `outflow` pendientes (`scheduled_occurrences`): pagos fijos, aportaciones de tanda, reembolsos con fecha.
2. Un compromiso por cada ciclo de tarjeta con pago pendiente (G).
3. Pagos de deudas programados (F3).

Lo que **no** se considera compromiso:
- Saldos entre personas sin fecha ("Por definir").
- La deuda total de la tarjeta que vence en ciclos futuros: aparece como compromiso de su ciclo, no antes.

**Horizonte h** (D4, recomendado):
- Vista "Yo": fecha del próximo ingreso esperado de esa persona, **incluyendo ese día** (el ingreso puede llegar tarde y un pago del mismo día debe estar cubierto).
- Vista "Juntos" y "Fondo común": fin de la quincena actual.
- Si no hay ingreso esperado registrado: fin de la quincena, con el aviso "No tienes un ingreso registrado; calculamos hasta el fin de la quincena".

**Quincenas:** del 1 al 15 y del 16 al último día real del mes, calculadas con la fecha de México.

## F.2 Casos de prueba con cifras

Estado: saldos finales de E.3, **hoy = 8 de enero de 2027**. Datos de planeación adicionales:
- Ingreso esperado de A: $10,000 el 15 de enero; siguiente, el 31 de enero.
- Ingreso esperado de B: $12,000 el 15 de enero.
- Pagos fijos de A: Internet $600 (10 de enero), Gimnasio $500 (14 de enero).
- Tanda con rondas mensuales: aportación de $1,000 de A y de B el 14 de enero (ronda 2) y el 14 de febrero (ronda 3). En la Fase 2, antes de que exista el módulo de tandas, esta aportación se prueba como un pago programado genérico.
- Renta del fondo común: $8,000 el 5 de febrero.
- Apartado de A: "Emergencias" $2,000 en DA.
- Estado de cuenta de TA, corte del 5 de enero: pago para no generar intereses $5,000, fecha límite 25 de enero. Límite de crédito: $30,000.
- B le debe a A $8,000, sin fecha ("Por definir").

| ID | Caso | Cálculo | Resultado esperado |
|---|---|---|---|
| DSP-01 | Saldo real de A | DA 8,400 + EA 2,000 | **10,400** |
| DSP-02 | Comprometido de A hasta el 15 de enero | 600 + 500 + 1,000 (tanda). La tarjeta vence el 25: fuera | **2,100** |
| DSP-03 | Disponible de A hasta el 15 de enero | 10,400 − 2,000 − 2,100 | **6,300** |
| DSP-04 | Proyectado de A al 15 de enero, después de su ingreso | 6,300 + 10,000 (estimado) | **16,300** |
| DSP-05 | Proyectado de A al 31 de enero, antes de su segundo ingreso | 16,300 − 5,000 (tarjeta, 25 de enero) | **11,300** |
| DSP-06 | El ingreso esperado no cambia el saldo real | Saldo real de A antes y después de registrar el esperado | **10,400 en ambos** |
| DSP-07 | "Te deben" no es disponible | B debe 8,000 a A | Te deben 8,000; disponible **6,300** sin cambio |
| DSP-08 | Crédito disponible no es disponible | 30,000 − 11,000 = 19,000 | Crédito sin usar 19,000; disponible **6,300** sin cambio |
| DSP-09 | Fondos de terceros no son disponibles | En el estado posterior a Op13: banco físico de A 11,400 | Saldo real de A = **8,400 + 2,000 = 10,400**; "De otros en tu cuenta" 3,000 |
| DSP-10 | Saldo real y disponible de B hasta el 15 de enero | 22,200; comprometido 1,000 (tanda); la deuda con A sin fecha no cuenta | Saldo real **22,200**; disponible **21,200** |
| DSP-11 | Vista "Juntos" hasta el 15 de enero | Saldo real 10,400 + 22,200 + 4,000 = 36,600; apartado 2,000; comprometido 2,100 + 1,000 = 3,100 | **31,500**. La deuda B→A no aparece (es interna) |
| DSP-12 | Compromiso vencido | El pago de Internet no se confirma y hoy es 11 de enero | Sigue en comprometido como "vencido"; disponible no aumenta |
| DSP-13 | Compromiso el mismo día del ingreso | Un pago de $300 el 15 de enero | Se incluye en el comprometido hasta el 15 → disponible 6,000 |
| DSP-14 | Fechas límite de quincena | 15 de enero 23:30 hora México (16 de enero 05:30 UTC); 28 y 29 de febrero; 31 de diciembre | Pertenecen a la quincena 1–15, 16–28/29 y 16–31 respectivamente |

---

# G. TARJETAS DE CRÉDITO (MVP) **[APROBADO en el MVP; detalle ajustado]**

## G.1 Información indispensable en el MVP

| Dato | ¿Obligatorio? | Para qué |
|---|---|---|
| Nombre, titular | Sí | Identificar |
| Día de corte | Sí | Generar ciclos |
| Regla de fecha límite (días después del corte o día fijo) | Sí | Fecha del compromiso |
| Saldo actual al empezar | Sí, desglosado en: saldo del último corte pendiente de pago, compras del ciclo actual y **MSI vigentes** (descripción, mensualidad, mensualidades restantes) | Evitar que los MSI que ya existían se traten como compras regulares que se pagan completas en el siguiente corte |
| Estado de cuenta de cada ciclo: pago para no generar intereses y fecha límite | Muy recomendado (la app lo pide después de cada corte) | Reemplaza la estimación con la cifra del banco |
| Pago mínimo, saldo al corte | Opcional | Información |
| Límite de crédito, últimos 4 dígitos, banco | Opcional | Información |
| Tasa, comisiones, CAT | No (Fase 3) | Simulaciones de deuda |

## G.2 Ciclos y compromiso único por ciclo

Cada ciclo `[period_start, cutoff_date]` produce **exactamente un** compromiso "Pago tarjeta X — corte {fecha}", con vencimiento en `due_date`. Su importe pendiente se calcula así:

**Si el estado de cuenta está registrado:**
> Pendiente = `no_interest_payment` − pagos aplicados a este ciclo (mínimo 0)

**Si no está registrado (estimación, marcada "estimado"):**
> Pendiente = (compras regulares del ciclo − devoluciones del ciclo) + intereses/comisiones registrados en el ciclo + **mensualidades MSI que caen en este ciclo** + saldo no pagado de ciclos anteriores − pagos aplicados a este ciclo (mínimo 0)

donde **compras regulares** = cargos de la tarjeta en el ciclo **sin** `installment_plan_id`.

**Aplicación de pagos:** un pago a la tarjeta se aplica primero al ciclo con estado de cuenta más antiguo pendiente y el excedente al ciclo abierto. Si un pago no alcanza a cubrir un estado de cuenta, la diferencia aparece como "saldo pendiente anterior" en el siguiente ciclo. Los intereses que eso genere se registrarán cuando aparezcan en el siguiente estado de cuenta: no se calculan.

**Ciclos futuros:** solo existen como compromiso si tienen mensualidades MSI pendientes (estimación = mensualidades del ciclo).

## G.3 Por qué no se duplican los MSI

1. La compra MSI se registra completa en el libro (la deuda real con el banco es de $6,000), pero **no** entra en "compras regulares": sus mensualidades entran ciclo por ciclo.
2. Las mensualidades **no son compromisos independientes**: son un componente del compromiso único del ciclo.
3. Cuando se registra el estado de cuenta, **su cifra reemplaza toda la estimación** del ciclo. La mensualidad ya viene incluida en el "pago para no generar intereses" del banco y no se vuelve a sumar.
4. Restricción única (`account_id`, `cutoff_date`) en `card_cycles`: no puede haber dos compromisos del mismo ciclo.

## G.4 Casos de prueba de tarjetas

Tarjeta TA del escenario E.3 (corte el 5, límite el 25).

| ID | Caso | Resultado esperado |
|---|---|---|
| TC-01 | Ciclo 6 dic–5 ene **sin** estado de cuenta: súper 1,200 (pagado el 28 dic) + pago de deuda de B 5,000 | Estimado = 1,200 + 5,000 − 1,200 = **5,000**, vence el 25 de enero |
| TC-02 | Se registra el estado de cuenta del 5 de enero: pago para no generar intereses 5,000 | Compromiso = **5,000** (del banco); la estimación desaparece |
| TC-03 | Ciclo 6 ene–5 feb, solo con la compra MSI de 6,000 | Estimado = 0 regulares + 1,000 mensualidad = **1,000**, no 6,000 ni 7,000 |
| TC-04 | Igual que TC-03, más una compra regular de 800 el 20 de enero | Estimado = **1,800** |
| TC-05 | Se registra el estado de cuenta del 5 de febrero con 1,800 | Compromiso = **1,800**; la mensualidad no se suma otra vez |
| TC-06 | Ciclos de marzo a julio | Un compromiso estimado de **1,000** cada uno; ninguno en agosto |
| TC-07 | Pago parcial de 2,000 el 20 de enero sobre el estado de cuenta de 5,000 | Pendiente **3,000** |
| TC-08 | Pago de 6,000 sobre el estado de cuenta de 5,000 | Estado de cuenta cubierto; 1,000 de excedente reduce el ciclo abierto |
| TC-09 | MSI de 1,000 a 3 meses | Mensualidades 333.33, 333.33, **333.34** |
| TC-10 | MSI que ya existía al empezar: 4 mensualidades restantes de 500 | 4 compromisos de 500; el saldo de esos MSI no aparece como compra regular |
| TC-11 | Gasto total del periodo con compra + pago de tarjeta | Solo la compra cuenta como gasto (Caso 3) |
| TC-12 | Corte el día 31 en febrero | El ciclo corta el 28 (o el 29 en año bisiesto) |
| TC-13 | Anulación de la compra MSI | El plan pasa a `cancelled` y desaparecen sus mensualidades futuras |

---

# H. EXPERIENCIA DE USUARIO

## H.1 Navegación

Móvil: **Inicio · Movimientos · (+) · Planeación · Más**. **Deudas** entra a la barra en la Fase 3. Escritorio: barra lateral con todos los módulos y el botón "Registrar" siempre visible.

## H.2 MVP indispensable vs. posterior

| Funcionalidad | MVP (F1–F2) | Posterior |
|---|---|---|
| Cuentas individuales, espacio, invitación, salida con exportación | ✔ (exportación: final de F2) | |
| Titulares: personas y fondo común; cuenta común y aportaciones | ✔ | Fondos de terceros (F4) |
| Cuentas de dinero, préstamos simples (saldo) | ✔ | Detalle de deuda (F3) |
| Tarjetas: ciclos, estado de cuenta, compromiso por ciclo | ✔ **[APROBADO]** | Tasas, simulaciones de deuda (F3) |
| MSI mínimo (alta, mensualidades, MSI existentes al empezar) | ✔ **[AJUSTE, D21]** | Adelantos y reestructuras (F3) |
| Saldo "entre nosotros" (préstamos, reembolsos, pagos por cuenta del otro) | ✔ **[APROBADO]** | Acuerdos formales con aceptación (F3) |
| Movimientos, transferencias, traspasos, pagos de tarjeta | ✔ | |
| Ingresos esperados, pagos programados, quincenas, calendario | ✔ | |
| Disponible, comprometido, proyectado | ✔ | |
| Apartados | ✔ | Metas completas (F5) |
| Conciliación | ✔ | |
| Auditoría visible, idempotencia, tiempo real | ✔ | |
| Comprobantes | Final de F2 | |
| PWA instalable | ✔ | Notificaciones (F7) |
| Acuerdos, aceptación, "Por definir" | | F3 |
| Tandas | | F4 |
| Metas, simulador completo, pausa de 24 h | "¿Qué pasa si…?" mínimo | F5 |
| Despensa | | F6 |
| Asistente, recordatorios, cierre semanal | | F7 |

## H.3 Captura rápida (10–15 s)

1. **+** → Gasto / Ingreso / Pasé dinero / Pagué tarjeta / Más…
2. Importe (teclado numérico grande).
3. Cuenta (la última usada, preseleccionada).
4. Categoría (las 6 más usadas).
5. Guardar.

Opcionales y prellenados: fecha, "¿de quién es?" (el titular de la cuenta), "dividir", "a meses". "Pasé dinero" a otra persona o al fondo común pregunta **qué es** (E.5). Confirmación con "Deshacer" durante 5 segundos (anula; no borra).

## H.4 Dashboard

"Puedes usar hasta el 15 de enero: **$6,300**" → desglose al tocar: Tienes $10,400 · Apartado $2,000 · Pagos antes del 15: $2,100. Debajo: próximo ingreso (esperado), próximos pagos, "Te quedarían ~$11,300 al 31 (estimado)", "Entre ustedes: B te debe $8,000", y si aplica: "En tu Débito hay $3,000 de la tanda". Selector **Yo / B / Juntos / Fondo común**.

## H.5 Lenguaje
Sin juicios ni alarmas. Términos técnicos solo en "¿Qué significa?". Los errores explican qué pasó y qué hacer.

---

# I. SINCRONIZACIÓN, CONCURRENCIA E IDEMPOTENCIA

## I.1 Realtime
Canal privado `household:{id}` autorizado por RLS sobre `realtime.messages` (solo miembros activos). Un trigger emite un aviso pequeño (tabla, id, versión) sin importes. La app invalida las consultas afectadas y vuelve a pedirlas. Alternativa técnica equivalente si fuera necesaria: "Postgres Changes" filtrado por `household_id`.

## I.2 Desconexiones
- Indicador: Sincronizado / Reconectando / Sin conexión.
- Al reconectar o al volver a primer plano: se vuelve a pedir todo lo visible.
- Sin conexión: solo lectura de lo ya cargado ("Datos de hace X min"); las operaciones se desactivan. Nada se presenta como registrado si no lo confirmó el servidor.

## I.3 Concurrencia
Control optimista con `version`: la RPC actualiza solo si la versión coincide (`SELECT … FOR UPDATE` + comparación). Si no coincide, devuelve "conflicto" con la versión actual y la app muestra ambas. Las operaciones de varias tablas se hacen en una sola transacción de base de datos.

## I.4 Idempotencia de todas las operaciones críticas **[AJUSTE]**

**Operaciones cubiertas:** todas las RPC que cambian datos, entre ellas: crear espacio, invitar, aceptar invitación, salir o quitar miembro, crear/editar/archivar cuentas, categorías y contrapartes, registrar/editar/anular movimientos, confirmar u omitir ocurrencias, crear/editar programaciones, registrar estado de cuenta, crear MSI, apartar/liberar, conciliar, adjuntar/retirar comprobantes, generar exportación; y en fases posteriores: acuerdos (proponer, aceptar, rechazar, confirmar pago), tandas (aportación, entrega, conciliación), metas y despensa.

**Dónde se guarda el identificador:**

| Lugar | Contenido |
|---|---|
| Cliente | Al iniciar una operación (abrir el formulario o el primer toque de "Aceptar"), la app genera `request_id` (UUID v4) y lo guarda en memoria y en `sessionStorage` junto con el contenido enviado, hasta recibir respuesta definitiva |
| Servidor: `operation_requests` | PK (`actor_user_id`, `request_id`), `operation`, `payload_hash` (SHA-256 del contenido normalizado), `household_id`, `result jsonb` (respuesta completa: ids, versiones, estado), `created_at` |
| Servidor: tabla de negocio | Donde aplica, copia de `request_id` (por ejemplo `transactions.request_id`, único por espacio) como segunda barrera y para trazabilidad en auditoría |

**Algoritmo dentro de cada RPC (una sola transacción de base de datos):**

1. Validar identidad, membresía y permisos (J.2).
2. `INSERT INTO operation_requests … ON CONFLICT DO NOTHING`.
   - **Insertó:** continúa.
   - **Ya existía:** si `operation` y `payload_hash` coinciden → devuelve `{status: "replayed", result}` guardado **sin ejecutar nada**. Si no coinciden → error `IDEMPOTENCY_KEY_REUSED`.
3. Ejecutar la operación.
4. Guardar `result` en la fila de `operation_requests`.
5. Confirmar la transacción y devolver `{status: "created", result}`.

**Propiedades:**
- Si la operación falla, la fila de `operation_requests` se revierte con ella: un reintento la ejecuta desde cero. No quedan estados "a medias".
- Si dos reintentos llegan al mismo tiempo, el índice único hace esperar al segundo hasta que el primero termina, y el segundo recibe el resultado guardado.
- El cliente no cambia de `request_id` mientras el contenido no cambie. Si la respuesta nunca llegó y el usuario modifica el formulario, la app primero consulta `get_operation_result(request_id)`. Si la operación se había aplicado, muestra el resultado en lugar de crear otra.
- Las ediciones con `version` también pasan por el registro. Un reintento de una edición ya aplicada devuelve su resultado, no un falso "conflicto".
- **Retención:** indefinida en el MVP (volumen mínimo para 2 usuarios). Si crece, se depuran filas de más de 90 días.
- **Archivos:** la ruta del archivo incluye un UUID generado por el cliente; subir de nuevo la misma ruta con el mismo SHA-256 se trata como éxito. El registro en `attachments` va por RPC idempotente.

**Duplicados humanos (no técnicos):** aviso suave si hay un movimiento muy parecido (mismo importe, cuenta y fecha) registrado en los últimos minutos por cualquiera de las dos personas.

---

# J. SEGURIDAD DE FUNCIONES Y PRUEBAS DE AISLAMIENTO **[AJUSTE]**

## J.1 Tipos de función

| Tipo | Uso | Funciones |
|---|---|---|
| `SECURITY INVOKER` (por defecto) | Lecturas y cálculos; RLS aplica | `get_dashboard`, `get_projection`, `simulate_*`, vistas con `security_invoker = true` |
| `SECURITY DEFINER` | Solo cuando el usuario necesita algo que RLS no le permite directamente | Escrituras RPC (porque el rol `authenticated` no tiene INSERT/UPDATE/DELETE en tablas financieras), `create_household`, `accept_invitation`, triggers de auditoría y Realtime, auxiliares de RLS (`private.is_active_member`) |

## J.2 Controles obligatorios de cada función `SECURITY DEFINER`

| # | Control |
|---|---|
| S-01 | `SET search_path = ''` y todos los nombres calificados (`public.accounts`, `auth.uid()`) |
| S-02 | `REVOKE EXECUTE … FROM PUBLIC, anon`; `GRANT EXECUTE … TO authenticated` solo para las RPC públicas. Los auxiliares viven en el esquema `private`, no expuesto por la API y sin `EXECUTE` para `authenticated` salvo los que usa RLS |
| S-03 | **Identidad:** `v_uid := auth.uid()`; si es nulo, `not_authenticated`. Nunca se acepta un `user_id`, `member_id` o `recorded_by` como parámetro para decidir quién actúa |
| S-04 | **Membresía:** `private.require_active_member(p_household_id)` devuelve el miembro o falla. Se consulta en cada llamada, sin depender de datos del token, para que una salida o una baja tengan efecto inmediato |
| S-05 | **Pertenencia al espacio:** cada id recibido (cuenta, categoría, titular, ocurrencia, plan…) se carga con `WHERE id = $x AND household_id = p_household_id`. Además, las FK compuestas lo impiden a nivel de esquema |
| S-06 | **Permiso de la acción** según la matriz D.4 (por ejemplo, anular: quien registró o responsable del titular) |
| S-07 | **Validación de entradas:** importes > 0 y ≤ 999,999,999,999.99; fechas entre 2000-01-01 y hoy + 5 años; textos con longitud máxima; enumerados válidos; listas con tamaño máximo |
| S-08 | **Bloqueo y versión:** `SELECT … FOR UPDATE` de lo que se modifica; comparación de `version` |
| S-09 | **Idempotencia:** algoritmo de I.4 |
| S-10 | **Errores sin fuga de información:** un id de otro espacio y un id inexistente dan el mismo error `not_found` |
| S-11 | Sin SQL dinámico; si fuera imprescindible, `format()` con `%I`/`%L` |
| S-12 | Auditoría en la misma transacción |
| S-13 | Dueño de la función: el rol propietario de las migraciones; nunca se crean funciones desde el panel |
| S-14 | Las vistas usan `security_invoker = true` para que RLS aplique |
| S-15 | Revisión con el **Security Advisor** de Supabase al cerrar cada fase |

## J.3 Pruebas de seguridad

Datos de prueba: espacio **H1** (A, B), espacio **H2** (C), usuario **D** sin espacio, **anon** (sin sesión), **B'** = B después de salir de H1.

| ID | Prueba | Resultado esperado |
|---|---|---|
| SEC-01 | Catálogo: toda tabla de `public` tiene RLS activada | Ninguna sin RLS |
| SEC-02 | Catálogo: toda función `SECURITY DEFINER` tiene `search_path` fijo | 100 % |
| SEC-03 | Catálogo: ninguna función ejecutable por `PUBLIC` o `anon`, salvo las explícitamente públicas (ninguna en el MVP) | 0 |
| SEC-04 | Catálogo: toda vista tiene `security_invoker` | 100 % |
| SEC-05 | C hace SELECT de cada tabla | 0 filas de H1 |
| SEC-06 | C intenta INSERT/UPDATE/DELETE directo en cada tabla con `household_id` de H1 | Rechazado / 0 filas afectadas |
| SEC-07 | C llama cada RPC con `household_id` de H1 | `not_found` / `forbidden` |
| SEC-08 | C llama una RPC con su H2 pero referenciando una cuenta de H1 | `not_found`; FK compuesta lo impide |
| SEC-09 | C se suscribe al canal `household:H1` | Rechazado |
| SEC-10 | C pide URL firmada o descarga de `attachments/H1/...` | Rechazado |
| SEC-11 | anon: lectura de tablas, RPC, Realtime y Storage | Todo rechazado |
| SEC-12 | A intenta cambiar su propio rol o insertar su membresía en H2 | Rechazado |
| SEC-13 | D acepta una invitación dirigida a otro correo | Rechazado |
| SEC-14 | Reutilizar un token aceptado; token vencido; token revocado | Rechazado |
| SEC-15 | Aceptar con correo no verificado | Rechazado |
| SEC-16 | Tercer miembro cuando `max_members = 2` | Rechazado |
| SEC-17 | B intenta anular un movimiento registrado por A en una cuenta de A | Rechazado (si D2 se aprueba así) |
| SEC-18 | Insertar un movimiento que no cuadra (directo o por RPC manipulada) | Rechazado por trigger |
| SEC-19 | Línea con titular distinto al de su cuenta | Rechazado |
| SEC-20 | Cualquier usuario intenta UPDATE/DELETE en `audit_logs` | Rechazado |
| SEC-21 | B' (salió) consulta datos de H1, Realtime y Storage | Rechazado |
| SEC-22 | B' descarga su exportación personal | Permitido; A no puede verla |
| SEC-23 | A intenta leer `operation_requests` de B | 0 filas |
| SEC-24 | Reutilizar un `request_id` con otro contenido | `IDEMPOTENCY_KEY_REUSED` |
| SEC-25 | Búsqueda de secretos en el repositorio y en el bundle publicado (clave `service_role`, contraseñas) | Ninguno |

---

# L. SALIDA DE UN INTEGRANTE **[AJUSTE: resuelve la contradicción de la v0.1]**

## L.1 La contradicción

La versión 0.1 proponía "conservar el historial en solo lectura" para quien sale, pero la regla de seguridad dice que solo los miembros activos acceden al espacio. Mantener a un ex-miembro con acceso parcial exigiría reglas RLS especiales en cada tabla, más difíciles de probar y más riesgosas.

## L.2 Resolución

1. **La regla de seguridad no cambia:** solo los miembros activos acceden a los datos del espacio. Quien sale pierde el acceso **de inmediato**.
2. **El historial no se borra:** queda completo para quien permanece. Los registros de la persona que salió muestran su nombre como "B (ex-integrante)".
3. **Quien sale recibe una exportación personal**, generada en el momento de salir, que **le pertenece a esa persona** y no al espacio (`personal_exports`, bucket privado por usuario).

## L.3 Contenido de la exportación personal

Corte: fecha y hora de salida.

| Incluye | Formato |
|---|---|
| Movimientos donde fue titular de alguna línea, registró o pagó | CSV + JSON |
| Sus cuentas y saldos al corte | CSV + JSON |
| Saldos con la otra persona y con el fondo común al corte | Resumen legible + JSON |
| Aportaciones y retiros del fondo común | CSV |
| Acuerdos y tandas en que participó, con eventos (F3/F4) | JSON |
| Comprobantes adjuntos a movimientos donde fue titular o que subió | Archivos |
| Historial de auditoría de esos registros | JSON |
| Resumen en lenguaje sencillo | PDF o HTML |

No incluye: cuentas y movimientos exclusivos de la otra persona, salvo en lo que afectan sus saldos compartidos.

## L.4 Reglas de salida

- **Salir voluntariamente:** siempre permitido. Antes de confirmar, la app muestra los saldos pendientes ("B te debe $8,000", "Fondo común: $4,000") y pregunta si se desea registrar una liquidación. **No liquida automáticamente**: no se inventa un reparto.
- **Quitar a la otra persona (D14b):** recomendado solo para el rol `admin`, con confirmación reforzada. La exportación se genera igualmente para la persona quitada y se le avisa por correo.
- La exportación queda disponible **90 días**. Después se elimina (D14).
- Si la persona vuelve a ser invitada, entra como miembro nuevo y recupera el acceso al historial completo.
- El fondo común con saldo y las tandas administradas por quien sale requieren definir un nuevo responsable o liquidar antes de salir (la app lo indica).

## L.5 Pruebas

| ID | Prueba | Esperado |
|---|---|---|
| EXIT-01 | B sale → consulta cualquier dato de H1 | Rechazado de inmediato |
| EXIT-02 | B sale → descarga su exportación | Permitido; el contenido coincide con L.3 |
| EXIT-03 | A consulta el historial después de la salida | Completo; B aparece como ex-integrante |
| EXIT-04 | Saldos después de la salida | Sin cambios automáticos; invariantes válidos |
| EXIT-05 | Exportación de B vencida (90 días) | Archivo eliminado; registro marcado |
| EXIT-06 | Repetir la solicitud de salida (reintento) | Una sola salida y una sola exportación (idempotencia) |

---

# M. ROADMAP

## M.1 Fases

| Fase | Entregables | Requiere | Cierre |
|---|---|---|---|
| **0** | Esta propuesta aprobada; decisiones registradas | — | Aprobación |
| **1. Fundación** | Proyecto Vite/React/TS/Tailwind/shadcn; Supabase dev y prod; migraciones: `profiles`, `households`, `household_members`, `household_invitations`, `economic_owners`, `operation_requests`, `audit_logs`, tabla de prueba de sincronización; RLS; RPC de espacio, invitación y salida (sin exportación); Realtime privado; PWA; Vercel; README, CLAUDE.md, `.env.example`, BACKUP_RESTORE.md; **primer respaldo y restauración de prueba** | D1, D11, D12, D14, D19, D20 | Las 8 pruebas de dos usuarios + SEC-01 a SEC-16 + restauración de prueba |
| **2. MVP financiero** | Cuentas, categorías, contrapartes, libro con invariantes, traspasos y fondo común, saldos entre personas, tarjetas con ciclos, MSI mínimo, ingresos esperados y programaciones, apartados, conciliación, disponible/proyección, dashboard, captura rápida, auditoría visible, comprobantes, exportación personal | F1 + D2–D10, D21–D23 | E.3 Op0–Op10 y Op15, DSP-01 a 14 (excepto DSP-09), TC-01 a 13, IDEM-*, SEC-17 a 25, EXIT-*, prueba de uso con datos ficticios |
| **3. Deudas y acuerdos** | Deudas con capital/intereses, MSI completo, acuerdos con aceptación, "Por definir", eventos | F2 + D15 | Caso 5 con acuerdo; ACU-* |
| **4. Tandas** | Fondos de terceros, custodia, participantes, turnos, aportaciones, entregas, conciliación | F2 + D17 | E.3 Op11–Op14, DSP-09, INV-4, TAN-* |
| **5. Metas y simulador** | Metas, compras futuras, pausa de 24 h, simulador completo | F3 + D13 | Las simulaciones no alteran datos |
| **6. Despensa** | Inventario, listas, visitas, consumo, desperdicio confirmado | F2 | Visita + movimiento = un gasto |
| **7. Asistente y automatización** | Recordatorios, cierre semanal, asistente de solo lectura | F3, F5 + D18 | La IA solo cita resultados de funciones |

## M.2 Estructura de carpetas

```
financia/
├─ README.md · CLAUDE.md · .env.example · .gitignore
├─ docs/  (maestro, propuesta, ARQUITECTURA, MODELO_DATOS, REGLAS_NEGOCIO, SEGURIDAD,
│          DEPLOYMENT, BACKUP_RESTORE, ESTADO_PROYECTO, PENDIENTES, decisiones/)
├─ supabase/
│  ├─ config.toml · seed.sql
│  ├─ migrations/        ← único camino para cambiar la base
│  ├─ functions/         ← Edge Functions (exportación, F7)
│  └─ tests/             ← pgTAP: invariantes, RLS, casos financieros
├─ scripts/backup/       ← procedimientos de respaldo (sin secretos)
├─ public/               ← manifiesto e iconos
├─ src/ app/ components/ui/ features/ lib/ types/
└─ tests/e2e/            ← Playwright con dos usuarios
```

## M.3 Catálogo de pruebas

| Grupo | IDs | Herramienta | Fase |
|---|---|---|---|
| Invariantes | INV-1 a INV-8 (C.6) | pgTAP | 2 (INV-4: 4) |
| Contabilidad | CONT-Op0 a CONT-Op15: cada operación de E.3 verifica sus líneas, saldos resultantes y patrimonio por titular | pgTAP | 2 / 4 |
| Disponibilidad | DSP-01 a DSP-14 (F.2) | pgTAP | 2 / 4 |
| Tarjetas y MSI | TC-01 a TC-13 (G.4) | pgTAP | 2 |
| Idempotencia | IDEM-01 reintento devuelve el mismo resultado; IDEM-02 reintentos simultáneos crean un solo registro; IDEM-03 una falla revierte el registro y el reintento funciona; IDEM-04 la misma clave con otro contenido da error; IDEM-05 reintento de edición sin falso conflicto; IDEM-06 aceptar invitación dos veces; IDEM-07 confirmar ocurrencia dos veces; IDEM-08 subir el mismo comprobante dos veces | pgTAP + Playwright | 1–2 |
| Concurrencia | CONC-01 dos ediciones del mismo movimiento → una gana y la otra recibe conflicto con ambas versiones; CONC-02 dos confirmaciones de la misma ocurrencia → una sola | pgTAP + Playwright | 2 |
| Seguridad | SEC-01 a SEC-25 (J.3) | pgTAP + scripts | 1–2 |
| Salida | EXIT-01 a EXIT-06 (L.5) | pgTAP + Playwright | 2 |
| Sincronización | Las 8 pruebas obligatorias de dos usuarios; reconexión con recarga | Playwright | 1 |
| Fechas | DSP-14, TC-12, operación registrada a las 23:59 hora México | pgTAP + Vitest | 2 |
| Respaldos | BAK-01 a BAK-07 (N.7) | Manual guiado | 1 y cada trimestre |
| Responsive / PWA | Tamaños de iPhone, Android y escritorio; instalación en dispositivos reales | Playwright + manual | 1–2 |

Todas las pruebas automáticas corren contra **desarrollo**, nunca contra producción.

## M.4 Riesgos

| # | Riesgo | Impacto | Mitigación |
|---|---|---|---|
| R1 | Repositorio público | Alto | D12 antes del primer push |
| R2 | Pausa de Supabase gratuito por inactividad (≈7 días, a verificar) | Medio | Uso frecuente; procedimiento de reactivación; aviso en la app |
| R3 | Sin respaldos administrados en el plan gratuito (a verificar) | Alto | Estrategia N |
| R4 | Pruebas sobre datos reales | Alto | Proyecto de desarrollo separado (D11) |
| R5 | Complejidad contable vs. rapidez de captura | Alto | Líneas invisibles; plantillas; valores prellenados; medir 10–15 s |
| R6 | Reparto de gastos sin definir (D3) | Alto | Resolver antes de la Fase 2 |
| R7 | Zona horaria | Medio | Fechas `DATE` en hora México; DSP-14 |
| R8 | Limitaciones de PWA en iPhone | Medio | Instrucciones; la caché no guarda datos; notificaciones como complemento |
| R9 | Node 26 local vs. versiones soportadas por Vercel | Bajo | Fijar una versión soportada en `engines` y en Vercel |
| R10 | Sin Docker (Supabase local y `supabase db dump` lo usan) | Medio | Proyecto de desarrollo remoto; herramientas cliente de PostgreSQL para respaldos (N.3) |
| R11 | Alcance amplio | Alto | Fases estrictas |
| R12 | Costos de IA | Medio | D18 |
| R13 | Cambios en planes gratuitos | Medio | Revisión al inicio de cada fase |
| R14 | Salida de un integrante | Alto | L |
| R15 | RLS o funciones mal configuradas | Alto | J.2 + SEC-* obligatorias |
| R16 | Usuarios que no registran estados de cuenta | Medio | Estimación marcada; recordatorio después del corte |
| R17 | Pérdida de la clave de cifrado de respaldos | Alto | Gestor de contraseñas + copia física (N.4) |

---

# N. RESPALDOS Y RECUPERACIÓN **[AJUSTE: estrategia completa]**

## N.1 Qué hay que poder recuperar

| Componente | Dónde vive | ¿Está en Git? | Cómo se respalda |
|---|---|---|---|
| Código, migraciones, Edge Functions, políticas, tareas programadas | GitHub | Sí | Git (+ clon local como segunda copia) |
| Datos del esquema `public` (movimientos, cuentas, auditoría, solicitudes…) | PostgreSQL | No | Volcado de datos |
| **Usuarios de Auth** (`auth.users`, `auth.identities`), incluidas las contraseñas cifradas | PostgreSQL, esquema `auth` | No | Volcado de datos incluyendo `auth` |
| Metadatos de Storage (`storage.objects`, `storage.buckets`) | PostgreSQL, esquema `storage` | No | Volcado (y se regeneran al subir archivos) |
| **Archivos de Storage** (comprobantes, exportaciones) | Almacenamiento de objetos de Supabase, **fuera** de la base | No | Copia de los archivos (N.3) |
| Roles personalizados | PostgreSQL | Parcial | Volcado de roles |
| Configuración de Auth (URL del sitio, redirecciones, plantillas de correo, política de contraseñas, registro abierto/cerrado) | Panel de Supabase | No, salvo lo que acepte `config.toml` | `supabase/config.toml` versionado + lista en `docs/BACKUP_RESTORE.md` |
| Configuración de Realtime, Storage (buckets, límites), extensiones | Migraciones / panel | Mayormente sí | Migraciones + lista |
| Variables de Vercel (nombres y valores públicos) | Vercel | Nombres en `.env.example` | Lista en `docs/DEPLOYMENT.md` |
| Secretos (contraseña de la base, `service_role`, claves de Edge Functions, clave de cifrado) | Panel / gestor de contraseñas | **Nunca** | Gestor de contraseñas del propietario |

**Un CSV no es un respaldo:** no conserva relaciones, usuarios, contraseñas, auditoría, archivos ni configuración, y no se puede restaurar a un sistema funcionando. Los CSV de la app son solo para consulta.

## N.2 Frecuencia y retención (propuesta, D16)

| Respaldo | Cuándo | Retención |
|---|---|---|
| Base completa (roles + esquema + datos de `public`, `auth`, `storage`) | **Semanal** y **obligatorio antes de cada migración en producción** | 8 semanales + 12 mensuales |
| Archivos de Storage | Semanal (copia incremental) | Igual que la base del mismo día |
| Configuración (lista verificada) | Al cambiar algo y en cada revisión trimestral | Versionado en `docs/` |

Pérdida máxima aceptable propuesta: **7 días**. Si se quiere menos, opciones en D16: respaldo diario automatizado (GitHub Actions) o el plan de pago de Supabase.

## N.3 Procedimiento de respaldo

1. **Base de datos.** Con las herramientas cliente de PostgreSQL de la **misma versión mayor** que el servidor (requiere instalarlas: autorización en su momento; `supabase db dump` usa Docker, que no está instalado):
   - Volcado de **roles**.
   - Volcado de **esquema**.
   - Volcado de **datos** de `public`, `auth` y `storage`.
   - Se usa la cadena de conexión directa o la del pooler en modo sesión, con la contraseña de la base tomada del gestor de contraseñas. Nunca se guarda en archivos del repositorio.
   - En la Fase 1 se verifica que el volcado incluya `auth.users` y `auth.identities`. Si el procedimiento oficial vigente de Supabase difiere, se documenta el oficial.
2. **Archivos de Storage.** Copia de cada bucket mediante la interfaz compatible con S3 de Supabase Storage (por ejemplo con `rclone`) o un script que use la API con la clave secreta, ejecutado solo en tu computadora. Se guarda un manifiesto con ruta, tamaño y SHA-256 de cada archivo.
3. **Empaquetado y cifrado.** Base + archivos + manifiesto + fecha se comprimen y **cifran** (AES-256). La clave vive en tu gestor de contraseñas, con una copia física en un lugar seguro.
4. **Copias.** Una en tu computadora o disco externo y otra en tu almacenamiento personal en la nube. Nunca en el repositorio ni en servicios de terceros sin cifrar.
5. **Verificación inmediata:** archivos no vacíos, descifrado de prueba, conteo de tablas y de archivos contra el manifiesto. Se anota en la bitácora de `docs/BACKUP_RESTORE.md`.

## N.4 Procedimiento de restauración

| Escenario | Acción |
|---|---|
| **Error de captura o edición** | **No se restaura.** Se corrige en el libro (anular, reemplazar) usando la auditoría. Restaurar borraría trabajo válido de ambas personas |
| **Pérdida o corrupción de datos en producción** | 1) Poner la app en modo mantenimiento (variable en Vercel). 2) Restaurar primero en el proyecto de **desarrollo** para validar. 3) En el proyecto destino: roles → esquema (o migraciones) → datos. 4) Subir los archivos de Storage a las mismas rutas. 5) Reaplicar la configuración de Auth y Storage desde la lista. 6) Ejecutar `check_ledger_invariants()` y comparar los saldos con el resumen guardado al respaldar. 7) Quitar el modo mantenimiento |
| **Pérdida del proyecto Supabase o de la cuenta** | Crear un proyecto nuevo, restaurar como arriba, actualizar `VITE_SUPABASE_URL` y la clave publicable en Vercel, volver a publicar. Las sesiones se cierran y cada persona inicia sesión de nuevo con su misma contraseña (viaja en `auth.users`) |
| **Pérdida del proyecto Vercel** | Nuevo proyecto desde GitHub + variables desde `docs/DEPLOYMENT.md` |
| **Pérdida del repositorio** | Subir el clon local a un repositorio nuevo privado |
| **Proyecto gratuito pausado** | Reactivarlo desde el panel (sin restauración). Verificar en la Fase 1 cuánto tiempo puede estar pausado antes de perder datos |

Al restaurar, los registros de Storage y los archivos deben coincidir. El orden exacto (restaurar primero `storage.objects` o regenerarlos al subir) se define y prueba en la Fase 1 (BAK-04).

## N.5 Resumen de cifras para verificar la restauración
Cada respaldo guarda: número de filas por tabla, saldo de cada cuenta, número de archivos y Σ de tamaños. Después de restaurar, se comparan.

## N.6 Archivos retirados
Los comprobantes retirados se eliminan físicamente **solo** después de que existan al menos 2 respaldos posteriores al retiro. Las exportaciones personales vencidas (90 días) no se respaldan después de su vencimiento.

## N.7 Pruebas de respaldo

| ID | Prueba | Frecuencia |
|---|---|---|
| BAK-01 | El respaldo incluye datos de `public`, `auth` y `storage` y la lista de archivos | Fase 1 y cada cambio de procedimiento |
| BAK-02 | Restauración completa en el proyecto de desarrollo | Fase 1 y trimestral |
| BAK-03 | Después de restaurar: las dos personas inician sesión con sus contraseñas | Igual |
| BAK-04 | Después de restaurar: los comprobantes abren | Igual |
| BAK-05 | `check_ledger_invariants()` sin errores y saldos iguales al resumen | Igual |
| BAK-06 | La app publicada apuntando al proyecto restaurado funciona (Realtime incluido) | Fase 1 |
| BAK-07 | Descifrado con la clave del gestor de contraseñas en otra computadora | Anual |

---

# O. INFRAESTRUCTURA

## O.1 Estado verificado

| Recurso | Estado |
|---|---|
| Carpeta | `C:\Proyectos\Financia` (el documento dice `FINANCIA`; Windows no distingue mayúsculas) |
| Git | 2.56.1; identidad local del repositorio configurada |
| Repositorio | `main` sincronizada; contiene `README.md`; **parece público** |
| Node / npm | v26.15.0 / 11.21.3 |
| Supabase, Vercel | No consultados ni configurados |
| Docker, CLI de Supabase, herramientas de PostgreSQL | No instalados (se pedirá autorización en la fase que los necesite) |

## O.2 Ambientes

| Ambiente | Supabase | Vercel | Datos |
|---|---|---|---|
| Local | `financia-dev` | `npm run dev` | Ficticios |
| Preview (ramas) | `financia-dev` | Previews | Ficticios |
| Producción | proyecto existente | `main` | Reales |

## O.3 Migraciones y publicación
Migraciones SQL versionadas → se aplican a dev → pruebas → **respaldo de producción** → tu autorización → se aplican a producción → merge a `main` → Vercel publica → verificación. Vercel nunca aplica migraciones.

## O.4 Continuidad
Clonar → `npm install` → `.env.local` desde `.env.example` → vincular la CLI de Supabase → `npm run dev`. Todo documentado en `README.md` y `docs/DEPLOYMENT.md`. Nada depende de la cuenta de Claude.

---

# P. DECISIONES PENDIENTES

## P.1 Ya aprobadas

| Tema | Estado |
|---|---|
| Tecnología, estructura del proyecto y fases | **Aprobado** |
| Tarjetas de crédito básicas en el MVP | **Aprobado** |
| Saldo de obligaciones entre ustedes en el MVP | **Aprobado** |

## P.2 Bloquean la Fase 1

| # | Pregunta | Recomendación |
|---|---|---|
| **D12** | ¿El repositorio es privado? (se pudo descargar sin credenciales) | Hacerlo privado antes del primer push |
| **D11** | ¿Segundo proyecto Supabase gratuito para desarrollo y pruebas? | Sí |
| **D1** | ¿Todo visible para ambos o habrá cuentas privadas? | Todo visible en el MVP |
| **D19** | Método de inicio de sesión | Correo y contraseña con verificación |
| **D20** | Máximo de integrantes | 2 en el MVP |
| **D14** | Política de salida (L): sin acceso tras salir + exportación personal por 90 días; sin liquidación automática | Aprobar L tal como está |
| **D14b** | ¿Una persona puede quitar a la otra? | Solo con rol admin, confirmación reforzada y exportación automática para quien es quitado |

## P.3 Antes de la Fase 2

| # | Pregunta | Recomendación |
|---|---|---|
| **D3** | a) ¿Tienen o tendrán una cuenta común? b) Si una persona paga algo de los dos con su dinero: ¿aportación, reembolso entre ustedes o reembolso del fondo común? c) Reparto por defecto: 50/50, proporcional al ingreso o caso por caso | Una regla por defecto elegida por ustedes y editable en cada movimiento |
| **D4** | Horizonte del disponible | "Yo": hasta el próximo ingreso, incluyendo ese día; "Juntos": fin de quincena |
| **D5** | ¿El crédito sin usar se excluye del disponible? | Sí |
| **D6** | MSI: ¿gasto completo en la fecha de compra? | Sí; la planeación muestra la mensualidad |
| **D7** | Ahorro: cuentas separadas, apartados o ambos; ¿el ahorro cuenta como disponible? | Ambos; cuentas de ahorro no disponibles por defecto |
| **D8** | Intereses: ¿registrados del estado de cuenta o calculados? | Registrados |
| **D9** | ¿Cómo y cuándo cobra cada persona? | Ingresos con su fecha real; quincenas para visualizar |
| **D10** | Ediciones: libres con historial hasta la conciliación; después, anular y reemplazar | Aprobar |
| **D2** | ¿Editar o anular registros de la otra persona? | Solo quien registró o el responsable del titular; la otra persona propone corrección |
| **D21 (nueva)** | MSI mínimo en el MVP (alta, mensualidades, MSI existentes al empezar) | **Sí**: sin esto, las compras MSI se proyectarían como pago completo en el siguiente corte |
| **D22 (nueva)** | El dinero que una persona da a la otra sin esperar devolución es "traspaso" (no ingreso ni gasto) | Sí, coherente con el Módulo 2 del Documento Maestro |
| **D23 (nueva)** | Reglas de cálculo por defecto: lo que te deben no es disponible hasta cobrarlo; los pagos vencidos siguen comprometidos; los saldos "Por definir" no generan compromisos | Aprobar |
| **D16** | Respaldos: semanal manual + antes de cada migración (pérdida máxima 7 días), o diario automatizado, o plan de pago | Semanal manual en el MVP; reevaluar al usar datos reales |

## P.4 Pueden esperar

| # | Pregunta | Fase |
|---|---|---|
| D15 | ¿Cambiar un acuerdo aceptado requiere nueva aceptación? (recomendado: sí) | 3 |
| D17 | Tandas: ¿participantes externos sin acceso?, ¿quién administra?, ¿comisión o sorteo? | 4 |
| D13 | Margen de seguridad para considerar viable una compra | 5 |
| D18 | Presupuesto para el servicio de IA | 7 |
| — | Canal de recordatorios | 7 |

---

# Contradicciones y omisiones del Documento Maestro

| # | Hallazgo | Tratamiento |
|---|---|---|
| 1 | Repositorio descrito como privado, pero accesible sin credenciales | D12 |
| 2 | Carpeta `FINANCIA` vs `Financia` | Sin efecto en Windows |
| 3 | Tarjetas en F3, pero se usan a diario | En el MVP **[APROBADO]** |
| 4 | "¿Cuánto aporta cada persona?" sin reglas | Titulares + traspasos + D3 |
| 5 | Horizonte de "disponible" sin definir | F.1 + D4 |
| 6 | Terceros sin entidad | `counterparties` y titulares `fund` |
| 7 | Sin datos de corte y fecha límite de tarjetas | `credit_card_details`, `card_cycles` |
| 8 | Tablas de pagos con importes propios duplicarían el dinero | Movimientos enlazados |
| 9 | MSI + pago de tarjeta podían duplicarse | G.3 |
| 10 | Simulación descrita en dos módulos | Un solo motor |
| 11 | `financial_periods` es calculable | Función |
| 12 | Canal de recordatorios sin definir | Fase 7 |
| 13 | Regla 8 del documento ("no modificar archivos") vs. tu instrucción de crear la propuesta | Se siguió tu instrucción; solo se modifica este archivo |
| 14 | Salida de un integrante sin definir | L |
| 15 | Sin ambiente de pruebas | D11 |
| 16 | "Dinero recibido en administración" (6.1) sin representación | Titulares `fund` + `custody_cash` |
| 17 | Los MSI en F3 pero las tarjetas en el MVP generarían proyecciones falsas | D21 |

---

# K. REGISTRO DE CAMBIOS (v0.1 → v0.2)

| # | Punto solicitado | Qué se modificó | Por qué |
|---|---|---|---|
| 1 | Modelo contable: aportaciones a cuenta compartida | Nueva entidad `economic_owners` (persona, fondo común, fondo de terceros), que reemplaza `owner_scope`/`owner_member_id`. Nueva categoría `owner_transfer`. Ejemplo E.2 | En la v0.1, pasar dinero de A a la cuenta común no cuadraba por titular |
| 1 | Demostrar el cuadre por titular | Escenario E.3 con 16 operaciones, líneas, saldos y patrimonio final, **verificado numéricamente** | Demostrar en lugar de afirmar |
| 1 | Ejemplo de aportación propia a tanda (E.11 v0.1) | La tanda ahora es un titular `fund` con cuenta `custody_cash` guardada en una cuenta física. Op11–Op14 reescritas | La v0.1 usaba un titular "A (custodia)" inexistente, no reducía el saldo propio de A y creaba una deuda de A consigo misma |
| 1 | Movimientos entre cuentas individuales, compartidas y de terceros | Tabla E.1 con las 20 formas de representación | Cobertura completa y coherente |
| 1 | Cuentas por cobrar y por pagar | Se unificaron en `owner_balance` (espejo entre titulares) y `external_balance` (contrapartes); se eliminan `receivable_*`, `payable_*`, `tanda_custody`, `tanda_rights` | Menos tipos y un invariante simple (espejos suman 0) |
| 2 | Disponibilidad | Sección F nueva: 10 indicadores con fórmula, horizonte, qué cuenta y qué no como compromiso, 14 casos con cifras | La v0.1 solo tenía definiciones generales |
| 2 | Duplicidad tarjetas/MSI | Compromiso único por ciclo; MSI como componente | La v0.1 tenía una regla temporal frágil |
| 3 | Tarjetas alineadas | Sección G nueva; `credit_card_details` + `card_cycles` (reemplaza `card_statements`); `installment_plans` mínimo en MVP (D21); datos indispensables; desglose del saldo inicial; 13 casos de prueba | El modelo, las reglas y las fases no coincidían (tarjetas en MVP, MSI en F3) |
| 4 | Idempotencia general | Tabla `operation_requests`; algoritmo en la misma transacción; respuesta `created`/`replayed`; consulta `get_operation_result`; cobertura de todas las RPC; ediciones, invitaciones y archivos incluidos | La v0.1 solo protegía movimientos |
| 5 | Seguridad de RPC | Sección J: tipos de función, 15 controles obligatorios (S-01 a S-15), FK compuestas, 25 pruebas de aislamiento y permisos | La v0.1 no especificaba controles de `SECURITY DEFINER` |
| 5 | Escritura directa | Toda escritura pasa por RPC (antes algunos catálogos se escribían directo) | Uniformidad de validación e idempotencia |
| 6 | Salida de un integrante | Sección L: sin acceso tras salir; historial conservado; exportación personal propiedad del usuario (`personal_exports`) por 90 días; sin liquidación automática; 6 pruebas | Contradicción entre "solo lectura para ex-miembros" y "solo miembros activos" |
| 7 | Respaldos | Sección N: inventario de componentes (incluye Auth, Storage, configuración y secretos), procedimiento, cifrado, retención, restauración por escenario, 7 pruebas; aclaración de que un CSV no es un respaldo | La v0.1 era incompleta y mencionaba CSV |
| 8 | Consistencia | Revisión cruzada: tablas RLS actualizadas a las nuevas entidades; matriz con ex-miembros y titulares; roadmap con las pruebas de cierre por fase; catálogo de pruebas M.3; invariantes INV-1 a INV-8; dependencias de la Fase 3 corregidas; borrado de archivos aclarado (nadie borra desde la app); E.3 (v0.1, "regalo = gasto e ingreso") reemplazado por traspaso | Eliminar contradicciones internas de la v0.1 |
| — | Estructura | Nuevas secciones F, G, J, K, L, N; las de infraestructura (O) y decisiones (P) se renumeraron | Hacer espacio para los puntos nuevos |

---

# Próximo paso

Con tus respuestas a **D12, D11, D1, D19, D20, D14 y D14b** puedo iniciar la Fase 1 en cuanto la autorices. Las decisiones de P.3 deben resolverse antes de la Fase 2. Cada decisión aprobada se registrará en `docs/` para que no dependa de esta conversación.
