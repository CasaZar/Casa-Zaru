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
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0019') then
    raise exception 'FALTA LA 0019: aplicar antes 0019_campanas_varias_activas.sql. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0020 · COTIZADOR · Versión anterior al EDITAR o BORRAR (28/30-11-2026)
--
-- Contrato de confiabilidad: «nunca se pierde el estado previo de una
-- cotización». Hasta hoy cotizaciones, toques, líneas, precios y config del
-- seguimiento no guardaban nada al cambiar: lo anterior solo existía en el
-- respaldo diario del PC (13:30), y solo si el PC estaba prendido. Además la
-- base registra ~200 cotizaciones borradas físicamente sin copia.
--
-- Desde esta migración, cada UPDATE o DELETE deja la fila ANTERIOR completa
-- en public.cotizador_versiones:
--   cotizaciones · toques · cotizacion_lineas · cotizador_valores (precios,
--   lo que «pisa el código») · config_seguimiento (solo UPDATE)
--
-- · No guarda nada si la fila quedó igual (UPDATE sin cambios reales).
-- · No toca las tablas de negocio: solo agrega una tabla y triggers AFTER,
--   que no pueden cambiar ni frenar lo que hace el cotizador público.
-- · Tamaño: ~8.000 ediciones de cotizaciones en toda la vida de la base, filas
--   de ~0,6 KB → unos pocos MB por año. La base pesa 57 MB de 500.
-- · Se respalda sola: respaldo-cotizador.ps1 toma todas las tablas de la API.
-- · Solo la lee el dueño (hola@casazaru.cl), igual que equipo_historial.
--
-- Antes de aplicar: mirar supabase_migrations.schema_migrations; si la 0020
-- ya existe, renumerar. Idempotente.
--
-- ROLLBACK (respaldar antes: select * from public.cotizador_versiones):
--   drop trigger if exists tr_versiones on public.cotizaciones;
--   drop trigger if exists tr_versiones on public.toques;
--   drop trigger if exists tr_versiones on public.cotizacion_lineas;
--   drop trigger if exists tr_versiones on public.cotizador_valores;
--   drop trigger if exists tr_versiones on public.config_seguimiento;
--   drop function if exists public.cotizador_versiones_guardar();
--   drop table if exists public.cotizador_versiones;
--   delete from supabase_migrations.schema_migrations where version = '0020';
-- ══════════════════════════════════════════════════════════════════════════

create table if not exists public.cotizador_versiones (
  id        bigint generated always as identity primary key,
  tabla     text        not null,
  clave     text        not null,            -- id de la fila (o clave en cotizador_valores)
  ts        timestamptz not null default now(),
  por       text,
  accion    text        not null check (accion in ('UPDATE', 'DELETE')),
  anterior  jsonb       not null
);
comment on table public.cotizador_versiones is
  'Fila ANTERIOR de cada edición o borrado de cotizaciones, toques, líneas, precios y config del seguimiento (0020). La escribe solo el trigger tr_versiones.';
create index if not exists cotizador_versiones_clave_idx on public.cotizador_versiones (tabla, clave, ts desc);
create index if not exists cotizador_versiones_ts_idx    on public.cotizador_versiones (ts desc);

create or replace function public.cotizador_versiones_guardar()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_old jsonb := to_jsonb(old);
begin
  if tg_op = 'UPDATE' and v_old = to_jsonb(new) then
    return new;   -- no cambió nada de verdad
  end if;
  insert into public.cotizador_versiones (tabla, clave, por, accion, anterior)
  values (tg_table_name,
          coalesce(v_old ->> 'id', v_old ->> 'clave', '?'),
          coalesce(auth.jwt() ->> 'email', auth.role(), current_user),
          tg_op, v_old);
  return coalesce(new, old);
end $$;
revoke all on function public.cotizador_versiones_guardar() from public, anon, authenticated;

drop trigger if exists tr_versiones on public.cotizaciones;
create trigger tr_versiones after update or delete on public.cotizaciones
  for each row execute function public.cotizador_versiones_guardar();
drop trigger if exists tr_versiones on public.toques;
create trigger tr_versiones after update or delete on public.toques
  for each row execute function public.cotizador_versiones_guardar();
drop trigger if exists tr_versiones on public.cotizacion_lineas;
create trigger tr_versiones after update or delete on public.cotizacion_lineas
  for each row execute function public.cotizador_versiones_guardar();
drop trigger if exists tr_versiones on public.cotizador_valores;
create trigger tr_versiones after update or delete on public.cotizador_valores
  for each row execute function public.cotizador_versiones_guardar();
drop trigger if exists tr_versiones on public.config_seguimiento;
create trigger tr_versiones after update on public.config_seguimiento
  for each row execute function public.cotizador_versiones_guardar();

alter table public.cotizador_versiones enable row level security;
alter table public.cotizador_versiones force  row level security;
drop policy if exists cotizador_versiones_leer on public.cotizador_versiones;
create policy cotizador_versiones_leer on public.cotizador_versiones
  for select to authenticated using (lower(auth.email()) = 'hola@casazaru.cl');
revoke all on public.cotizador_versiones from anon, authenticated;
grant select on public.cotizador_versiones to authenticated;

-- ── Comprobación (debe decir 5 triggers y 0 versiones) ───────────────────
select
  (select count(*) from pg_trigger where tgname = 'tr_versiones') as triggers_tr_versiones,
  (select count(*) from public.cotizador_versiones)                as versiones_guardadas;

-- ── Cómo recuperar (NO correr ahora; ejemplo) ────────────────────────────
--   select id, tabla, accion, ts, por, anterior from public.cotizador_versiones
--   where tabla = 'cotizaciones' and clave = '<uuid>' order by ts desc;
--   Volver atrás = update con los campos de «anterior», con el ok del dueño.
--   Una cotización borrada: insert into public.cotizaciones
--     select * from jsonb_populate_record(null::public.cotizaciones, (select anterior from public.cotizador_versiones where id = <id>));

-- Registrar en el panel (Database → Migrations), pegándolo junto con este archivo:
-- insert into supabase_migrations.schema_migrations (version, name, statements)
-- values ('0020', 'versiones_al_editar', array[<etiqueta m0020 entre signos $> <este archivo> <la misma etiqueta>]);
