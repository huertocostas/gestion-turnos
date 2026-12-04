-- Los usuarios "solo agenda" también cargan, mueven y cancelan turnos. Borrar sigue siendo de administradores.
create policy "miembros cargan turnos" on public.turnos for insert to authenticated
  with check ((select private.es_miembro(consultorio_id)));
create policy "miembros cambian turnos" on public.turnos for update to authenticated
  using ((select private.es_miembro(consultorio_id))) with check ((select private.es_miembro(consultorio_id)));
