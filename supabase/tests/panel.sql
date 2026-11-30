-- Prueba de permisos del panel (RLS). Requiere que exista el consultorio 'magnolia'.
-- Todo se deshace al final: el resultado esperado es el error 'TESTS_OK'.
do $$
declare
  uid uuid := gen_random_uuid();
  mid uuid; otro uuid; n int; s timestamptz; t uuid;
begin
  select id into mid from public.consultorios where slug = 'magnolia';
  insert into public.consultorios (slug, nombre) values ('otro-test', 'Otro') returning id into otro;
  insert into public.turnos (consultorio_id, inicio, fin, nombre, telefono) values (otro, now() + interval '2 days', now() + interval '2 days 30 minutes', 'Ajeno', '1100000000');
  insert into auth.users (id, email, aud, role) values (uid, 'test-panel@example.com', 'authenticated', 'authenticated');
  insert into public.miembros values (mid, uid);

  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into n from public.consultorios; assert n = 1, 'el miembro tiene que ver solo su consultorio, ve ' || n;
  select count(*) into n from public.turnos where consultorio_id = otro; assert n = 0, 've turnos de otro consultorio';

  update public.consultorios set direccion = 'Calle Test 123' where id = mid;
  select count(*) into n from public.consultorios where direccion = 'Calle Test 123'; assert n = 1, 'no pudo editar su consultorio';
  begin
    update public.consultorios set slug = 'hackeado' where id = mid;
    assert false, 'pudo cambiar el slug';
  exception when insufficient_privilege then null; end;

  insert into public.horarios (consultorio_id, dia_semana, desde, hasta) values (mid, 6, '09:00', '12:00');
  begin
    insert into public.horarios (consultorio_id, dia_semana, desde, hasta) values (otro, 6, '09:00', '12:00');
    assert false, 'pudo cargar horarios en otro consultorio';
  exception when insufficient_privilege then null; end;

  select min(slot) into s from public.slots_libres('magnolia', (now() at time zone 'America/Argentina/Buenos_Aires')::date + 3) where libre;
  insert into public.turnos (consultorio_id, inicio, fin, nombre, telefono) values (mid, s, s + interval '30 minutes', 'Manual', '1122223333') returning id into t;
  begin
    insert into public.turnos (consultorio_id, inicio, fin, nombre, telefono) values (mid, s, s + interval '30 minutes', 'Doble', '1122224444');
    assert false, 'el panel pudo cargar un turno superpuesto';
  exception when exclusion_violation then null; end;
  update public.turnos set inicio = s + interval '1 hour', fin = s + interval '90 minutes' where id = t;
  update public.turnos set estado = 'cancelado' where id = t;
  insert into public.bloqueos (consultorio_id, desde, hasta) values (mid, s, s + interval '1 day');
  delete from public.bloqueos where consultorio_id = mid;
  reset role;
  raise exception 'TESTS_OK';
end $$;
