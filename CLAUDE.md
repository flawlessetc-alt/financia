# FINANCIA — Instrucciones permanentes para Claude Code

## Qué es
App web progresiva (PWA) de finanzas personales y compartidas para dos personas. Especificación: `docs/DOCUMENTO_MAESTRO_FINANCIA.md`. Diseño aprobado: `docs/PROPUESTA_ARQUITECTURA_FINANCIA.md` (v0.2). Decisiones: `docs/DECISIONES.md`. Estado: `docs/ESTADO_PROYECTO.md`.

## Reglas de trabajo (obligatorias)
1. Pedir autorización antes de: commits, push, publicar en producción, ejecutar migraciones en Supabase, instalar dependencias que cambien el proyecto, contratar servicios, borrar información, cambiar arquitectura, reglas contables o políticas de seguridad.
2. **El repositorio es PÚBLICO**: jamás escribir secretos en archivos versionados (clave `service_role`/secret, contraseña de la base, tokens). Solo `.env.local` (ignorado) contiene valores. Revisar `git diff --cached` antes de cada commit.
3. No inventar reglas financieras ante ambigüedad: preguntar y registrar en `docs/DECISIONES.md`.
4. Toda decisión importante queda en `docs/`, no solo en la conversación.
5. Explicar en español sencillo.

## Arquitectura (no negociable sin autorización)
- React + TypeScript + Vite + Tailwind v4 + componentes propios estilo shadcn; TanStack Query; React Router; RHF + Zod.
- Supabase: Auth, PostgreSQL, Realtime (canal privado `household:<id>`), Storage.
- **Los cálculos financieros viven en PostgreSQL** (vistas y funciones). El navegador no suma dinero.
- **Toda escritura pasa por funciones RPC** en `supabase/migrations/`. El rol `authenticated` no tiene INSERT/UPDATE/DELETE directo (salvo su perfil).
- Contabilidad: partida doble invisible; cada movimiento suma 0 en total y por titular económico (`economic_owners`). Ver propuesta, sección E.

## Reglas para funciones SQL (propuesta J.2)
- `SECURITY DEFINER` solo cuando sea necesario, siempre con `set search_path = ''` y nombres calificados.
- Identidad solo de `auth.uid()`; nunca aceptar `user_id`/`member_id` del cliente para decidir quién actúa.
- Membresía con `private.require_active_member(household_id)` en cada llamada.
- Cargar cada id recibido filtrando por `household_id`; FK compuestas (`household_id`, `id`).
- Idempotencia: `private.idem_begin(...)` al inicio y `private.idem_finish(...)` al final; parámetro `p_request_id uuid` en toda RPC de escritura.
- Errores: `private.fail('<codigo>')`; mismo `not_found` para "no existe" y "sin acceso". Agregar el código y su mensaje en `src/lib/errors.ts`.
- Al final de cada migración: `revoke` de todo y `grant` explícito solo de lo necesario.
- Toda tabla nueva: RLS + políticas + trigger de auditoría + trigger de broadcast (si la ve la otra persona) + pruebas en `supabase/tests/`.

## Dinero y fechas
- `NUMERIC(14,2)`; moneda `MXN` en columna `currency`. Nunca `float`.
- Fechas de operación `DATE` en hora de México; eventos `TIMESTAMPTZ`. Quincenas 1–15 y 16–fin de mes.

## Comandos
- `npm run dev` · `npm run build` · `npm test` · `npm run typecheck`
- Migraciones: `npx supabase db push` (requiere `npx supabase login` y `link`; solo con autorización).
- Pruebas SQL: `supabase/tests/*.sql` en el SQL Editor (terminan en ROLLBACK).

## Ambientes
Por decisión D11 hay un solo proyecto Supabase. Las pruebas usan solo datos ficticios dentro de transacciones revertidas. Antes de capturar datos reales: limpiar datos de prueba o separar producción (ver `docs/PENDIENTES.md`).
