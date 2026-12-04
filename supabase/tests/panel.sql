-- Prueba de permisos del panel (RLS). Requiere que exista el consultorio 'demo' con al menos un profesional.
-- Todo se deshace al final: el resultado esperado es el error 'TESTS_OK'.
do $$
declare
  uid uuid := gen_random_uuid();
  mid uuid; prof uuid; otro uuid; prof_otro uuid; nuevo uuid; n int; s timestamptz; t uuid;
begin
  select id into mid from public.consultorios where slug = 'demo';
  select id into prof from public.profesionales where consultorio_id = mid and activo order by orden limit 1;
  insert into public.consultorios (slug, nombre) values ('otro-test', 'Otro') returning id into otro;
  insert into public.profesionales (consultorio_id, nombre) values (otro, 'Dr. Ajeno') returning id into prof_otro;
  insert into public.turnos (consultorio_id, profesional_id, inicio, fin, nombre, telefono)
  values (otro, prof_otro, now() + interval '2 days', now() + interval '2 days 30 minutes', 'Ajeno', '1100000000');
  insert into auth.users (id, email, aud, role) values (uid, 'test-panel@example.com', 'authenticated', 'authenticated');
  insert into public.miembros values (mid, uid);

  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into n from public.consultorios; assert n = 1, 'el miembro tiene que ver solo su consultorio, ve ' || n;
  select count(*) into n from public.turnos where consultorio_id = otro; assert n = 0, 've turnos de otro consultorio';
  select count(*) into n from public.profesionales where consultorio_id = otro; assert n = 0, 've profesionales de otro consultorio';

  update public.consultorios set direccion = 'Calle Test 123' where id = mid;
  select count(*) into n from public.consultorios where direccion = 'Calle Test 123'; assert n = 1, 'no pudo editar su consultorio';
  begin
    update public.consultorios set slug = 'hackeado' where id = mid;
    assert false, 'pudo cambiar el slug';
  exception when insufficient_privilege then null; end;

  -- profesionales: alta, edición y horarios propios
  insert into public.profesionales (consultorio_id, nombre, especialidad) values (mid, 'Dra. Nueva', 'Periodoncia') returning id into nuevo;
  update public.profesionales set especialidad = 'Implantes' where id = nuevo;
  insert into public.horarios (consultorio_id, profesional_id, dia_semana, desde, hasta) values (mid, nuevo, 6, '09:00', '12:00');
  begin
    insert into public.profesionales (consultorio_id, nombre) values (otro, 'Intruso');
    assert false, 'pudo cargar un profesional en otro consultorio';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.horarios (consultorio_id, profesional_id, dia_semana, desde, hasta) values (mid, prof_otro, 6, '09:00', '12:00');
    assert false, 'pudo usar un profesional de otro consultorio';
  exception when foreign_key_violation then null; end;

  -- turnos manuales del panel
  select min(slot) into s from public.slots_libres('demo', (now() at time zone 'America/Argentina/Buenos_Aires')::date + 3, prof) where libre;
  insert into public.turnos (consultorio_id, profesional_id, inicio, fin, nombre, telefono) values (mid, prof, s, s + interval '30 minutes', 'Manual', '1122223333') returning id into t;
  begin
    insert into public.turnos (consultorio_id, profesional_id, inicio, fin, nombre, telefono) values (mid, prof, s, s + interval '30 minutes', 'Doble', '1122224444');
    assert false, 'el panel pudo cargar un turno superpuesto';
  exception when exclusion_violation then null; end;
  update public.turnos set inicio = s + interval '1 hour', fin = s + interval '90 minutes' where id = t;
  update public.turnos set estado = 'cancelado' where id = t;
  insert into public.bloqueos (consultorio_id, profesional_id, desde, hasta) values (mid, prof, s, s + interval '1 day');
  insert into public.bloqueos (consultorio_id, desde, hasta) values (mid, s, s + interval '1 day');
  delete from public.bloqueos where consultorio_id = mid;

  -- página del consultorio: presentación, servicios y fotos (solo en su carpeta del bucket)
  update public.consultorios set sobre = 'Hola', servicios = '{Limpieza}', fotos = array[mid || '/a.jpg'] where id = mid;
  insert into storage.objects (bucket_id, name) values ('fotos', mid || '/a.jpg');
  select count(*) into n from storage.objects where bucket_id = 'fotos' and name = mid || '/a.jpg'; assert n = 1, 'no ve su foto';
  begin
    insert into storage.objects (bucket_id, name) values ('fotos', otro || '/intruso.jpg');
    assert false, 'pudo subir una foto en la carpeta de otro consultorio';
  exception when insufficient_privilege then null; end;
  reset role;

  -- usuario "solo agenda": maneja turnos (cargar, mover, cancelar) y no puede cambiar nada más
  uid := gen_random_uuid();
  insert into auth.users (id, email, aud, role) values (uid, 'test-agenda@example.com', 'authenticated', 'authenticated');
  insert into public.miembros (consultorio_id, user_id, solo_agenda) values (mid, uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.turnos where id = t; assert n = 1, 'solo agenda no ve los turnos';
  select count(*) into n from public.profesionales where id = prof; assert n = 1, 'solo agenda no ve los profesionales';
  insert into public.turnos (consultorio_id, profesional_id, inicio, fin, nombre, telefono) values (mid, prof, s + interval '2 hours', s + interval '150 minutes', 'Recepción', '1122225555');
  update public.turnos set nombre = 'Movido' where id = t;
  select count(*) into n from public.turnos where id = t and nombre = 'Movido'; assert n = 1, 'solo agenda no pudo editar un turno';
  delete from public.turnos where id = t;
  update public.consultorios set nombre = 'Cambiado' where id = mid;
  update public.profesionales set nombre = 'Cambiado' where id = prof;
  delete from public.horarios where consultorio_id = mid;
  begin
    insert into storage.objects (bucket_id, name) values ('fotos', mid || '/b.jpg');
    assert false, 'solo agenda pudo subir una foto';
  exception when insufficient_privilege then null; end;
  reset role;
  select count(*) into n from public.turnos where id = t; assert n = 1, 'solo agenda pudo borrar un turno';
  select count(*) into n from public.consultorios where id = mid and nombre = 'Cambiado'; assert n = 0, 'solo agenda pudo editar el consultorio';
  select count(*) into n from public.profesionales where id = prof and nombre = 'Cambiado'; assert n = 0, 'solo agenda pudo editar un profesional';
  select count(*) into n from public.horarios where consultorio_id = mid; assert n > 0, 'solo agenda pudo borrar horarios';
  raise exception 'TESTS_OK';
end $$;
