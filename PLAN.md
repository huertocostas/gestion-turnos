# Web de turnos → Google Calendar (WhatsApp solo para cambios)

## Contexto
La odontóloga anota los turnos en una libreta y contesta cada WhatsApp ella misma. Queremos una página web donde el paciente ve horarios libres y reserva. El turno se guarda directo en su Google Calendar. WhatsApp queda solo para cambios de horario y cancelaciones, que los atiende ella a mano.
Decisiones del usuario: página propia (no la de citas de Google) y recordatorio por email el día anterior. Costo: USD 0.

## Arquitectura (la mínima)
Un solo proyecto de **Google Apps Script**, en la cuenta de Google de la odontóloga, publicado como app web ("Ejecutar como: yo", "Acceso: cualquiera"):
- Sirve la página (HtmlService). No hace falta hosting aparte ni manejar CORS: la página llama al servidor con `google.script.run`.
- Lee los horarios ocupados y crea eventos con `CalendarApp`.
- Manda emails con `MailApp` (la cuenta gratis permite 100 por día, alcanza de sobra).
- Un disparador diario manda los recordatorios.

Sin base de datos: el Calendar es la fuente de verdad. Los datos del paciente van en la descripción del evento.

## Archivos (carpeta del proyecto, después se pegan en Apps Script)
- `Code.gs`, el servidor:
  - `CONFIG`: ID del calendario, días y horarios de atención (con corte del mediodía), duración del turno, cuántos días hacia adelante se puede reservar, número de WhatsApp, nombre y dirección del consultorio.
  - `doGet()` devuelve `index.html`.
  - `getSlots(fecha)` arma los horarios del día según `CONFIG` y saca los que se pisan con eventos existentes (`calendar.getEvents(inicio, fin)`), los que ya pasaron y los feriados o bloqueos que ella cargue como eventos.
  - `book(datos)` valida en el servidor (nombre, teléfono, email con formato, fecha dentro del rango, horario válido). Toma `LockService.getScriptLock()`, vuelve a chequear que el horario siga libre y crea el evento con título `Turno – Nombre`, descripción con teléfono, email, DNI, obra social y motivo, y el email del paciente en una línea `email:`. Después manda el email de confirmación. Si el horario se ocupó mientras tanto, devuelve un error claro.
  - `sendReminders()` (disparador diario a las 8): busca los eventos de mañana que empiezan con `Turno –`, saca el email de la descripción y manda el recordatorio con dirección, hora y link de WhatsApp para cambios.
  - `testSlots()`: autoverificación con `console.assert`. La generación de horarios tiene que excluir los ocupados y los pasados, y respetar el corte del mediodía.
- `index.html`, la página: un selector de fecha → lista de horarios como botones → formulario (nombre, teléfono, email, DNI, obra social, motivo) → pantalla de confirmación. CSS simple pensado para celular, porque los pacientes entran desde el link de WhatsApp. Abajo: "Para cambiar o cancelar tu turno escribí por WhatsApp" con link `https://wa.me/<número>`.

## Cambios y cancelaciones
Las hace ella a mano desde WhatsApp: mueve o borra el evento en Google Calendar desde el celular, y ese horario vuelve a quedar libre en la web automáticamente. El email de confirmación y el de recordatorio dicen que los cambios son por WhatsApp.

## WhatsApp Business (app gratis, sin API)
- Mensaje de bienvenida y de ausencia: "Hola! Para sacar turno entrá acá: <link>. Para cambios o cancelaciones escribime por acá."
- Link en el perfil. El link de Apps Script es largo; se puede acortar con un acortador o, más adelante, poner un dominio propio.

## Pasos de puesta en marcha
1. Escribir `Code.gs` e `index.html` en la carpeta del proyecto.
2. En la cuenta de ella: script.google.com → proyecto nuevo → pegar los archivos → completar `CONFIG`.
3. Ejecutar `testSlots()` y aceptar los permisos (Calendar y Gmail).
4. Implementar → App web (ejecutar como yo, acceso cualquiera) → copiar la URL.
5. Disparadores → `sendReminders`, diario, de 8 a 9. Zona horaria del proyecto: `America/Argentina/Buenos_Aires`.
6. Pasar a Calendar los turnos ya anotados en la libreta, para que no se ofrezcan como libres.
7. Configurar los mensajes de WhatsApp Business con el link.

## Riesgos
- **Datos de salud** (DNI, obra social, motivo): quedan en su Calendar privado. No hay que compartir ese calendario como público.
- **Spam o reservas falsas**: no hay verificación. Por ahora alcanza con el lock y la validación; si pasa, se agrega un tope de turnos por teléfono.
- **Banner de Google**: Apps Script muestra un aviso arriba de la página ("creado por un usuario"). Si molesta, más adelante se pasa el HTML a GitHub Pages llamando a la misma app.

## Verificación
1. `testSlots()` sin errores de assert.
2. Abrir la URL en el celular: elegir fecha → aparecen solo horarios libres. Crear a mano un evento en Calendar → ese horario desaparece.
3. Reservar → el evento aparece en Calendar con todos los datos y llega el email de confirmación.
4. Abrir dos pestañas y reservar el mismo horario → la segunda recibe el error de "ya ocupado".
5. Crear un turno para mañana y ejecutar `sendReminders()` a mano → llega el recordatorio.
6. Borrar el evento en Calendar → el horario vuelve a aparecer libre en la web.
