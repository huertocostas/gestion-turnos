-- Varios profesionales por consultorio: cada uno con su especialidad, sus horarios y su agenda.

create table public.profesionales (
  id uuid primary key default gen_random_uuid(),
  consultorio_id uuid not null references public.consultorios on delete cascade,
  nombre text not null check (length(nombre) between 1 and 100),
  especialidad text not null default '' check (length(especialidad) <= 100),
  activo boolean not null default true,
  orden smallint not null default 0,
  creado timestamptz not null default now(),
  -- permite claves foráneas (profesional, consultorio): un profesional nunca se cruza de consultorio
  constraint profesionales_id_consultorio_key unique (id, consultorio_id)
);
create index profesionales_consultorio_idx on public.profesionales (consultorio_id, orden);

-- Cada consultorio existente arranca con un profesional (el texto que ya tenía).
insert into public.profesionales (consultorio_id, nombre)
select id, coalesce(nullif(profesional, ''), 'Profesional') from public.consultorios;

-- Horarios: de cada profesional.
alter table public.horarios add column profesional_id uuid;
update public.horarios h set profesional_id = p.id from public.profesionales p where p.consultorio_id = h.consultorio_id;
alter table public.horarios alter column profesional_id set not null;
alter table public.horarios add constraint horarios_profesional_fk
  foreign key (profesional_id, consultorio_id) references public.profesionales (id, consultorio_id) on delete cascade;
create index horarios_profesional_idx on public.horarios (profesional_id, dia_semana);

-- Bloqueos: de un profesional, o de todo el consultorio si profesional_id queda vacío.
alter table public.bloqueos add column profesional_id uuid;
alter table public.bloqueos add constraint bloqueos_profesional_fk
  foreign key (profesional_id, consultorio_id) references public.profesionales (id, consultorio_id) on delete cascade;

-- Turnos: de un profesional. Borrar un profesional con turnos está prohibido (se desactiva).
alter table public.turnos add column profesional_id uuid;
update public.turnos t set profesional_id = p.id from public.profesionales p where p.consultorio_id = t.consultorio_id;
alter table public.turnos alter column profesional_id set not null;
alter table public.turnos add constraint turnos_profesional_fk
  foreign key (profesional_id, consultorio_id) references public.profesionales (id, consultorio_id) on delete restrict;
-- La superposición ahora se controla por profesional: dos odontólogos pueden atender a la misma hora.
alter table public.turnos drop constraint turnos_sin_superposicion;
alter table public.turnos add constraint turnos_sin_superposicion exclude using gist
  (profesional_id with =, tstzrange(inicio, fin) with &&) where (estado = 'confirmado');
create index turnos_profesional_inicio_idx on public.turnos (profesional_id, inicio);

-- Permisos del panel.
alter table public.profesionales enable row level security;
create policy "miembros manejan profesionales" on public.profesionales
  for all to authenticated
  using ((select private.es_miembro(consultorio_id))) with check ((select private.es_miembro(consultorio_id)));
grant select, insert, update, delete on public.profesionales to authenticated;

-- ---------- Funciones públicas, ahora con profesional ----------
drop function public.slots_libres(text, date);
drop function public.reservar(text, timestamptz, text, text, text, text, text, text);

create or replace function public.consultorio_publico(p_slug text)
returns json language sql stable security definer set search_path = ''
as $$
  select json_build_object(
    'nombre', c.nombre, 'profesional', c.profesional, 'direccion', c.direccion,
    'whatsapp', c.whatsapp, 'duracion_min', c.duracion_min, 'dias_adelante', c.dias_adelante,
    'color', c.color, 'obras_sociales', c.obras_sociales, 'zona_horaria', c.zona_horaria,
    'hoy', (now() at time zone c.zona_horaria)::date,
    'profesionales', coalesce((
      select json_agg(json_build_object(
        'id', p.id, 'nombre', p.nombre, 'especialidad', p.especialidad,
        'horarios', coalesce((
          select json_agg(json_build_object('dia', h.dia_semana, 'desde', h.desde, 'hasta', h.hasta)
                          order by h.dia_semana, h.desde)
          from public.horarios h where h.profesional_id = p.id), '[]'::json))
        order by p.orden, p.nombre)
      from public.profesionales p where p.consultorio_id = c.id and p.activo), '[]'::json))
  from public.consultorios c where c.slug = p_slug;
$$;

create function public.slots_libres(p_slug text, p_fecha date, p_profesional uuid)
returns table (slot timestamptz, libre boolean)
language plpgsql stable security definer set search_path = ''
as $$
declare
  c public.consultorios;
  dur interval;
  hoy date;
begin
  select * into c from public.consultorios where slug = p_slug;
  if not found then return; end if;
  if not exists (select 1 from public.profesionales p
                 where p.id = p_profesional and p.consultorio_id = c.id and p.activo) then
    return;
  end if;
  dur := make_interval(mins => c.duracion_min);
  hoy := (now() at time zone c.zona_horaria)::date;
  if p_fecha < hoy or p_fecha > hoy + c.dias_adelante then return; end if;

  return query
  select s.ini,
         s.ini > now()
         and not exists (
           select 1 from public.turnos t
           where t.profesional_id = p_profesional and t.estado = 'confirmado'
             and tstzrange(t.inicio, t.fin) && tstzrange(s.ini, s.ini + dur))
         and not exists (
           select 1 from public.bloqueos b
           where b.consultorio_id = c.id
             and (b.profesional_id is null or b.profesional_id = p_profesional)
             and tstzrange(b.desde, b.hasta) && tstzrange(s.ini, s.ini + dur))
  from public.horarios h
  cross join lateral generate_series(
    (p_fecha + h.desde) at time zone c.zona_horaria,
    ((p_fecha + h.hasta) at time zone c.zona_horaria) - dur,
    dur) as s(ini)
  where h.profesional_id = p_profesional and h.dia_semana = extract(dow from p_fecha)
  order by s.ini;
end;
$$;

create function public.reservar(
  p_slug text, p_profesional uuid, p_inicio timestamptz, p_nombre text, p_telefono text,
  p_dni text default '', p_obra_social text default '', p_afiliado text default '', p_motivo text default '')
returns json language plpgsql volatile security definer set search_path = ''
as $$
declare
  c public.consultorios;
  v_nombre text := btrim(coalesce(p_nombre, ''));
  v_tel text := regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g');
  v_dni text := regexp_replace(coalesce(p_dni, ''), '\D', '', 'g');
  v_token uuid;
begin
  select * into c from public.consultorios where slug = p_slug;
  if not found then raise exception 'No encontramos ese consultorio.'; end if;
  if length(v_nombre) not between 3 and 100 then raise exception 'Escribí nombre y apellido.'; end if;
  if length(v_tel) not between 8 and 15 then raise exception 'Revisá el número de celular.'; end if;
  if v_dni <> '' and length(v_dni) not between 7 and 8 then raise exception 'El DNI tiene 7 u 8 números.'; end if;
  if length(coalesce(p_obra_social, '')) > 100 or length(coalesce(p_afiliado, '')) > 50
     or length(coalesce(p_motivo, '')) > 500 then
    raise exception 'Algún dato es demasiado largo.';
  end if;
  if not exists (
    select 1 from public.slots_libres(p_slug, (p_inicio at time zone c.zona_horaria)::date, p_profesional) s
    where s.slot = p_inicio and s.libre) then
    raise exception 'Ese horario ya no está disponible. Elegí otro.';
  end if;
  -- shortcut: freno simple contra reservas falsas; si hay abuso real, sumar límite por IP.
  if (select count(*) from public.turnos t
      where t.consultorio_id = c.id and t.telefono = v_tel
        and t.estado = 'confirmado' and t.inicio > now()) >= 2 then
    raise exception 'Ya tenés 2 turnos pendientes. Para otro, comunicate con el consultorio.';
  end if;

  insert into public.turnos (consultorio_id, profesional_id, inicio, fin, nombre, telefono, dni, obra_social, afiliado, motivo)
  values (c.id, p_profesional, p_inicio, p_inicio + make_interval(mins => c.duracion_min), v_nombre, v_tel, v_dni,
          btrim(coalesce(p_obra_social, '')), btrim(coalesce(p_afiliado, '')), btrim(coalesce(p_motivo, '')))
  returning token into v_token;

  return json_build_object('token', v_token, 'inicio', p_inicio);
exception when exclusion_violation then
  raise exception 'Ese horario se acaba de ocupar. Elegí otro.';
end;
$$;

create or replace function public.turno_por_token(p_token uuid)
returns json language sql stable security definer set search_path = ''
as $$
  select json_build_object(
    'consultorio', c.nombre, 'slug', c.slug, 'zona_horaria', c.zona_horaria,
    'profesional', p.nombre, 'especialidad', p.especialidad,
    'inicio', t.inicio, 'estado', t.estado, 'paciente', t.nombre,
    'cancelable', t.estado = 'confirmado' and t.inicio > now())
  from public.turnos t
  join public.consultorios c on c.id = t.consultorio_id
  join public.profesionales p on p.id = t.profesional_id
  where t.token = p_token;
$$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  public.consultorio_publico(text),
  public.slots_libres(text, date, uuid),
  public.reservar(text, uuid, timestamptz, text, text, text, text, text, text),
  public.turno_por_token(uuid),
  public.cancelar_turno(uuid)
to anon, authenticated;
