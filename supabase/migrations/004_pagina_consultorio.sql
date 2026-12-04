-- Mini página del consultorio: texto de presentación, servicios y fotos (en Storage).

alter table public.consultorios
  add column sobre text not null default '' check (length(sobre) <= 1000),
  add column servicios text[] not null default '{}' check (cardinality(servicios) <= 30),
  add column fotos text[] not null default '{}' check (cardinality(fotos) <= 6); -- rutas dentro del bucket "fotos"

grant update (sobre, servicios, fotos) on public.consultorios to authenticated;

create or replace function public.consultorio_publico(p_slug text)
returns json language sql stable security definer set search_path = ''
as $$
  select json_build_object(
    'nombre', c.nombre, 'profesional', c.profesional, 'direccion', c.direccion,
    'whatsapp', c.whatsapp, 'duracion_min', c.duracion_min, 'dias_adelante', c.dias_adelante,
    'color', c.color, 'obras_sociales', c.obras_sociales, 'zona_horaria', c.zona_horaria,
    'sobre', c.sobre, 'servicios', c.servicios, 'fotos', c.fotos,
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

-- Bucket público de fotos: cada consultorio sube solo a su carpeta (<consultorio_id>/archivo).
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos', 'fotos', true, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

create policy "miembros ven sus fotos" on storage.objects for select to authenticated
  using (bucket_id = 'fotos' and exists (select 1 from public.miembros m
    where m.user_id = (select auth.uid()) and m.consultorio_id::text = (storage.foldername(name))[1]));
create policy "miembros suben fotos" on storage.objects for insert to authenticated
  with check (bucket_id = 'fotos' and exists (select 1 from public.miembros m
    where m.user_id = (select auth.uid()) and m.consultorio_id::text = (storage.foldername(name))[1]));
create policy "miembros borran fotos" on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and exists (select 1 from public.miembros m
    where m.user_id = (select auth.uid()) and m.consultorio_id::text = (storage.foldername(name))[1]));
