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

// Resumen legible de los horarios: "Lun a vie 09:00–13:00 y 15:00–19:00", "Lun, mié y vie 09:00–13:00".
const DIAS = ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb'];
const SEMANA = [1, 2, 3, 4, 5, 6, 0]; // de lunes a domingo
function listaDias(dias) {
  // Tramos seguidos de 3 o más días se escriben "lun a vie"; el resto se enumera.
  const tramos = [];
  for (const d of dias) {
    const t = tramos.at(-1);
    if (t && SEMANA.indexOf(d) === SEMANA.indexOf(t.at(-1)) + 1) t.push(d); else tramos.push([d]);
  }
  const partes = tramos.flatMap(t => t.length >= 3 ? [`${DIAS[t[0]]} a ${DIAS[t.at(-1)]}`] : t.map(d => DIAS[d]));
  return partes.length > 1 ? `${partes.slice(0, -1).join(', ')} y ${partes.at(-1)}` : partes[0];
}
function resumenHorarios(horarios) {
  const porDia = {};
  for (const h of horarios) (porDia[h.dia] ??= []).push(`${h.desde.slice(0, 5)}–${h.hasta.slice(0, 5)}`);
  const porTexto = new Map(); // mismo horario -> días que lo tienen, en orden de semana
  for (const d of SEMANA) {
    const txt = porDia[d]?.join(' y ');
    if (txt) porTexto.set(txt, [...(porTexto.get(txt) || []), d]);
  }
  return [...porTexto].map(([txt, dias]) => `${listaDias(dias)} ${txt}`).join(' · ').replace(/^./, c => c.toUpperCase());
}

// Botón de modo claro / oscuro. Sin elección guardada, sigue la configuración del dispositivo.
(() => {
  const root = document.documentElement;
  const oscuroAhora = () => root.dataset.theme ? root.dataset.theme === 'dark' : matchMedia('(prefers-color-scheme: dark)').matches;
  const sol = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>';
  const luna = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/></svg>';
  const btn = Object.assign(document.createElement('button'), { type: 'button', className: 'tema' });
  const pintar = () => {
    const oscuro = oscuroAhora();
    btn.innerHTML = oscuro ? `${sol}<span>Modo claro</span>` : `${luna}<span>Modo oscuro</span>`;
    btn.setAttribute('aria-label', oscuro ? 'Cambiar a modo claro' : 'Cambiar a modo oscuro');
  };
  btn.onclick = () => {
    root.classList.add('tema-cambiando'); // transición suave solo durante el cambio
    setTimeout(() => root.classList.remove('tema-cambiando'), 250);
    root.dataset.theme = oscuroAhora() ? 'light' : 'dark';
    try { localStorage.setItem('tema', root.dataset.theme); } catch {}
    pintar();
  };
  matchMedia('(prefers-color-scheme: dark)').addEventListener('change', pintar);
  pintar();
  document.body.prepend(btn);
})();

// Mensaje de error legible: los de la base ya vienen en castellano.
const errorTexto = e => e?.message || 'No pudimos conectar. Revisá tu conexión y probá de nuevo.';

// Autoverificación.
console.assert(addDays('2026-12-31', 1) === '2027-01-01', 'addDays cruza el año');
console.assert(aInstante('2026-12-01', '09:30', 'America/Argentina/Buenos_Aires') === '2026-12-01T09:30:00-03:00', 'aInstante con zona AR');
console.assert(resumenHorarios([1, 2, 3].map(dia => ({ dia, desde: '09:00:00', hasta: '13:00:00' }))) === 'Lun a mié 09:00–13:00', 'resumen agrupa días');
console.assert(resumenHorarios([1, 3, 5].map(dia => ({ dia, desde: '09:00:00', hasta: '13:00:00' }))) === 'Lun, mié y vie 09:00–13:00', 'resumen enumera días salteados');
console.assert(resumenHorarios([{ dia: 2, desde: '14:00:00', hasta: '19:00:00' }, { dia: 4, desde: '14:00:00', hasta: '19:00:00' }, { dia: 6, desde: '09:00:00', hasta: '12:00:00' }]) === 'Mar y jue 14:00–19:00 · sáb 09:00–12:00', 'resumen con dos horarios distintos');
console.assert(fmtHora('2026-12-01T12:30:00Z', 'America/Argentina/Buenos_Aires') === '09:30', 'fmtHora en zona AR');
