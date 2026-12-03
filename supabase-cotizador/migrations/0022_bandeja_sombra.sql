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
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0021') then
    raise exception 'FALTA LA 0021: aplicar antes 0021_bandeja_seguimiento.sql. No se aplicó nada.';
  end if;
  if to_regclass('public.mensajes_borradores') is null then
    raise exception 'FALTA LA 0004: no existe mensajes_borradores. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0022 · COTIZADOR · Bandeja: motor 2 en sombra (03-12-2026)
--
-- Etapa 2 de la propuesta «que el 1122 trabaje como el 0141» (ok del dueño,
-- 03-12: «dale con la etapa 2»). Por cada mensaje de cliente, el motor 2
-- escribe lo que habría respondido y queda acá, al lado del borrador del
-- motor de hoy, para compararlos en el panel. NUNCA se envía: esta tabla no
-- la lee ningún camino de envío, y su link de cotización es de mentira
-- (código SOMBRA, no se guarda en mensajes_links).
--
--   mensajes_sombra   una fila por mensaje de cliente (mensaje_id único).
--                     tipo: texto (habría respondido) · cesar (habría pasado a César)
--                           · nada (no habría respondido).
--
-- Solo escribe la función (llave de servidor). El equipo de la bandeja solo lee.
-- Idempotente. Rollback al final.
--
-- APLICADA el 03-12-2026 en el SQL Editor del Cotizador (ok del dueño: «dale con la etapa 2»), cargada
-- desde el commit 35fdf45 (hash coincidente). Verificación: tabla 1 · rls_force true · politicas 1 ·
-- anon_lee false · registrada 1.
-- ══════════════════════════════════════════════════════════════════════════

create table if not exists public.mensajes_sombra (
  id          bigint generated always as identity primary key,
  chat_id     bigint not null references public.mensajes_chats(id),
  mensaje_id  bigint not null unique references public.mensajes(id),
  tipo        text not null check (tipo in ('texto', 'cesar', 'nada')),
  texto       text not null default '' check (length(texto) <= 6000),
  motivo      text not null default '' check (length(motivo) <= 600),
  datos       jsonb not null default '{}'::jsonb check (jsonb_typeof(datos) = 'object'),
  deleted_at  timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  updated_by  text not null default coalesce(auth.jwt() ->> 'email', 'mensajes-webhook')
);
create index if not exists mensajes_sombra_chat_idx on public.mensajes_sombra (chat_id, created_at);

drop trigger if exists tr_mensajes_sombra_sellar on public.mensajes_sombra;
create trigger tr_mensajes_sombra_sellar before update on public.mensajes_sombra
  for each row execute function public.mensajes_sellar();
drop trigger if exists tr_mensajes_sombra_hist on public.mensajes_sombra;
create trigger tr_mensajes_sombra_hist after update or delete on public.mensajes_sombra
  for each row execute function public.mensajes_historial_guardar();

alter table public.mensajes_sombra enable row level security;
alter table public.mensajes_sombra force  row level security;
drop policy if exists mensajes_sombra_leer on public.mensajes_sombra;
create policy mensajes_sombra_leer on public.mensajes_sombra
  for select to authenticated using (public.mensajes_puede_leer());
revoke all on public.mensajes_sombra from anon, authenticated;
grant select on public.mensajes_sombra to authenticated;

insert into supabase_migrations.schema_migrations (version, name, statements)
values ('0022', 'bandeja_sombra', array[
  'mensajes_sombra: lo que habría respondido el motor 2 por cada mensaje de cliente (nunca se envía).',
  'Sellos, historial, RLS + FORCE; el equipo de la bandeja solo lee, escribe la función.'
])
on conflict (version) do nothing;

-- Verificación. Debe dar: tabla 1 · rls_force true · politicas 1 · anon_lee false · registrada 1.
select
  (select count(*) from information_schema.tables where table_schema = 'public' and table_name = 'mensajes_sombra') as tabla,
  (select relforcerowsecurity from pg_class where oid = 'public.mensajes_sombra'::regclass)                         as rls_force,
  (select count(*) from pg_policies where tablename = 'mensajes_sombra')                                           as politicas,
  has_table_privilege('anon', 'public.mensajes_sombra', 'select')                                                  as anon_lee,
  (select count(*) from supabase_migrations.schema_migrations where version = '0022')                              as registrada;

-- Rollback (NO correr junto con lo de arriba; antes apagar la sombra en la función con SOMBRA2=no
-- y respaldar: select * from public.mensajes_sombra;):
--   drop table if exists public.mensajes_sombra;
--   delete from supabase_migrations.schema_migrations where version = '0022';
