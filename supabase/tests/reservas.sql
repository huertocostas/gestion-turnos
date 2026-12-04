-- Prueba de reservas. Corre todo dentro de un bloque que al final se deshace:
-- si termina con el error 'TESTS_OK', todas las pruebas pasaron y no quedó nada guardado.
do $$
declare
  cid uuid; p1 uuid; p2 uuid; pinactivo uuid; ajeno uuid; n_ajeno_c uuid;
  d date;
  s1 timestamptz;
  s2 timestamptz;
  tok uuid;
  n int;
  falla text;
begin
  insert into public.consultorios (slug, nombre, duracion_min, dias_adelante)
  values ('test-reservas', 'Test', 30, 14) returning id into cid;
  insert into public.profesionales (consultorio_id, nombre, especialidad) values (cid, 'Dra. Uno', 'General') returning id into p1;
  insert into public.profesionales (consultorio_id, nombre, especialidad) values (cid, 'Dr. Dos', 'Ortodoncia') returning id into p2;
  insert into public.profesionales (consultorio_id, nombre, activo) values (cid, 'Dr. Inactivo', false) returning id into pinactivo;
  insert into public.horarios (consultorio_id, profesional_id, dia_semana, desde, hasta)
  select cid, p, g, '09:00', '10:00' from generate_series(0, 6) g, unnest(array[p1, p2, pinactivo]) p;
  -- un profesional de otro consultorio
  insert into public.consultorios (slug, nombre) values ('test-ajeno', 'Ajeno') returning id into n_ajeno_c;
  insert into public.profesionales (consultorio_id, nombre) values (n_ajeno_c, 'Dr. Ajeno') returning id into ajeno;

  d := (now() at time zone 'America/Argentina/Buenos_Aires')::date + 1;
  select min(slot), max(slot) into s1, s2 from public.slots_libres('test-reservas', d, p1);
  select count(*) into n from public.slots_libres('test-reservas', d, p1) where libre;
  assert n = 2, 'mañana tiene que haber 2 horarios libres, hay ' || n;

  -- reserva válida
  tok := (public.reservar('test-reservas', p1, s1, 'Ana Gómez', '11 2345-6789', '30.123.456', 'OSDE', '', 'Control') ->> 'token')::uuid;
  assert tok is not null, 'la reserva válida no devolvió token';
  select count(*) into n from public.turnos where consultorio_id = cid and telefono = '1123456789' and dni = '30123456';
  assert n = 1, 'teléfono y DNI se tienen que guardar solo con números';

  -- mismo horario y mismo profesional: rechazado
  begin
    perform public.reservar('test-reservas', p1, s1, 'Otro Paciente', '1199998888');
    assert false, 'permitió reservar un horario ocupado';
  exception when raise_exception then falla := sqlerrm; end;
  assert falla like 'Ese horario ya no está disponible%', 'mensaje inesperado: ' || falla;

  -- mismo horario con otro profesional: permitido
  perform public.reservar('test-reservas', p2, s1, 'Otro Paciente', '1199998888');

  -- la base impide la superposición del mismo profesional aunque se saltee la función
  begin
    insert into public.turnos (consultorio_id, profesional_id, inicio, fin, nombre, telefono)
    values (cid, p1, s1 + interval '10 minutes', s1 + interval '40 minutes', 'Directo', '1100000000');
    assert false, 'la base permitió dos turnos superpuestos';
  exception when exclusion_violation then null; end;

  -- un profesional de otro consultorio no se puede usar
  select count(*) into n from public.slots_libres('test-reservas', d, ajeno);
  assert n = 0, 'ofrece horarios de un profesional de otro consultorio';
  begin
    insert into public.turnos (consultorio_id, profesional_id, inicio, fin, nombre, telefono)
    values (cid, ajeno, s2, s2 + interval '30 minutes', 'Cruzado', '1100000001');
    assert false, 'la base aceptó un profesional de otro consultorio';
  exception when foreign_key_violation then null; end;

  -- un profesional inactivo no ofrece horarios
  select count(*) into n from public.slots_libres('test-reservas', d, pinactivo);
  assert n = 0, 'un profesional inactivo ofrece horarios';

  -- horario que no es un turno válido (09:15)
  begin
    perform public.reservar('test-reservas', p1, s1 + interval '15 minutes', 'Fuera Grilla', '1177776666');
    assert false, 'permitió reservar fuera de la grilla';
  exception when raise_exception then null; end;

  -- datos inválidos
  begin
    perform public.reservar('test-reservas', p1, s2, 'A', '1177776666');
    assert false, 'aceptó un nombre de 1 letra';
  exception when raise_exception then null; end;
  begin
    perform public.reservar('test-reservas', p1, s2, 'Ana Gómez', '123');
    assert false, 'aceptó un teléfono de 3 dígitos';
  exception when raise_exception then null; end;

  -- bloqueo de un profesional: solo afecta a ese profesional
  insert into public.bloqueos (consultorio_id, profesional_id, desde, hasta, motivo) values (cid, p1, s2, s2 + interval '30 minutes', 'Trámite');
  select libre into strict falla from public.slots_libres('test-reservas', d, p1) where slot = s2;
  assert falla = 'false', 'un horario bloqueado figura libre';
  select libre into strict falla from public.slots_libres('test-reservas', d, p2) where slot = s2;
  assert falla = 'true', 'el bloqueo de un profesional afectó a otro';
  begin
    perform public.reservar('test-reservas', p1, s2, 'Bloq Ueado', '1155554444');
    assert false, 'permitió reservar en un bloqueo';
  exception when raise_exception then null; end;

  -- bloqueo de todo el consultorio: afecta a todos
  insert into public.bloqueos (consultorio_id, desde, hasta, motivo) values (cid, s2, s2 + interval '30 minutes', 'Feriado');
  select libre into strict falla from public.slots_libres('test-reservas', d, p2) where slot = s2;
  assert falla = 'false', 'el bloqueo del consultorio no afectó a todos';

  -- tope de 2 turnos pendientes por teléfono
  perform public.reservar('test-reservas', p1, (select min(slot) from public.slots_libres('test-reservas', d + 1, p1)), 'Ana Gómez', '1123456789');
  begin
    perform public.reservar('test-reservas', p1, (select max(slot) from public.slots_libres('test-reservas', d + 1, p1)), 'Ana Gómez', '1123456789');
    assert false, 'permitió un tercer turno pendiente con el mismo teléfono';
  exception when raise_exception then falla := sqlerrm; end;
  assert falla like 'Ya tenés 2 turnos%', 'mensaje inesperado: ' || falla;

  -- cancelar libera el horario; cancelar dos veces falla
  assert (public.turno_por_token(tok) ->> 'profesional') = 'Dra. Uno', 'el turno no muestra su profesional';
  assert (public.turno_por_token(tok) ->> 'cancelable')::boolean, 'el turno debería poder cancelarse';
  perform public.cancelar_turno(tok);
  select count(*) into n from public.slots_libres('test-reservas', d, p1) where slot = s1 and libre;
  assert n = 1, 'cancelar no liberó el horario';
  begin
    perform public.cancelar_turno(tok);
    assert false, 'permitió cancelar dos veces';
  exception when raise_exception then null; end;

  -- borrar un profesional con turnos está prohibido
  begin
    delete from public.profesionales where id = p2;
    assert false, 'permitió borrar un profesional con turnos';
  exception when foreign_key_violation then null; end;

  -- fuera del rango de días: sin horarios
  select count(*) into n from public.slots_libres('test-reservas', d + 30, p1);
  assert n = 0, 'ofrece horarios más allá de dias_adelante';
  select count(*) into n from public.slots_libres('no-existe', d, p1);
  assert n = 0, 'devolvió horarios de un consultorio inexistente';

  -- datos públicos: solo profesionales activos
  select json_array_length(public.consultorio_publico('test-reservas') -> 'profesionales') into n;
  assert n = 2, 'los datos públicos tienen que mostrar 2 profesionales activos, muestran ' || n;
  assert (public.consultorio_publico('test-reservas') -> 'servicios')::text = '[]', 'los datos públicos no traen servicios';

  -- RLS: un usuario logueado que no es miembro no ve nada
  perform set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.turnos;
  assert n = 0, 'un usuario ajeno ve turnos';
  select count(*) into n from public.profesionales;
  assert n = 0, 'un usuario ajeno ve profesionales';
  reset role;

  -- los pacientes (anon) no pueden leer tablas
  set local role anon;
  begin
    select count(*) into n from public.turnos;
    assert false, 'anon puede leer turnos';
  exception when insufficient_privilege then null; end;
  begin
    select count(*) into n from public.profesionales;
    assert false, 'anon puede leer profesionales';
  exception when insufficient_privilege then null; end;
  assert public.consultorio_publico('test-reservas') ->> 'nombre' = 'Test', 'anon no puede ver los datos públicos';
  reset role;

  raise exception 'TESTS_OK';
end;
$$;
