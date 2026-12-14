# FINANCIA — Estado del proyecto

**Última actualización:** 13 de diciembre de 2026
**Fase actual:** 2 — MVP financiero · Entrega 2A (cuentas y movimientos) en curso

## Fase 0 — Diseño ✔
Propuesta v0.2 aprobada; decisiones registradas en `DECISIONES.md`.

## Fase 1 — Fundación

| Entregable | Estado |
|---|---|
| Proyecto React 19 + TypeScript 7 + Vite 8 + Tailwind 4 | ✔ compila, tipos sin errores |
| Componentes base (botón, campo, tarjeta, aviso), navegación móvil inferior y lateral en escritorio | ✔ |
| Cliente Supabase con variables de entorno (`.env.example`) | ✔ |
| Registro e inicio de sesión con correo y contraseña (correo verificado) | ✔ código |
| Crear espacio, invitar por enlace, aceptar, salir, quitar integrante | ✔ código |
| Migración `20261213120000_fase1_fundacion.sql`: 8 tablas, RLS, 9 RPC idempotentes, auditoría, límite de integrantes, broadcast en tiempo real | ✔ **aplicada** al proyecto `financia` (13-dic-2026) |
| Pruebas SQL `supabase/tests/fase1_pruebas.sql` (SEC-01 a 23, IDEM, CONC-01, EXIT) | ✔ **TODAS PASARON** contra el proyecto real (13-dic-2026); sin residuos verificados (0 usuarios de prueba, 0 espacios) |
| Security Advisor de Supabase | ✔ Sin errores. 8 avisos "authenticated puede ejecutar función SECURITY DEFINER": **intencionales** — son las RPC de la API; cada una valida identidad, membresía, permisos e idempotencia (propuesta J.2) |
| Pruebas unitarias (Vitest) | ✔ 6/6 |
| Tiempo real: canal privado por espacio, reconexión con recarga completa, indicador de estado | ✔ código |
| Prueba de sincronización y conflicto de edición (pantalla "Prueba") | ✔ código |
| PWA: manifiesto, iconos, service worker sin datos financieros, aviso de actualización | ✔ |
| `vercel.json` con reescritura SPA y encabezados de seguridad (CSP) | ✔ |
| Configuración de Auth en `supabase/config.jsonc` (contraseña ≥ 10 con letras y números, confirmación de correo) | ✔ local y en el panel |
| Proyecto en Vercel | ✔ https://flawlessetc-alt-financia.vercel.app — rutas, manifiesto, service worker y encabezados (CSP, X-Frame-Options) verificados; el código publicado contiene solo la clave publicable, ninguna clave secreta |
| Primera cuenta y espacio reales | ✔ creados (13-dic-2026) |
| Prueba obligatoria de 2 usuarios (8 puntos) | ✔ 13-dic-2026: invitación aceptada, mensajes en tiempo real entre las dos, aviso de conflicto mostrado con ambas versiones, indicador sin conexión/sincronizado, instalación en celular. Verificado en la base: 2 cuentas confirmadas, 1 espacio, 2 integrantes activos, auditoría con ambos actores. La prueba de "cuenta ajena" se cubrió con SEC-01..23 (datos ficticios) |
| Cerrar registro de cuentas nuevas en Supabase | ✔ desactivado en el panel (13-dic-2026) |
| Primer respaldo y restauración de prueba | ✔ 13-dic-2026: respaldo completo y restauración en base local temporal con conteos idénticos y pruebas SQL aprobadas (ver `BACKUP_RESTORE.md`). Pendiente: cifrado y frecuencia (D16) |

## Cómo cerrar la Fase 1
1. ~~Pegar la Publishable key en `.env.local`.~~ ✔
2. ~~Aplicar la migración.~~ ✔
3. ~~Ejecutar las pruebas SQL.~~ ✔
4. ~~Configurar Auth en el panel.~~ ✔ Falta poner la dirección de Vercel en *URL Configuration*.
5. ~~Commit + push y conectar Vercel.~~ ✔
6. ~~Prueba de 2 usuarios en dos dispositivos.~~ ✔
7. ~~Desactivar *Allow new users to sign up* en Supabase.~~ ✔
8. ~~Primer respaldo y restauración de prueba (P3).~~ ✔

**Fase 1 cerrada el 13-dic-2026.**

## Fase 2 — MVP financiero (plan: `PLAN_FASE_2.md`)

### Entrega 2A — Cuentas y movimientos

| Entregable | Estado |
|---|---|
| Migración `20261213200000_fase2a_cuentas_movimientos.sql`: categorías (30 por espacio), contrapartes, cuentas, movimientos y líneas, propuestas de corrección (D2), invariantes del libro (inmediatos + triggers diferidos), vistas de saldos, historial del ahorro común, 12 RPC nuevas | ✔ código · probada en base local · ✔ aplicada en Supabase el 13-dic-2026 |
| Pruebas `supabase/tests/fase2a_pruebas.sql`: escenario E.3 ajustado (D3b, D22) con saldos y patrimonio al centavo, INV-1/2/3/5/6, validaciones, edición/conflicto/anulación, propuestas, aislamiento SEC-17..25 | ✔ pasan en base local y en Supabase, junto con `fase1_pruebas.sql` |
| Pantallas: Inicio con resumen, Cuentas (lista, alta, detalle), Registrar (+) con "Deshacer", Movimientos (lista, filtros, detalle, editar/anular/proponer, historial), Ahorro común (mes por mes), Categorías, Más | ✔ código · typecheck, 14 pruebas unitarias y build OK |
| Script `scripts/local-db/probar-migraciones.ps1` (prueba de migraciones en base temporal local) | ✔ |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 13-dic-2026 (respaldo `2026-12-13_antes-2A`) |
| Borrar los mensajes de la pantalla "Prueba" antes de capturar datos reales (D11b) | ✔ 13-dic-2026: 4 mensajes borrados (quedan en el respaldo `2026-12-13_antes-2A`) |
