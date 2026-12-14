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
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0024') then
    raise exception 'FALTA LA 0024: aplicar antes 0024_fototeca_sin_emerge.sql. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ═════════════════════════════════════════════════════════════════════════
-- 0025 · COTIZADOR · El historial no guarda copias de lo que no cambió (13-12-2026)
--
-- Cada revisión del WhatsApp 5558 vuelve a subir los ~200 ejemplos del bot
-- (upsert en mensajes_ejemplos) aunque no hayan cambiado. El trigger guardaba
-- una versión por cada uno: 21.437 de las 22.191 filas de mensajes_historial
-- eran copias idénticas. Eso duplicaba el peso de cada respaldo, gastaba la
-- cuota de transferencia y cortaba el respaldo en la nube (CPU Time exceeded).
--
-- Ahora un UPDATE que solo mueve updated_at / updated_by no genera historial.
-- Todo cambio real y todo DELETE se guarda igual que antes. Vale para todas las
-- tablas que usan esta función (chats, mensajes, borradores, envíos, links,
-- ejemplos, guía, frases, push, sombra y campanas).
--
-- APLICADA y registrada el 14-12-2026 (con ok del usuario).
--
-- No borra ni cambia ninguna fila existente: eso va aparte, en
-- supabase-cotizador/limpiar-historial-repetido.sql.
--
-- ROLLBACK:
--   create or replace function public.mensajes_historial_guardar()
--   returns trigger language plpgsql security definer set search_path = public as $$
--   begin
--     insert into public.mensajes_historial (tabla, fila_id, accion, anterior)
--     values (tg_table_name, old.id, lower(tg_op), to_jsonb(old));
--     return coalesce(new, old);
--   end $$;
--   delete from supabase_migrations.schema_migrations where version = '0025';
-- ═════════════════════════════════════════════════════════════════════════

create or replace function public.mensajes_historial_guardar()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $fn$
begin
  if tg_op = 'UPDATE'
     and (to_jsonb(new) - array['updated_at', 'updated_by'])
       = (to_jsonb(old) - array['updated_at', 'updated_by']) then
    return new;
  end if;
  insert into public.mensajes_historial (tabla, fila_id, accion, anterior)
  values (tg_table_name, old.id, lower(tg_op), to_jsonb(old));
  return coalesce(new, old);
end $fn$;
revoke all on function public.mensajes_historial_guardar() from public, anon, authenticated;

-- ── Prueba, sin dejar rastro ─────────────────────────────────────────────
-- Toca un ejemplo sin cambiarlo (0 filas nuevas) y después lo cambia de verdad
-- (1 fila nueva). El bloque interno termina siempre en excepción, así que los
-- dos cambios se deshacen. Si algo no calza, no se aplica nada.
do $prueba$
declare
  v_id bigint; v_antes bigint; v_igual bigint; v_cambio bigint;
begin
  select id into v_id from public.mensajes_ejemplos order by id limit 1;
  if v_id is null then return; end if;
  begin
    select count(*) into v_antes from public.mensajes_historial;
    update public.mensajes_ejemplos set respuesta = respuesta where id = v_id;
    select count(*) - v_antes into v_igual from public.mensajes_historial;
    update public.mensajes_ejemplos set activo = not activo where id = v_id;
    select count(*) - v_antes into v_cambio from public.mensajes_historial;
    raise exception 'deshacer_prueba';
  exception when raise_exception then
    if sqlerrm <> 'deshacer_prueba' then raise; end if;
  end;
  if v_igual <> 0 or v_cambio <> 1 then
    raise exception 'PRUEBA FALLIDA: sin cambio dejó % filas (debía 0) y con cambio % (debía 1). No se aplicó nada.', v_igual, v_cambio;
  end if;
end
$prueba$;

-- ── Registro en schema_migrations ────────────────────────────────────────
insert into supabase_migrations.schema_migrations (version, name, statements)
values ('0025', 'historial_sin_repetidos', array[
  'create or replace function mensajes_historial_guardar(): un UPDATE que solo mueve updated_at/updated_by no guarda historial',
  '(ver supabase-cotizador/migrations/0025_historial_sin_repetidos.sql)'
])
on conflict (version) do nothing;

-- ── Comprobación (debe decir true y 1) ───────────────────────────────────
select
  (select prosrc like '%updated_by%' from pg_proc
    where oid = 'public.mensajes_historial_guardar()'::regprocedure)                  as historial_sin_repetidos,
  (select count(*) from supabase_migrations.schema_migrations where version = '0025') as registrada;
