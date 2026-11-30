# Sistema de turnos para consultorios (multi-consultorio)

## Objetivo
Un solo sistema para ofrecer a varios consultorios. Cada consultorio tiene:
- Una **página web de reservas** propia (`turnos.<dominio>/<consultorio>`), donde los pacientes sacan y cancelan turnos.
- Un **panel** para ver y manejar su agenda.
- **Sincronización opcional con su Google Calendar.**

Sumar un consultorio nuevo es crear su cuenta y cargar sus horarios, sin instalar nada.
Decisiones tomadas: solo web (sin WhatsApp por ahora), un sistema central, panel propio más Google Calendar.

## Stack (lo mínimo que resuelve todo)
- **Supabase**: base Postgres, login del panel por link mágico al email, permisos por consultorio (RLS) y funciones del servidor. Región São Paulo.
- **Frontend estático** (HTML + JS, sin framework) en Cloudflare Pages. Se reutiliza el boceto `index.html` como página de reservas.
- **supabase-js** desde CDN. Sin build ni servidor propio.

## Datos
| Tabla | Para qué |
|---|---|
| `consultorios` | slug, nombre, profesional, dirección, WhatsApp de contacto, zona horaria, duración del turno, días de anticipación, color, obras sociales |
| `horarios` | días y franjas de atención (ej. lunes 9:00 a 13:00) |
| `bloqueos` | vacaciones, feriados, horas ocupadas |
| `turnos` | inicio, fin, datos del paciente, estado y token para cancelar |
| `miembros` | qué usuarios del panel ven cada consultorio |

- **Sin dobles reservas**: restricción `EXCLUDE` en Postgres sobre (consultorio, rango horario) para turnos confirmados. Lo garantiza la base, no el código.
- **Privacidad**: los pacientes nunca leen la tabla `turnos`. La página pública solo llama a funciones (`slots_libres`, `reservar`, `cancelar`) que validan los datos y devuelven lo justo. Los datos de salud quedan protegidos por RLS (Ley 25.326).

## Fase 1: MVP (primer cliente: Magnolia)
1. Esquema, RLS y funciones en Supabase, más un test SQL de dobles reservas y validaciones.
2. Página de reservas por slug: el boceto actual conectado a `slots_libres` y `reservar`, con colores y datos leídos de `consultorios`.
3. Cancelación por el paciente: link con token en la pantalla de confirmación.
4. Panel: login, agenda del día y de la semana, crear, mover y cancelar turnos, cargar bloqueos y editar horarios y datos del consultorio.
5. Alta de un consultorio: script SQL (sin pantalla de registro por ahora).

## Fase 2: Google Calendar
- El consultorio conecta su Google desde el panel (OAuth).
- Una función de Supabase crea, mueve o borra el evento en su Calendar con cada turno.
- Opcional: leer sus eventos personales como horas ocupadas.

## Fuera de alcance por ahora
WhatsApp, recordatorios automáticos, varios profesionales por consultorio, cobro de abonos (manual), registro autónomo de consultorios.

## Costos
- Para empezar: USD 0 (planes gratis de Supabase y Cloudflare Pages) más un dominio (~USD 10–15 por año).
- Con clientes reales: Supabase Pro, ~USD 25 por mes. El plan gratis pausa el proyecto después de una semana sin uso y no hace backups.

## Estado de la fase 1 (hecha)
- Proyecto Supabase `turnos-consultorios` (São Paulo, plan gratis). Esquema en `supabase/migrations/001_esquema.sql`.
- Pruebas: `supabase/tests/reservas.sql` y `supabase/tests/panel.sql`. Se corren en el SQL Editor; si todo está bien terminan con el error `TESTS_OK` y no guardan nada.
- Páginas en `app/`: `reservar.html?c=<slug>` (reservar y cancelar con link) y `panel.html` (agenda del día y la semana, nuevo turno, mover, cancelar, días sin atención y configuración).
- El panel usa **email y contraseña**, no link mágico: el email de Supabase en el plan gratis solo llega a los miembros del equipo.
- Backup nocturno: `.github/workflows/backup.yml`.

### Alta de un consultorio
1. En Supabase, Authentication > Users > Add user: email y contraseña, con "Auto Confirm User".
2. Editar y correr `supabase/alta-consultorio.sql` en el SQL Editor.
3. Pasarle al consultorio el link del panel y el link de reservas.

### Para el backup
En GitHub, Settings > Secrets and variables > Actions > New secret `SUPABASE_DB_URL`, con la cadena de conexión del **Session pooler** que da Supabase en Connect, con la contraseña de la base.

## Lo que necesito para arrancar
- Una cuenta de Supabase. El conector de Supabase de esta sesión necesita autorizarse con `/mcp`.
- Decidir el dominio (puede ser después; al principio sirve el subdominio gratis de Cloudflare Pages).

## Verificación
- Test SQL: dos reservas al mismo horario, la segunda falla; reservas fuera de horario o en un bloqueo, rechazadas; un usuario de otro consultorio no ve los turnos.
- Prueba en el navegador: reservar desde la página, verlo en el panel, cancelar con el link y ver que el horario vuelve a quedar libre.
