# FINANCIA

Aplicación de administración financiera personal y compartida para dos personas: saber cuánto dinero está realmente disponible, anticipar compromisos, organizar deudas y acuerdos, y decidir con información confiable.

- Especificación: [docs/DOCUMENTO_MAESTRO_FINANCIA.md](docs/DOCUMENTO_MAESTRO_FINANCIA.md)
- Diseño técnico: [docs/PROPUESTA_ARQUITECTURA_FINANCIA.md](docs/PROPUESTA_ARQUITECTURA_FINANCIA.md)
- Estado actual: [docs/ESTADO_PROYECTO.md](docs/ESTADO_PROYECTO.md)
- Decisiones: [docs/DECISIONES.md](docs/DECISIONES.md) · Pendientes: [docs/PENDIENTES.md](docs/PENDIENTES.md)
- Publicación: [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) · Respaldos: [docs/BACKUP_RESTORE.md](docs/BACKUP_RESTORE.md)

## Tecnología

React + TypeScript + Vite + Tailwind · Supabase (PostgreSQL, Auth, Realtime, Storage) · Vercel · PWA.

## Ejecutar en una computadora nueva

Requisitos: Node.js 22.22 o superior, npm, Git.

```bash
git clone https://github.com/flawlessetc-alt/financia.git
cd financia
npm install
cp .env.example .env.local      # En Windows PowerShell: Copy-Item .env.example .env.local
# Edita .env.local con la URL y la Publishable key de Supabase
npm run dev                     # http://localhost:5173
```

## Comandos

| Comando | Qué hace |
|---|---|
| `npm run dev` | Servidor de desarrollo |
| `npm run build` | Verifica tipos y compila para producción |
| `npm test` | Pruebas unitarias |
| `npx supabase login` / `npx supabase link --project-ref <ref>` | Vincula la CLI con el proyecto Supabase (una vez por computadora) |
| `npx supabase db push` | Aplica las migraciones de `supabase/migrations/` |

Las pruebas de base de datos están en `supabase/tests/` y se ejecutan en el SQL Editor de Supabase. Terminan en `ROLLBACK`, así que no dejan datos.

## Seguridad

Este repositorio es **público**. Nunca se suben secretos: `.env.local` está excluido. La clave publicable de Supabase es pública por diseño; los datos los protegen las políticas RLS y las funciones de la base de datos.
