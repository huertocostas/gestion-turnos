-- Sistema de turnos multi-consultorio.
-- Los pacientes nunca leen tablas: usan solo las funciones públicas de abajo.
-- El personal del consultorio entra al panel con login y ve solo lo suyo (RLS).

create extension if not exists btree_gist with schema extensions;

-- Nada nuevo en public queda expuesto por defecto: cada permiso se da explícito.
alter default privileges for role postgres in schema public
  revoke select, insert, update, delete on tables from anon, authenticated, service_role;
alter default privileges for role postgres in schema public
  revoke execute on functions from public, anon, authenticated, service_role;
alter default privileges for role postgres in schema public
  revoke usage, select on sequences from anon, authenticated, service_role;

-- ---------- Tablas ----------

create table public.consultorios (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{2,40}$'),
  nombre text not null check (length(nombre) between 1 and 100),
  profesional text not null default '',
  direccion text not null default '',
  whatsapp text not null default '',
  zona_horaria text not null default 'America/Argentina/Buenos_Aires',
  duracion_min int not null default 30 check (duracion_min between 5 and 240),
  dias_adelante int not null default 14 check (dias_adelante between 1 and 120),
  color text not null default '#7a2a8c' check (color ~ '^#[0-9a-fA-F]{6}$'),
  obras_sociales text[] not null default '{Particular}',
  creado timestamptz not null default now()
);

create table public.horarios (
  id bigint generated always as identity primary key,
  consultorio_id uuid not null references public.consultorios on delete cascade,
  dia_semana smallint not null check (dia_semana between 0 and 6), -- 0 = domingo
  desde time not null,
  hasta time not null,
  check (desde < hasta)
);
create index horarios_consultorio_idx on public.horarios (consultorio_id, dia_semana);

create table public.bloqueos (
  id bigint generated always as identity primary key,
  consultorio_id uuid not null references public.consultorios on delete cascade,
  desde timestamptz not null,
  hasta timestamptz not null,
  motivo text not null default '',
  check (desde < hasta)
);
create index bloqueos_consultorio_idx on public.bloqueos (consultorio_id, desde);

create table public.turnos (
  id uuid primary key default gen_random_uuid(),
  consultorio_id uuid not null references public.consultorios on delete cascade,
  inicio timestamptz not null,
  fin timestamptz not null,
  nombre text not null,
  telefono text not null,
  dni text not null default '',
  obra_social text not null default '',
  afiliado text not null default '',
  motivo text not null default '',
  estado text not null default 'confirmado' check (estado in ('confirmado', 'cancelado')),
  token uuid not null unique default gen_random_uuid(), -- link de cancelación del paciente
  creado timestamptz not null default now(),
  check (inicio < fin),
  -- La base impide dos turnos confirmados que se pisen en el mismo consultorio.
  constraint turnos_sin_superposicion exclude using gist
    (consultorio_id with =, tstzrange(inicio, fin) with &&) where (estado = 'confirmado')
);
create index turnos_consultorio_inicio_idx on public.turnos (consultorio_id, inicio);
create index turnos_telefono_idx on public.turnos (consultorio_id, telefono);

create table public.miembros (
  consultorio_id uuid not null references public.consultorios on delete cascade,
  user_id uuid not null references auth.users on delete cascade,
  primary key (consultorio_id, user_id)
);
create index miembros_user_idx on public.miembros (user_id);

-- ---------- Permisos del panel (RLS) ----------

create schema if not exists private;
revoke all on schema private from public;

-- security definer: lee miembros sin pasar por su propia RLS. Vive en un esquema no expuesto.
create function private.es_miembro(p_consultorio uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.miembros m
    where m.consultorio_id = p_consultorio and m.user_id = (select auth.uid())
  );
$$;
revoke execute on function private.es_miembro(uuid) from public;
grant usage on schema private to authenticated;
grant execute on function private.es_miembro(uuid) to authenticated;

alter table public.consultorios enable row level security;
alter table public.horarios enable row level security;
alter table public.bloqueos enable row level security;
alter table public.turnos enable row level security;
alter table public.miembros enable row level security;

create policy "miembros ven su consultorio" on public.consultorios
  for select to authenticated using ((select private.es_miembro(id)));
create policy "miembros editan su consultorio" on public.consultorios
  for update to authenticated using ((select private.es_miembro(id))) with check ((select private.es_miembro(id)));

create policy "miembros manejan horarios" on public.horarios
  for all to authenticated
  using ((select private.es_miembro(consultorio_id))) with check ((select private.es_miembro(consultorio_id)));

create policy "miembros manejan bloqueos" on public.bloqueos
  for all to authenticated
  using ((select private.es_miembro(consultorio_id))) with check ((select private.es_miembro(consultorio_id)));

create policy "miembros manejan turnos" on public.turnos
  for all to authenticated
  using ((select private.es_miembro(consultorio_id))) with check ((select private.es_miembro(consultorio_id)));

create policy "cada usuario ve sus membresías" on public.miembros
  for select to authenticated using (user_id = (select auth.uid()));

grant select, update (nombre, profesional, direccion, whatsapp, duracion_min, dias_adelante, color, obras_sociales)
  on public.consultorios to authenticated;
grant select, insert, update, delete on public.horarios, public.bloqueos, public.turnos to authenticated;
grant select on public.miembros to authenticated;

-- ---------- Funciones públicas (página de reservas) ----------
-- security definer a propósito: los pacientes no tienen login ni acceso a las tablas,
-- así que estas funciones validan todo y devuelven solo lo necesario.

create function public.consultorio_publico(p_slug text)
returns json language sql stable security definer set search_path = ''
as $$
  select json_build_object(
    'nombre', c.nombre, 'profesional', c.profesional, 'direccion', c.direccion,
    'whatsapp', c.whatsapp, 'duracion_min', c.duracion_min, 'dias_adelante', c.dias_adelante,
    'color', c.color, 'obras_sociales', c.obras_sociales, 'zona_horaria', c.zona_horaria,
    'hoy', (now() at time zone c.zona_horaria)::date,
    'horarios', coalesce((
      select json_agg(json_build_object('dia', h.dia_semana, 'desde', h.desde, 'hasta', h.hasta)
                      order by h.dia_semana, h.desde)
      from public.horarios h where h.consultorio_id = c.id), '[]'::json))
  from public.consultorios c where c.slug = p_slug;
$$;

create function public.slots_libres(p_slug text, p_fecha date)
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
  dur := make_interval(mins => c.duracion_min);
  hoy := (now() at time zone c.zona_horaria)::date;
  if p_fecha < hoy or p_fecha > hoy + c.dias_adelante then return; end if;

  return query
  select s.ini,
         s.ini > now()
         and not exists (
           select 1 from public.turnos t
           where t.consultorio_id = c.id and t.estado = 'confirmado'
             and tstzrange(t.inicio, t.fin) && tstzrange(s.ini, s.ini + dur))
         and not exists (
           select 1 from public.bloqueos b
           where b.consultorio_id = c.id
             and tstzrange(b.desde, b.hasta) && tstzrange(s.ini, s.ini + dur))
  from public.horarios h
  cross join lateral generate_series(
    (p_fecha + h.desde) at time zone c.zona_horaria,
    ((p_fecha + h.hasta) at time zone c.zona_horaria) - dur,
    dur) as s(ini)
  where h.consultorio_id = c.id and h.dia_semana = extract(dow from p_fecha)
  order by s.ini;
end;
$$;

create function public.reservar(
  p_slug text, p_inicio timestamptz, p_nombre text, p_telefono text,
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
    select 1 from public.slots_libres(p_slug, (p_inicio at time zone c.zona_horaria)::date) s
    where s.slot = p_inicio and s.libre) then
    raise exception 'Ese horario ya no está disponible. Elegí otro.';
  end if;
  -- shortcut: freno simple contra reservas falsas; si hay abuso real, sumar límite por IP.
  if (select count(*) from public.turnos t
      where t.consultorio_id = c.id and t.telefono = v_tel
        and t.estado = 'confirmado' and t.inicio > now()) >= 2 then
    raise exception 'Ya tenés 2 turnos pendientes. Para otro, comunicate con el consultorio.';
  end if;

  insert into public.turnos (consultorio_id, inicio, fin, nombre, telefono, dni, obra_social, afiliado, motivo)
  values (c.id, p_inicio, p_inicio + make_interval(mins => c.duracion_min), v_nombre, v_tel, v_dni,
          btrim(coalesce(p_obra_social, '')), btrim(coalesce(p_afiliado, '')), btrim(coalesce(p_motivo, '')))
  returning token into v_token;

  return json_build_object('token', v_token, 'inicio', p_inicio);
exception when exclusion_violation then
  raise exception 'Ese horario se acaba de ocupar. Elegí otro.';
end;
$$;

create function public.turno_por_token(p_token uuid)
returns json language sql stable security definer set search_path = ''
as $$
  select json_build_object(
    'consultorio', c.nombre, 'slug', c.slug, 'zona_horaria', c.zona_horaria,
    'inicio', t.inicio, 'estado', t.estado, 'paciente', t.nombre,
    'cancelable', t.estado = 'confirmado' and t.inicio > now())
  from public.turnos t join public.consultorios c on c.id = t.consultorio_id
  where t.token = p_token;
$$;

create function public.cancelar_turno(p_token uuid)
returns json language plpgsql volatile security definer set search_path = ''
as $$
declare v_inicio timestamptz;
begin
  update public.turnos set estado = 'cancelado'
  where token = p_token and estado = 'confirmado' and inicio > now()
  returning inicio into v_inicio;
  if not found then
    raise exception 'No se pudo cancelar: el turno no existe, ya pasó o ya estaba cancelado.';
  end if;
  return json_build_object('cancelado', true, 'inicio', v_inicio);
end;
$$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  public.consultorio_publico(text),
  public.slots_libres(text, date),
  public.reservar(text, timestamptz, text, text, text, text, text, text),
  public.turno_por_token(uuid),
  public.cancelar_turno(uuid)
to anon, authenticated;
