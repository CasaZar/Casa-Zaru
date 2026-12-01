-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es del COTIZADOR (cmxqorsyxoltrakxawro). Si se pega en el SQL
-- Editor de otro proyecto, este bloque falla primero y Postgres descarta el
-- resto del script: no se aplica nada.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is not null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es del COTIZADOR (cmxqorsyxoltrakxawro) y lo estás corriendo en GESTIÓN. No se aplicó nada.';
  end if;
  if to_regclass('public.cotizaciones') is null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es del COTIZADOR (cmxqorsyxoltrakxawro) y aquí no existe la tabla cotizaciones. No se aplicó nada.';
  end if;
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0020') then
    raise exception 'FALTA LA 0020: aplicar antes 0020_versiones_al_editar.sql. No se aplicó nada.';
  end if;
  if to_regclass('public.mensajes_envios') is null then
    raise exception 'FALTA LA 0006: no existe mensajes_envios. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0021 · COTIZADOR · Bandeja: seguimiento con plantillas en el 1122 (01-12-2026)
--
-- Pedido del dueño (30-11): que el bot haga el seguimiento de las cotizaciones
-- que manda, con plantillas aprobadas por Meta (fuera de las 24 h no se puede
-- texto libre):
--   · seguimiento_1 al día 3 y seguimiento_2 al día 13 desde la cotización;
--   · retomar: para un chat que quedó más de 24 h sin respuesta nuestra.
--
-- Por qué hace falta una regla propia: el aviso + la cotización ya dejan
-- toques_sin_respuesta en 2, y la regla de la 0006 rechazaría cualquier
-- plantilla. Las plantillas tienen su propio freno, más estricto en tiempo:
--   · como máximo 2 plantillas desde el último mensaje del cliente;
--   · nunca dos días seguidos (calendario de Santiago);
--   · nunca en un chat que lleva otra persona;
--   · nunca si el chat está en pausa o el cliente dijo que no (no_contactar).
-- Las palabras prohibidas ([PRECIO], nativa, al tiro, ¡¿) siguen valiendo.
--
-- La cadencia cuelga del CHAT (no de la cotización): columnas seg_* en
-- mensajes_chats. Si el cliente responde, se borra el próximo toque (el bot
-- conversa normal); si una persona escribe (celular o panel), también.
--
-- No cambia ningún chat existente (las columnas nuevas parten vacías o en
-- 'activo' sin próximo toque). Idempotente. Rollback al final.
--
-- APLICADA el 01-12-2026 en el SQL Editor del Cotizador (pedido del dueño: «aplica la migración»).
-- Verificación: columnas 5 · plantilla 1 · rama_plantilla true · corta_cliente true · trigger 1 ·
-- con_proximo 0 · registrada 1. Cron bandeja-despachar actualizado. 12 de 12 chats en 'activo'.
-- ══════════════════════════════════════════════════════════════════════════

-- 1) Estado del seguimiento en cada chat
alter table public.mensajes_chats
  add column if not exists seg_estado      text        not null default 'activo',
  add column if not exists seg_toque       smallint    not null default 0,
  add column if not exists seg_proximo_at  timestamptz,
  add column if not exists seg_cotizado_at timestamptz,
  add column if not exists seg_producto    text;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'mensajes_chats_seg_estado_check') then
    alter table public.mensajes_chats add constraint mensajes_chats_seg_estado_check
      check (seg_estado in ('activo', 'pausado', 'no_contactar'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'mensajes_chats_seg_toque_check') then
    alter table public.mensajes_chats add constraint mensajes_chats_seg_toque_check
      check (seg_toque between 0 and 2);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'mensajes_chats_seg_producto_check') then
    alter table public.mensajes_chats add constraint mensajes_chats_seg_producto_check
      check (seg_producto is null or length(seg_producto) between 3 and 80);
  end if;
  -- un próximo toque solo existe en un chat activo y sin dueño
  if not exists (select 1 from pg_constraint where conname = 'mensajes_chats_seg_proximo_check') then
    alter table public.mensajes_chats add constraint mensajes_chats_seg_proximo_check
      check (seg_proximo_at is null or (seg_estado = 'activo' and tomado_por is null));
  end if;
end $$;

create index if not exists mensajes_chats_seg_proximo_idx
  on public.mensajes_chats (seg_proximo_at) where seg_proximo_at is not null and deleted_at is null;

-- 2) Qué plantilla lleva cada envío (null = texto libre, como siempre)
alter table public.mensajes_envios add column if not exists plantilla text;
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'mensajes_envios_plantilla_check') then
    alter table public.mensajes_envios add constraint mensajes_envios_plantilla_check
      check (plantilla is null or plantilla in ('seguimiento_1', 'seguimiento_2', 'retomar'));
  end if;
end $$;

-- 3) Freno de envíos: rama propia para plantillas
create or replace function public.mensajes_envio_permitido()
returns trigger language plpgsql as $$
declare
  c public.mensajes_chats%rowtype;
  en_curso integer;
  n_plant integer;
  hoy date := (now() at time zone 'America/Santiago')::date;
begin
  -- El bloqueo de la fila del chat pone en fila dos reservas simultáneas del mismo chat.
  select * into c from public.mensajes_chats where id = new.chat_id for update;
  if not found or c.deleted_at is not null then
    raise exception 'ENVIO RECHAZADO: el chat no existe.';
  end if;
  if c.canal <> 'whatsapp' then
    raise exception 'ENVIO RECHAZADO: por ahora solo se puede enviar por WhatsApp.';
  end if;

  if new.plantilla is null then
    if c.ultimo_entrante_at is null or c.ultimo_entrante_at < now() - interval '24 hours' then
      raise exception 'ENVIO RECHAZADO: la ventana de 24 horas está cerrada. Solo se le puede escribir con una plantilla aprobada.';
    end if;
    select count(*) into en_curso from public.mensajes_envios
     where chat_id = new.chat_id and estado = 'enviando' and created_at > now() - interval '2 minutes';
    if c.toques_sin_respuesta + en_curso >= 2 then
      raise exception 'ENVIO RECHAZADO: ya van 2 mensajes sin respuesta en este chat. No se insiste.';
    end if;
  else
    if c.ultimo_entrante_at is null then
      raise exception 'ENVIO RECHAZADO: el cliente nunca escribió; no se le manda plantilla.';
    end if;
    if c.seg_estado = 'no_contactar' then
      raise exception 'ENVIO RECHAZADO: el cliente dijo que no le interesa. No se le escribe más.';
    end if;
    if c.seg_estado = 'pausado' and new.plantilla <> 'retomar' then
      raise exception 'ENVIO RECHAZADO: el seguimiento de este chat está en pausa.';
    end if;
    -- como máximo 2 plantillas desde el último mensaje del cliente (cuentan las en curso)
    select count(*) into n_plant from public.mensajes_envios
     where chat_id = new.chat_id and plantilla is not null and estado in ('enviando', 'enviado')
       and created_at > c.ultimo_entrante_at;
    if n_plant >= 2 then
      raise exception 'ENVIO RECHAZADO: ya van 2 plantillas sin respuesta en este chat. No se insiste.';
    end if;
    -- nunca dos días seguidos
    if exists (select 1 from public.mensajes_envios
                where chat_id = new.chat_id and plantilla is not null and estado in ('enviando', 'enviado')
                  and (created_at at time zone 'America/Santiago')::date >= hoy - 1) then
      raise exception 'ENVIO RECHAZADO: ya salió una plantilla hoy o ayer en este chat. Nunca días seguidos.';
    end if;
  end if;

  if c.tomado_por is not null and lower(c.tomado_por) <> new.por and new.por <> 'hola@casazaru.cl' then
    raise exception 'ENVIO RECHAZADO: este chat lo lleva otra persona.';
  end if;
  if new.texto ~ '\[PRECIO' then
    raise exception 'ENVIO RECHAZADO: falta completar un precio. Busca [PRECIO: …] en el texto.';
  end if;
  if new.texto ~* '\mnativ[ao]s?\M' then
    raise exception 'ENVIO RECHAZADO: el texto dice «nativa». Se dice «madera noble».';
  end if;
  if new.texto ~* '\mal tiro\M' then
    raise exception 'ENVIO RECHAZADO: el texto dice «al tiro». Cámbialo por otra expresión.';
  end if;
  if new.texto ~ '[¡¿]' then
    raise exception 'ENVIO RECHAZADO: el texto usa signos de apertura (¡ o ¿). Solo van los de cierre.';
  end if;
  return new;
end $$;

-- 4) Quién escribe corta el seguimiento (mismo cuerpo de la 0011 + seg_*)
create or replace function public.mensajes_tomar_chat()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.autor = 'externo' then
    update public.mensajes_chats
       set estado = 'de_cesar', tomado_por = coalesce(tomado_por, 'cesar'), tomado_at = coalesce(tomado_at, new.enviado_at),
           seg_proximo_at = null
     where id = new.chat_id and tomado_por is null;
    update public.mensajes_borradores set estado = 'caducado'
     where chat_id = new.chat_id and estado = 'pendiente';
  elsif new.autor = 'cliente' then
    -- el cliente respondió: el bot conversa normal y la cadencia vuelve a cero
    update public.mensajes_chats
       set ultimo_entrante_at = greatest(coalesce(ultimo_entrante_at, new.enviado_at), new.enviado_at),
           toques_sin_respuesta = 0,
           estado = case when tomado_por is null then 'por_aprobar' else estado end,
           seg_proximo_at = null,
           seg_toque = 0
     where id = new.chat_id;
  elsif new.autor = 'bandeja' then
    -- una persona respondió desde el panel: el chat pasa a ser suyo
    update public.mensajes_chats
       set toques_sin_respuesta = toques_sin_respuesta + 1,
           estado = 'de_cesar',
           tomado_por = coalesce(tomado_por, lower(nullif(btrim(new.enviado_por), '')), 'cesar'),
           tomado_at = coalesce(tomado_at, new.enviado_at),
           seg_proximo_at = null
     where id = new.chat_id;
    update public.mensajes_borradores set auto_desde = null, para = 'cesar'
     where chat_id = new.chat_id and estado = 'pendiente';
  else -- automatico
    update public.mensajes_chats
       set toques_sin_respuesta = toques_sin_respuesta + 1,
           estado = case when tomado_por is null then 'esperando' else estado end
     where id = new.chat_id;
  end if;
  return new;
end $$;
revoke all on function public.mensajes_tomar_chat() from public, anon, authenticated;

-- 5) Un chat que alguien toma (botón «Tomar») pierde su próximo toque.
--    Lo hace la base para que no dependa del panel ni de la función.
create or replace function public.mensajes_chat_seg_limpiar()
returns trigger language plpgsql as $$
begin
  if new.tomado_por is not null or new.seg_estado <> 'activo' then
    new.seg_proximo_at := null;
  end if;
  return new;
end $$;
drop trigger if exists tr_mensajes_chats_seg on public.mensajes_chats;
create trigger tr_mensajes_chats_seg before update on public.mensajes_chats
  for each row execute function public.mensajes_chat_seg_limpiar();

-- 6) El reloj de cada minuto (0009) también llama a /despachar cuando hay un toque que toca,
--    solo de 8:30 a 20:00 de Chile. Mismo nombre de tarea: cron.schedule la reemplaza.
select cron.schedule('bandeja-despachar', '* * * * *', $cron$
    select net.http_post(
      url := 'https://cmxqorsyxoltrakxawro.supabase.co/functions/v1/mensajes-webhook/despachar',
      body := '{}'::jsonb,
      headers := '{"Content-Type": "application/json"}'::jsonb,
      timeout_milliseconds := 20000
    )
    where exists (
      select 1 from public.mensajes_borradores
       where estado = 'pendiente' and auto_desde is not null and auto_desde <= now()
    ) or (
      (now() at time zone 'America/Santiago')::time >= time '08:30'
      and (now() at time zone 'America/Santiago')::time < time '20:00'
      and exists (select 1 from public.mensajes_chats
                   where seg_proximo_at <= now() and deleted_at is null)
    );
  $cron$);

-- Registro
insert into supabase_migrations.schema_migrations (version, name, statements)
values ('0021', 'bandeja_seguimiento', array[
  'mensajes_chats: seg_estado (activo/pausado/no_contactar), seg_toque, seg_proximo_at, seg_cotizado_at, seg_producto + checks e índice.',
  'mensajes_envios.plantilla (seguimiento_1/seguimiento_2/retomar).',
  'mensajes_envio_permitido(): las plantillas saltan la ventana de 24 h y el tope de toques, pero máx. 2 desde el último mensaje del cliente, nunca días seguidos, nunca en pausa/no_contactar ni en chat de otro.',
  'mensajes_tomar_chat(): cliente/externo/bandeja borran el próximo toque.',
  'tr_mensajes_chats_seg: chat tomado o no activo queda sin próximo toque.',
  'cron bandeja-despachar: también llama cuando hay un toque de seguimiento que toca (8:30-20:00).'
])
on conflict (version) do nothing;

-- Verificación. Debe dar: columnas 5 · plantilla 1 · rama_plantilla true · corta_cliente true ·
-- trigger 1 · con_proximo 0 (ningún chat agendado todavía) · registrada 1.
select
  (select count(*) from information_schema.columns
    where table_schema = 'public' and table_name = 'mensajes_chats' and column_name like 'seg\_%')                   as columnas,
  (select count(*) from information_schema.columns
    where table_schema = 'public' and table_name = 'mensajes_envios' and column_name = 'plantilla')                   as plantilla,
  (select position('new.plantilla is null' in pg_get_functiondef('public.mensajes_envio_permitido()'::regprocedure)) > 0) as rama_plantilla,
  (select position('seg_toque = 0' in pg_get_functiondef('public.mensajes_tomar_chat()'::regprocedure)) > 0)         as corta_cliente,
  (select count(*) from pg_trigger where tgrelid = 'public.mensajes_chats'::regclass and tgname = 'tr_mensajes_chats_seg') as trigger,
  (select count(*) from public.mensajes_chats where seg_proximo_at is not null)                                       as con_proximo,
  (select count(*) from supabase_migrations.schema_migrations where version = '0021')                                 as registrada;

-- Rollback (NO correr junto con lo de arriba; respaldar antes
--   select id, seg_estado, seg_toque, seg_proximo_at, seg_cotizado_at, seg_producto from public.mensajes_chats
--   where seg_cotizado_at is not null or seg_estado <> 'activo';):
--   drop trigger if exists tr_mensajes_chats_seg on public.mensajes_chats;
--   drop function if exists public.mensajes_chat_seg_limpiar();
--   volver a crear mensajes_tomar_chat() con el cuerpo de la 0011 y
--   mensajes_envio_permitido() con el cuerpo de la 0006;
--   alter table public.mensajes_envios drop constraint if exists mensajes_envios_plantilla_check, drop column if exists plantilla;
--   drop index if exists public.mensajes_chats_seg_proximo_idx;
--   alter table public.mensajes_chats
--     drop constraint if exists mensajes_chats_seg_proximo_check, drop constraint if exists mensajes_chats_seg_producto_check,
--     drop constraint if exists mensajes_chats_seg_toque_check,   drop constraint if exists mensajes_chats_seg_estado_check,
--     drop column if exists seg_producto, drop column if exists seg_cotizado_at, drop column if exists seg_proximo_at,
--     drop column if exists seg_toque, drop column if exists seg_estado;
--   volver a crear la tarea bandeja-despachar con el comando de la 0009 (solo borradores agendados);
--   delete from supabase_migrations.schema_migrations where version = '0021';
