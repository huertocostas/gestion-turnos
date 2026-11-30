-- Alta de un consultorio nuevo. Cambiar los valores y correr en el SQL Editor de Supabase.
-- Antes: crear el usuario del panel en Authentication > Users > Add user (con contraseña y "Auto Confirm").
with c as (
  insert into public.consultorios (slug, nombre, profesional, direccion, whatsapp, duracion_min, dias_adelante, color, obras_sociales)
  values (
    'mi-consultorio',                                  -- va en el link: /mi-consultorio
    'Mi Consultorio',
    'Odontología general · Dr. Nombre Apellido',
    'Dirección del consultorio, Ciudad',
    '5491100000000',                                   -- WhatsApp de contacto, con código de país, sin "+"
    30,                                                -- minutos por turno
    14,                                                -- días hacia adelante que se puede reservar
    '#0077b6',                                         -- color de botones y detalles
    '{Particular,OSDE,"Swiss Medical",Galeno,Medifé,"Sancor Salud",IOMA,PAMI,Otra}'
  )
  returning id
), h as (
  -- días: 0 domingo, 1 lunes ... 6 sábado
  insert into public.horarios (consultorio_id, dia_semana, desde, hasta)
  select c.id, d, t.desde, t.hasta
  from c, generate_series(1, 5) d,
       (values ('09:00'::time, '13:00'::time), ('15:00', '19:00')) t(desde, hasta)
)
-- Vincula al usuario del panel (su email) con el consultorio.
insert into public.miembros (consultorio_id, user_id)
select c.id, u.id from c, auth.users u where u.email = 'EMAIL_DEL_CONSULTORIO@ejemplo.com';
