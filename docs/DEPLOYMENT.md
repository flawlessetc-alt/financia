# FINANCIA — Configuración y publicación

Proyecto Supabase: `nddqqanpffwbdvphwtet` (URL `https://nddqqanpffwbdvphwtet.supabase.co`).

## 1. Variables locales
`.env.local` (no se sube a GitHub):
- `VITE_SUPABASE_URL` = URL del proyecto.
- `VITE_SUPABASE_PUBLISHABLE_KEY` = Supabase → Project Settings → **API Keys** → Publishable key.

**Nunca** uses la clave `secret`/`service_role` en la app.

## 2. Aplicar migraciones (con autorización)
**Antes de tocar Supabase**, cada migración nueva se prueba en una base temporal local creada desde el último respaldo (no se conecta a Supabase y borra la copia al terminar):
```powershell
.\scripts\local-db\probar-migraciones.ps1 -Respaldo C:\Users\<usuario>\FINANCIA_respaldos\<fecha> `
  -Migraciones supabase\migrations\<archivo>.sql
```
Debe terminar en `RESULTADO: todo correcto` (todas las pruebas de `supabase/tests/`). Después: respaldo nuevo (D16) → `db push`.

Opción recomendada para aplicar (mantiene el historial de migraciones):
En Windows PowerShell usa `npx.cmd` (la política de ejecución bloquea `npx.ps1`). La CLI apunta a una base local por defecto: agrega `--remote` para el proyecto vinculado.
```powershell
npx.cmd supabase login                                    # abre el navegador
npx.cmd supabase link --project-ref nddqqanpffwbdvphwtet  # pide la contraseña de la base
npx.cmd supabase db push --remote --dry-run               # muestra lo pendiente sin aplicar
npx.cmd supabase db push --remote                         # aplica (con autorización)
```
Pruebas desde la terminal (se revierten solas):
```powershell
npx.cmd supabase db query --remote --yes -f supabase/tests/fase1_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase2a_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase2b_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase2c_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase2d_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase3a_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase3b_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase3c_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase4a_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase4b_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase4c_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase5a_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase5b_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase5c_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase6a_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase6b_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase6c_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase7a_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase7b_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/fase7c_pruebas.sql
npx.cmd supabase db query --remote --yes -f supabase/tests/contactos_pruebas.sql
```
La contraseña de la base va en tu gestor de contraseñas; no se guarda en el repositorio.

## 2b. Notificaciones del celular (Fase 7A, cada paso con autorización)
Ningún valor de estos pasos va en el repositorio.
1. Crear las claves VAPID en tu computadora con el `crypto` de Node (curva P-256; sin descargar paquetes). La pública va a Vercel; la privada, solo a los secretos de Supabase.
2. Guardar los secretos de la Edge Function: `npx.cmd supabase secrets set VAPID_PUBLIC_KEY=… VAPID_PRIVATE_KEY=… VAPID_SUBJECT=mailto:… PUSH_CRON_SECRET=…` (el último, una cadena larga al azar).
3. Publicar la función: `npx.cmd supabase functions deploy send-push --no-verify-jwt` (la función rechaza cualquier llamada sin `x-cron-secret`).
4. Guardar en el Vault la dirección del proyecto y el mismo secreto compartido (SQL Editor): `select vault.create_secret('https://<ref>.supabase.co', 'financia_project_url'); select vault.create_secret('<PUSH_CRON_SECRET>', 'financia_push_cron_secret');`
5. Activar `pg_cron` y `pg_net` y programar la tarea: migración `20261230130000_fase7a_tarea_diaria.sql` con `db push`.
6. Vercel → Environment Variables: `VITE_VAPID_PUBLIC_KEY` (la pública) y volver a publicar.
7. Probar con un celular real: Ajustes de avisos → "Recibir avisos en este dispositivo". En iPhone, primero agregar FINANCIA a la pantalla de inicio (iOS 16.4+).
8. Aviso del cierre semanal (7B): migración `20261231130000_fase7b_tarea_domingo.sql` con `db push` (tarea `financia-cierre-domingo`, domingo 18:00 de México; usa los mismos secretos del Vault).

## 3. Configuración de Auth en el panel
Supabase → Authentication:
- **Sign In / Providers → Email:** habilitado; *Confirm email* activado.
- **Contraseñas:** longitud mínima 10; requisitos: letras y números. Activar protección contra contraseñas filtradas si el plan lo permite.
- **URL Configuration:** *Site URL* = URL de Vercel (o `http://localhost:5173` mientras no exista). *Redirect URLs*: `http://localhost:5173/**` y `https://<tu-app>.vercel.app/**`.
- Después de crear las dos cuentas: desactivar *Allow new users to sign up*. Las altas posteriores serán por invitación.

## 4. Pruebas de la base
SQL Editor → pegar `supabase/tests/fase1_pruebas.sql` → Run → debe terminar en "TODAS LAS PRUEBAS PASARON". Las pruebas se revierten.

## 5. Vercel
1. Subir el código a GitHub (con autorización).
2. Vercel → Add New → Project → importar `financia`. Framework: Vite (detectado). Build: `npm run build`. Output: `dist`.
3. Environment Variables (Production y Preview): `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY`.
4. Node.js: 22.x o superior.
5. Deploy. Copiar la URL `*.vercel.app` y agregarla en Supabase (paso 3).

## 6. Prueba obligatoria de dos usuarios
1. Persona A crea cuenta, confirma correo, crea el espacio.
2. A invita a B (Espacio → Invitar) y le comparte el enlace.
3. B crea su cuenta con ese correo, confirma y acepta.
4. Ambas abren **Prueba**. A escribe un mensaje → B lo ve sin recargar.
5. B edita un mensaje y A intenta editar el mismo con la versión vieja → aparece el aviso de conflicto con ambas versiones.
6. Una tercera cuenta (sin invitación) no ve nada del espacio.
7. Apagar el wifi de un dispositivo → indicador "Sin conexión"; encenderlo → "Sincronizado" y los datos se ponen al día.
8. Instalar la PWA en Android (Chrome → Instalar) y en iPhone (Safari → Compartir → Agregar a inicio).

## 7. Publicación de cambios posteriores
Rama → Pull Request → preview de Vercel → pruebas → autorización → respaldo (si hay migración) → `db push` → merge a `main` → Vercel publica → verificación.
