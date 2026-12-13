# FINANCIA — Estado del proyecto

**Última actualización:** 13 de diciembre de 2026
**Fase actual:** 1 — Fundación técnica (código listo localmente; falta configurar Supabase y Vercel)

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
| Migración `20261213120000_fase1_fundacion.sql`: 8 tablas, RLS, 9 RPC idempotentes, auditoría, límite de integrantes, broadcast en tiempo real | ✔ escrita · **pendiente de aplicar** |
| Pruebas SQL `supabase/tests/fase1_pruebas.sql` (SEC-01 a 23, IDEM, CONC-01, EXIT) | ✔ escritas · **pendiente de ejecutar** |
| Pruebas unitarias (Vitest) | ✔ 6/6 |
| Tiempo real: canal privado por espacio, reconexión con recarga completa, indicador de estado | ✔ código |
| Prueba de sincronización y conflicto de edición (pantalla "Prueba") | ✔ código |
| PWA: manifiesto, iconos, service worker sin datos financieros, aviso de actualización | ✔ |
| `vercel.json` con reescritura SPA y encabezados de seguridad (CSP) | ✔ |
| Configuración de Auth en `supabase/config.jsonc` (contraseña ≥ 10 con letras y números, confirmación de correo) | ✔ local · replicar en el panel |
| Proyecto en Vercel | ⏳ requiere subir el código a GitHub (autorización) |
| Prueba obligatoria de 2 usuarios (8 puntos) | ⏳ después de aplicar la migración |
| Primer respaldo y restauración de prueba | ⏳ requiere herramientas de PostgreSQL (autorización) |

## Cómo cerrar la Fase 1
1. Pegar la Publishable key en `.env.local`.
2. Aplicar la migración (ver `DEPLOYMENT.md`, paso 2).
3. Ejecutar `supabase/tests/fase1_pruebas.sql` → "TODAS LAS PRUEBAS PASARON".
4. Configurar Auth en el panel (DEPLOYMENT.md, paso 3).
5. Commit + push (con autorización) y conectar Vercel.
6. Prueba de 2 usuarios en dos dispositivos (DEPLOYMENT.md, paso 6).
