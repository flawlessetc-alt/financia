# FINANCIA — Registro de decisiones

Cada decisión aprobada por el propietario queda aquí, con fecha y su efecto técnico. Los identificadores (Dn) corresponden a `docs/PROPUESTA_ARQUITECTURA_FINANCIA.md`, sección P.

| Fecha | ID | Decisión | Efecto técnico |
|---|---|---|---|
| 2026-12-13 | — | Tecnología, estructura del proyecto y fases aprobadas | Base de la Fase 1 |
| 2026-12-13 | — | Tarjetas de crédito básicas en el MVP | Fase 2 incluye `credit_card_details`, `card_cycles` |
| 2026-12-13 | — | Saldo de obligaciones entre las dos personas en el MVP | Fase 2 incluye cuentas `owner_balance` |
| 2026-12-13 | D1 | Toda la información del espacio es visible para ambos integrantes | RLS de lectura: miembro activo del espacio |
| 2026-12-13 | D19 | Inicio de sesión con correo y contraseña, con verificación de correo | Supabase Auth email/password; `accept_invitation` exige correo verificado |
| 2026-12-13 | D20 | Máximo 2 integrantes por espacio en el MVP | `households.max_members = 2` + trigger de límite |
| 2026-12-13 | D14 | Política de salida (sección L): quien sale pierde el acceso de inmediato; el historial se conserva; exportación personal por 90 días; sin liquidación automática | RLS solo miembros activos; `personal_exports` en Fase 2 |
| 2026-12-13 | D14b | Solo el rol admin puede quitar a otra persona, con confirmación reforzada | RPC `remove_member` exige admin |
| 2026-12-13 | D12 | El repositorio de GitHub **permanece público** (decisión del propietario) | Reglas reforzadas: nunca secretos en el repositorio; `.env*` ignorados; revisión antes de cada commit |
| 2026-12-13 | D11 | Se usa **un solo proyecto Supabase** (el existente) para desarrollo y pruebas por ahora | Las pruebas SQL corren dentro de transacciones que se revierten; solo datos ficticios; antes de capturar datos reales se limpia el proyecto o se crea uno de producción (ver PENDIENTES) |

## Decisiones técnicas tomadas durante la implementación

| Fecha | Tema | Decisión | Motivo |
|---|---|---|---|
| 2026-12-13 | Salida del único admin | Si el último admin sale y queda otro integrante activo, ese integrante pasa a ser admin automáticamente | Evitar un espacio sin nadie que pueda invitar |
| 2026-12-13 | Invitaciones | El token lo genera el navegador; la base solo guarda su resumen SHA-256. Una nueva invitación revoca la anterior pendiente | El token nunca queda guardado en texto plano, ni siquiera en el registro de idempotencia |
| 2026-12-13 | Un espacio por persona | Una persona solo puede ser integrante activa de un espacio a la vez | Coherente con D20 y simplifica la interfaz |
| 2026-12-13 | Invitaciones sin correo automático | La app muestra el enlace de invitación para compartirlo (WhatsApp, etc.) | No requiere servicio de correo adicional |
