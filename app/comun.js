// Funciones compartidas entre la página de reservas y el panel.
const db = supabase.createClient(TURNOS.url, TURNOS.key);
const $ = id => document.getElementById(id);
const pad = n => String(n).padStart(2, '0');

// Fechas como texto 'YYYY-MM-DD' (día del consultorio, sin hora ni zona).
const fromKey = k => { const [y, m, d] = k.split('-').map(Number); return new Date(y, m - 1, d); };
const dateKey = d => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const addDays = (k, n) => { const d = fromKey(k); d.setDate(d.getDate() + n); return dateKey(d); };
const longDate = k => fromKey(k).toLocaleDateString('es-AR', { weekday: 'long', day: 'numeric', month: 'long' });

// Un instante (timestamptz) mostrado en la zona horaria del consultorio.
const fmtHora = (ts, tz) => new Date(ts).toLocaleTimeString('es-AR', { timeZone: tz, hour: '2-digit', minute: '2-digit', hour12: false });
const keyEnZona = (ts, tz) => new Date(ts).toLocaleDateString('en-CA', { timeZone: tz }); // en-CA da 'YYYY-MM-DD'
const minutosEnZona = (ts, tz) => { const [h, m] = fmtHora(ts, tz).split(':').map(Number); return h * 60 + m; };

// Fecha y hora locales del consultorio -> instante ISO con el desfase correcto de su zona.
function aInstante(key, hhmm, tz) {
  const guess = new Date(`${key}T${hhmm}:00Z`);
  const off = new Intl.DateTimeFormat('en-US', { timeZone: tz, timeZoneName: 'longOffset' })
    .formatToParts(guess).find(p => p.type === 'timeZoneName').value.replace('GMT', '') || '+00:00';
  return `${key}T${hhmm}:00${off}`;
}

// Resumen legible de los horarios: "Lun a vie 09:00–13:00 y 15:00–19:00".
const DIAS = ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb'];
function resumenHorarios(horarios) {
  const porDia = {};
  for (const h of horarios) (porDia[h.dia] ??= []).push(`${h.desde.slice(0, 5)}–${h.hasta.slice(0, 5)}`);
  const grupos = [];
  for (const d of [1, 2, 3, 4, 5, 6, 0]) {
    const txt = porDia[d]?.join(' y ');
    if (!txt) continue;
    const last = grupos.at(-1);
    if (last && last.txt === txt && last.hasta === (d === 0 ? 6 : d - 1)) last.hasta = d;
    else grupos.push({ desde: d, hasta: d, txt });
  }
  return grupos.map(g => (g.desde === g.hasta ? DIAS[g.desde] : `${DIAS[g.desde]} a ${DIAS[g.hasta]}`) + ' ' + g.txt)
    .join(' · ').replace(/^./, c => c.toUpperCase());
}

// Mensaje de error legible: los de la base ya vienen en castellano.
const errorTexto = e => e?.message || 'No pudimos conectar. Revisá tu conexión y probá de nuevo.';

// Autoverificación.
console.assert(addDays('2026-12-31', 1) === '2027-01-01', 'addDays cruza el año');
console.assert(aInstante('2026-12-01', '09:30', 'America/Argentina/Buenos_Aires') === '2026-12-01T09:30:00-03:00', 'aInstante con zona AR');
console.assert(resumenHorarios([1, 2, 3].map(dia => ({ dia, desde: '09:00:00', hasta: '13:00:00' }))) === 'Lun a mié 09:00–13:00', 'resumen agrupa días');
console.assert(fmtHora('2026-12-01T12:30:00Z', 'America/Argentina/Buenos_Aires') === '09:30', 'fmtHora en zona AR');
