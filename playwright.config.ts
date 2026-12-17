import { defineConfig, devices } from '@playwright/test'

/**
 * Pruebas en navegador con respuestas SIMULADAS de Supabase (decisión P4b).
 * El servidor de desarrollo apunta a una URL de Supabase ficticia: si alguna
 * petición no está simulada, falla en vez de llegar a la base real.
 */
const FAKE_SUPABASE_URL = 'http://127.0.0.1:54399'
const PORT = 5199

export default defineConfig({
  testDir: './e2e',
  testMatch: '**/*.e2e.ts',
  fullyParallel: true,
  forbidOnly: true,
  retries: 0,
  // Pocas pruebas a la vez: con muchas, la máquina se satura y fallan por tiempo.
  workers: 2,
  reporter: 'list',
  use: {
    baseURL: `http://127.0.0.1:${PORT}`,
    locale: 'es-MX',
    timezoneId: 'America/Mexico_City',
    trace: 'retain-on-failure',
    // El service worker de la PWA no debe interceptar las respuestas simuladas.
    serviceWorkers: 'block',
  },
  projects: [
    { name: 'celular', use: { ...devices['Pixel 7'] } },
    { name: 'escritorio', use: { ...devices['Desktop Chrome'] } },
  ],
  webServer: {
    // Se compila como en producción (carpeta aparte, dist-e2e) y se sirve con "vite preview":
    // el servidor de desarrollo se satura con varias pruebas en paralelo.
    command: `npx vite build --outDir dist-e2e --emptyOutDir && npx vite preview --outDir dist-e2e --port ${PORT} --strictPort --host 127.0.0.1`,
    url: `http://127.0.0.1:${PORT}`,
    reuseExistingServer: false,
    timeout: 120_000,
    env: {
      // Las variables del proceso tienen prioridad sobre .env.local (Vite).
      VITE_SUPABASE_URL: FAKE_SUPABASE_URL,
      VITE_SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_ficticia_para_pruebas',
    },
  },
})
