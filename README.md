# Turnos para consultorios

Sistema de turnos online para consultorios: los pacientes sacan turno desde el celular en un minuto y el consultorio maneja su agenda desde un panel. Un solo sistema sirve para muchos consultorios, y cada uno tiene su link propio.

**Demo:** [turnos-consultorios.vercel.app/demo](https://turnos-consultorios.vercel.app/demo) · **Panel:** [turnos-consultorios.vercel.app/panel](https://turnos-consultorios.vercel.app/panel)

---

## Qué hace

**Para el paciente** (`/<consultorio>`, sin login)
- Elige el profesional, o "cualquier profesional" para ver el primer turno libre de todos.
- Elige el día y ve solo los horarios libres reales.
- Deja nombre, celular, obra social y motivo. El DNI es opcional.
- Recibe la confirmación, un link para cancelar y botones para agregar el turno a su calendario.
- Ve la presentación del consultorio, sus servicios, fotos y un mapa con "Cómo llegar".

**Para el consultorio** (`/panel`, con email y contraseña)
- Agenda del día o de la semana, para imprimir o bajar a Excel.
- Cargar turnos a mano, moverlos o cancelarlos.
- Marcar días sin atención: vacaciones, feriados, trámites.
- Varios profesionales, cada uno con su especialidad y sus horarios.
- Estadísticas del mes: turnos, pacientes, cancelaciones, por profesional, obra social y día.
- Editar datos, color, obras sociales, duración del turno, presentación, servicios y fotos.

**Para vos, que lo ofrecés**
- Sumar un consultorio es crear su usuario y correr un script. No hay nada que instalar.
- Cada mejora llega a todos los consultorios a la vez.
- Corre en planes gratuitos (Supabase + Vercel) hasta que tengas clientes que paguen.

## Cómo está hecho

```
Paciente ──► reservar.html ──► funciones públicas ──┐
                                                     ├──► Postgres (Supabase)
Consultorio ─► panel.html ──► tablas con RLS ───────┘
```

- **Frontend:** HTML, CSS y JavaScript sin frameworks ni build. [`supabase-js`](https://github.com/supabase/supabase-js) se carga desde CDN con verificación de integridad (SRI).
- **Backend:** [Supabase](https://supabase.com): Postgres, Auth y Row Level Security. No hay servidor propio.
- **Hosting:** [Vercel](https://vercel.com), con links cortos por consultorio (`/demo`, `/mi-consultorio`).

### Lo que garantiza la base, no el código
- **Sin turnos superpuestos:** una restricción `EXCLUDE` sobre el rango horario lo impide aunque alguien saltee la página.
- **Cada consultorio ve solo lo suyo:** RLS con membresías por usuario.
- **Los pacientes no leen tablas:** solo llaman a cinco funciones que validan cada dato (`consultorio_publico`, `slots_libres`, `reservar`, `turno_por_token`, `cancelar_turno`).
- **Freno contra reservas falsas:** máximo 2 turnos pendientes por teléfono.

## Estructura

```
app/
  reservar.html      página de reservas y cancelación del paciente
  panel.html         panel del consultorio
  comun.js           fechas, zonas horarias y cliente de Supabase
  estilos.css        estilos compartidos; el color sale de cada consultorio
  config.js          URL y clave publicable de Supabase
  vercel.json        links cortos y encabezados de seguridad
supabase/
  migrations/001_esquema.sql   tablas, permisos y funciones
  tests/reservas.sql           pruebas de reservas y validaciones
  tests/panel.sql              pruebas de permisos del panel
  alta-consultorio.sql         plantilla para sumar un consultorio
.github/workflows/backup.yml   backup nocturno de la base
index.html                     boceto original (datos de ejemplo, sin base)
```

## Puesta en marcha

### 1. Base de datos
1. Crear un proyecto en Supabase (región São Paulo recomendada para Argentina).
2. Correr `supabase/migrations/001_esquema.sql` en el SQL Editor.
3. Copiar la **Project URL** y la **publishable key** en `app/config.js`. La clave publicable puede ir en el navegador: los permisos los pone la base.

### 2. Probar que todo esté bien
Correr `supabase/tests/reservas.sql` en el SQL Editor. Si termina con el error **`TESTS_OK`**, pasaron todas las pruebas, y no se guarda nada porque el bloque se deshace solo. `tests/panel.sql` hace lo mismo con los permisos del panel; necesita que exista el consultorio `demo`.

### 3. Sumar un consultorio
1. En Supabase: **Authentication → Users → Add user**, con email, contraseña y **Auto Confirm User**.
2. Editar `supabase/alta-consultorio.sql` (slug, nombre, horarios y el email del paso 1) y correrlo.
3. Pasarle al consultorio sus dos links: `/<slug>` para los pacientes y `/panel` para entrar.

Para alguien que solo tiene que ver la agenda (recepción, una demo), crear su usuario igual y asociarlo con `solo_agenda = true`. Ve la agenda y las estadísticas, carga, mueve y cancela turnos, imprime y baja el Excel; no ve ni cambia profesionales, horarios, días sin atención ni configuración:
```sql
insert into public.miembros (consultorio_id, user_id, solo_agenda)
select c.id, u.id, true from public.consultorios c, auth.users u
where c.slug = 'mi-consultorio' and u.email = 'recepcion@ejemplo.com';
```

### 4. Publicar
```bash
cd app
vercel deploy --prod
```

### 5. Probar en local
Cualquier servidor estático sirve, por ejemplo:
```bash
npx serve app
```
Después abrir `http://localhost:3000/reservar?c=demo`. Abriendo el archivo directo con doble clic no funciona.

### 6. Backup nocturno
El plan gratis de Supabase no hace backups. El workflow `backup.yml` exporta la base todas las noches a las 03:00 (hora de Argentina) y guarda cada copia 30 días como artefacto privado.

Para activarlo: **GitHub → Settings → Secrets and variables → Actions → New secret** `SUPABASE_DB_URL`, con la cadena de conexión del **Session pooler** de Supabase.

## Costos

| Etapa | Supabase | Vercel | Total |
|---|---|---|---|
| Probando y primeros clientes | Gratis | Gratis | USD 0 |
| Con clientes que pagan | Pro, USD 25/mes (backups diarios y sin pausa por inactividad) | Gratis | ~USD 25/mes |

El plan gratis de Supabase pausa el proyecto después de 7 días sin uso.

## Próximos pasos
- [ ] Sincronizar los turnos con el Google Calendar de cada consultorio.
- [ ] Publicación automática en Vercel con cada push.
- [ ] Recordatorios a pacientes.
- [x] Varios profesionales por consultorio.
- [ ] Registro de consultorios sin intervención manual.

---

Hecho con Supabase, Vercel y mucho mate.
