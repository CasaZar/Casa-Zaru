-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es de GESTIÓN (padnttpgzuotxeipjrry). Si se pega en el SQL
-- Editor de otro proyecto, este bloque falla primero y Postgres descarta el
-- resto del script: no se aplica nada.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es de GESTIÓN (padnttpgzuotxeipjrry) y aquí no existe gestion_pedidos. No se aplicó nada.';
  end if;
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0037') then
    raise exception 'FALTA LA 0037: aplicar antes 0037_b2b_referidos_historial.sql. No se aplicó nada.';
  end if;
  if to_regprocedure('public.zaru_rol()') is null then
    raise exception 'Falta public.zaru_rol(): revisar antes de seguir. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0038 · GESTIÓN · Versión anterior al EDITAR (28/30-11-2026)
--
-- Contrato de confiabilidad: «nunca se pierde el estado previo de un pedido,
-- pago o cotización». Hasta hoy las tablas de pedidos solo guardaban la fila
-- al BORRAR (tr_papelera → gestion_borrados). Si alguien editaba mal un
-- pedido o un pago, o un api(...,'PUT') pisaba el data entero, lo anterior
-- solo existía en el respaldo de las 03:00 / 18:00.
--
-- Desde esta migración, cada UPDATE de estas tablas deja la fila ANTERIOR
-- completa en public.gestion_versiones:
--   gestion_pedidos · gestion_finanzas · gestion_produccion
--   gestion_costos  · gestion_pixel    · gestion_documentos
-- gestion_documentos además guarda los DELETE (no tiene papelera).
-- Las demás siguen con su papelera de siempre para los borrados.
--
-- · No guarda nada si lo único que cambió es la marca de sincronización
--   (mirror_run / synced_at): la app a veces reescribe la fila igual.
-- · No toca las tablas de negocio (sin columnas nuevas, sin cambiar datos):
--   solo agrega una tabla y triggers AFTER, que no pueden cambiar la fila.
-- · Tamaño: con el ritmo actual (~6.000 ediciones en toda la vida de la base,
--   filas de 1-3 KB) son unos pocos MB por año. La base pesa 23 MB de 500.
-- · Se respalda sola: gestion-respaldo-v2 descubre las tablas en cada corrida.
-- · Solo la lee un admin. Nadie la escribe a mano (solo el trigger).
--
-- Cómo recuperar una versión: ver el ejemplo al final del archivo.
--
-- Antes de aplicar: mirar supabase_migrations.schema_migrations; si la 0038
-- ya existe, renumerar. Idempotente.
--
-- ROLLBACK (respaldar antes: select * from public.gestion_versiones):
--   drop trigger if exists tr_versiones on public.gestion_pedidos;
--   drop trigger if exists tr_versiones on public.gestion_finanzas;
--   drop trigger if exists tr_versiones on public.gestion_produccion;
--   drop trigger if exists tr_versiones on public.gestion_costos;
--   drop trigger if exists tr_versiones on public.gestion_pixel;
--   drop trigger if exists tr_versiones on public.gestion_documentos;
--   drop function if exists public.gestion_versiones_guardar();
--   drop table if exists public.gestion_versiones;
--   delete from supabase_migrations.schema_migrations where version = '0038';
-- ══════════════════════════════════════════════════════════════════════════

create table if not exists public.gestion_versiones (
  id        bigint generated always as identity primary key,
  tabla     text        not null,
  clave     text        not null,            -- num del pedido (o id del documento)
  ts        timestamptz not null default now(),
  por       text,
  accion    text        not null check (accion in ('UPDATE', 'DELETE')),
  anterior  jsonb       not null
);
comment on table public.gestion_versiones is
  'Fila ANTERIOR de cada edición de pedidos, finanzas, producción, costos, pixel y documentos (0038). La escribe solo el trigger tr_versiones.';
create index if not exists gestion_versiones_clave_idx on public.gestion_versiones (tabla, clave, ts desc);
create index if not exists gestion_versiones_ts_idx    on public.gestion_versiones (ts desc);

create or replace function public.gestion_versiones_guardar()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_old jsonb := to_jsonb(old);
  v_clave text;
begin
  if tg_op = 'UPDATE'
     and (v_old - 'mirror_run' - 'synced_at') = (to_jsonb(new) - 'mirror_run' - 'synced_at') then
    return new;   -- no cambió nada de verdad
  end if;
  v_clave := coalesce(v_old ->> 'num', v_old ->> 'id');
  if tg_table_name = 'gestion_documentos' then
    v_clave := v_old ->> 'id';
  end if;
  insert into public.gestion_versiones (tabla, clave, por, accion, anterior)
  values (tg_table_name, v_clave,
          coalesce(auth.jwt() ->> 'email', current_user), tg_op, v_old);
  return coalesce(new, old);
end $$;
revoke all on function public.gestion_versiones_guardar() from public, anon, authenticated;

drop trigger if exists tr_versiones on public.gestion_pedidos;
create trigger tr_versiones after update on public.gestion_pedidos
  for each row execute function public.gestion_versiones_guardar();
drop trigger if exists tr_versiones on public.gestion_finanzas;
create trigger tr_versiones after update on public.gestion_finanzas
  for each row execute function public.gestion_versiones_guardar();
drop trigger if exists tr_versiones on public.gestion_produccion;
create trigger tr_versiones after update on public.gestion_produccion
  for each row execute function public.gestion_versiones_guardar();
drop trigger if exists tr_versiones on public.gestion_costos;
create trigger tr_versiones after update on public.gestion_costos
  for each row execute function public.gestion_versiones_guardar();
drop trigger if exists tr_versiones on public.gestion_pixel;
create trigger tr_versiones after update on public.gestion_pixel
  for each row execute function public.gestion_versiones_guardar();
drop trigger if exists tr_versiones on public.gestion_documentos;
create trigger tr_versiones after update or delete on public.gestion_documentos
  for each row execute function public.gestion_versiones_guardar();

alter table public.gestion_versiones enable row level security;
alter table public.gestion_versiones force  row level security;
drop policy if exists gestion_versiones_leer on public.gestion_versiones;
create policy gestion_versiones_leer on public.gestion_versiones
  for select to authenticated using (public.zaru_rol() = 'admin');
revoke all on public.gestion_versiones from anon, authenticated;
grant select on public.gestion_versiones to authenticated;

-- ── Comprobación (debe decir 6 triggers y 0 versiones) ───────────────────
select
  (select count(*) from pg_trigger where tgname = 'tr_versiones') as triggers_tr_versiones,
  (select count(*) from public.gestion_versiones)                  as versiones_guardadas;

-- ── Cómo recuperar (NO correr ahora; ejemplo) ────────────────────────────
-- 1) Ver las versiones de un pedido, la más nueva primero:
--      select id, tabla, ts, por, anterior->'data' from public.gestion_versiones
--      where clave = '1451' order by ts desc;
-- 2) Volver una tabla de ese pedido a una versión (con el ok del dueño; la
--    edición actual queda a su vez guardada como versión, así que es reversible):
--      update public.gestion_finanzas set data = (select anterior->'data'
--        from public.gestion_versiones where id = <id>) where num = '1451';

-- Registrar en el panel (Database → Migrations), pegándolo junto con este archivo:
-- insert into supabase_migrations.schema_migrations (version, name, statements)
-- values ('0038', 'versiones_al_editar', array[<etiqueta m0038 entre signos $> <este archivo> <la misma etiqueta>]);
