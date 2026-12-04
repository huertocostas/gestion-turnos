-- Usuarios que solo ven la agenda: leen todo lo de su consultorio pero no cambian nada.
alter table public.miembros add column solo_agenda boolean not null default false;

create function private.es_admin(p_consultorio uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.miembros m
    where m.consultorio_id = p_consultorio and m.user_id = (select auth.uid()) and not m.solo_agenda
  );
$$;
revoke execute on function private.es_admin(uuid) from public;
grant execute on function private.es_admin(uuid) to authenticated;

-- Las políticas "manejan" pasan a ser solo de administradores; la lectura queda para todos los miembros.
alter policy "miembros manejan horarios" on public.horarios
  using ((select private.es_admin(consultorio_id))) with check ((select private.es_admin(consultorio_id)));
alter policy "miembros manejan bloqueos" on public.bloqueos
  using ((select private.es_admin(consultorio_id))) with check ((select private.es_admin(consultorio_id)));
alter policy "miembros manejan turnos" on public.turnos
  using ((select private.es_admin(consultorio_id))) with check ((select private.es_admin(consultorio_id)));
alter policy "miembros manejan profesionales" on public.profesionales
  using ((select private.es_admin(consultorio_id))) with check ((select private.es_admin(consultorio_id)));
alter policy "miembros editan su consultorio" on public.consultorios
  using ((select private.es_admin(id))) with check ((select private.es_admin(id)));

create policy "miembros ven horarios" on public.horarios for select to authenticated using ((select private.es_miembro(consultorio_id)));
create policy "miembros ven bloqueos" on public.bloqueos for select to authenticated using ((select private.es_miembro(consultorio_id)));
create policy "miembros ven turnos" on public.turnos for select to authenticated using ((select private.es_miembro(consultorio_id)));
create policy "miembros ven profesionales" on public.profesionales for select to authenticated using ((select private.es_miembro(consultorio_id)));

alter policy "miembros suben fotos" on storage.objects
  with check (bucket_id = 'fotos' and exists (select 1 from public.miembros m
    where m.user_id = (select auth.uid()) and not m.solo_agenda and m.consultorio_id::text = (storage.foldername(name))[1]));
alter policy "miembros borran fotos" on storage.objects
  using (bucket_id = 'fotos' and exists (select 1 from public.miembros m
    where m.user_id = (select auth.uid()) and not m.solo_agenda and m.consultorio_id::text = (storage.foldername(name))[1]));
