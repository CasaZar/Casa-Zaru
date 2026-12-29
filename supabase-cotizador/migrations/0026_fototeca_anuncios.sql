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
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0025') then
    raise exception 'FALTA LA 0025: aplicar antes 0025_historial_sin_repetidos.sql. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ═════════════════════════════════════════════════════════════════════════
-- 0026 · COTIZADOR · Fototeca: «Listas para anuncios» y «Anuncios» (29-12-2026)
--
-- 1) fototeca_listas: qué foto está lista para anuncios o descartada. Las que
--    no tienen fila (o dicen por_clasificar) siguen «Por clasificar».
-- 2) fototeca_anuncios: cada pedido de anuncio con sus fotos en orden, el
--    formato, el ángulo, la nota, en qué va y el material ya armado.
--    Piden y piden cambios: hola@ y María José. Aprueba y entrega: solo hola@.
--    «Quitar» no borra: pone eliminado_at.
-- 3) Números de pieza: las tablas de la Fototeca solo aceptaban M + 4 cifras y
--    desde el 05-12 hay piezas M10973 en adelante, que no se podían marcar como
--    usadas ni corregir. Ahora aceptan 4 o 5 cifras, y las de la cámara
--    (C + carpeta + número, por ejemplo C107-0503; con «c» al final, la versión
--    con fondo claro).
-- 4) El depósito privado «fototeca» acepta además video mp4, hasta 10 MB.
--
-- Escritura SOLO por las cuatro funciones de abajo. Cada cambio deja la versión
-- anterior en la tabla _historial. Idempotente. Rollback al final.
-- ═════════════════════════════════════════════════════════════════════════

-- ── forma válida de un número de pieza (una sola definición) ──
create or replace function public.fototeca_id_valido(p text)
returns boolean language sql immutable set search_path = public, pg_temp as $$
  select coalesce(p ~ '^(M[0-9]{4,5}|g[0-9a-f]{10}|C[0-9]{3}-[0-9]{4}c?)$', false)
$$;
create or replace function public.fototeca_ids_validos(p text[])
returns boolean language sql immutable set search_path = public, pg_temp as $$
  select coalesce(bool_and(public.fototeca_id_valido(x)), false) from unnest(p) x
$$;

alter table public.fototeca_ediciones drop constraint if exists fototeca_ediciones_item_id_check;
alter table public.fototeca_ediciones add constraint fototeca_ediciones_item_id_check check (public.fototeca_id_valido(item_id));
alter table public.fototeca_usos drop constraint if exists fototeca_usos_item_id_check;
alter table public.fototeca_usos add constraint fototeca_usos_item_id_check check (public.fototeca_id_valido(item_id));

-- ── 1) listas ──
create table if not exists public.fototeca_listas (
  item_id     text primary key check (public.fototeca_id_valido(item_id)),
  estado      text not null check (estado in ('lista', 'descartada', 'por_clasificar')),
  created_at  timestamptz not null default now(),
  created_by  text default (auth.jwt() ->> 'email'),
  updated_at  timestamptz not null default now(),
  updated_by  text default (auth.jwt() ->> 'email')
);
create table if not exists public.fototeca_listas_historial (
  hid      bigint generated always as identity primary key,
  item_id  text not null,
  op       text not null check (op in ('UPDATE', 'DELETE')),
  ts       timestamptz not null default now(),
  por      text default (auth.jwt() ->> 'email'),
  antes    jsonb not null
);

-- ── 2) anuncios ──
create table if not exists public.fototeca_anuncios (
  id            bigint generated always as identity primary key,
  clave         uuid not null unique,          -- la pone el navegador: tocar dos veces no crea dos pedidos
  nombre        text not null check (length(btrim(nombre)) between 1 and 120),
  formato       text not null check (formato in ('elige', 'carrusel', 'reel', 'historia', 'anuncio')),
  angulo        text not null default '' check (length(angulo) <= 200),
  nota          text not null default '' check (length(nota) <= 2000),
  piezas        text[] not null check (cardinality(piezas) between 1 and 40 and public.fototeca_ids_validos(piezas)),
  estado        text not null default 'pedido' check (estado in ('pedido', 'por_aprobar', 'aprobado', 'listo')),
  cambio        text not null default '' check (length(cambio) <= 2000),
  material      jsonb not null default '{}'::jsonb
                check (jsonb_typeof(material) = 'object' and (material - array['resumen', 'laminas', 'video', 'textos', 'canva']) = '{}'::jsonb),
  eliminado_at  timestamptz,
  created_at    timestamptz not null default now(),
  created_by    text default (auth.jwt() ->> 'email'),
  updated_at    timestamptz not null default now(),
  updated_by    text default (auth.jwt() ->> 'email')
);
create table if not exists public.fototeca_anuncios_historial (
  hid         bigint generated always as identity primary key,
  anuncio_id  bigint not null,
  op          text not null check (op in ('UPDATE', 'DELETE')),
  ts          timestamptz not null default now(),
  por         text default (auth.jwt() ->> 'email'),
  antes       jsonb not null
);
create index if not exists fototeca_anuncios_historial_idx on public.fototeca_anuncios_historial (anuncio_id);

-- ── versión anterior de cada cambio ──
create or replace function public.fototeca_listas_hist()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.fototeca_listas_historial (item_id, op, antes) values (old.item_id, tg_op, to_jsonb(old));
  if tg_op = 'DELETE' then return old; end if;
  new.updated_at := now();
  new.updated_by := coalesce(auth.jwt() ->> 'email', new.updated_by);
  return new;
end $$;
create or replace function public.fototeca_anuncios_hist()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.fototeca_anuncios_historial (anuncio_id, op, antes) values (old.id, tg_op, to_jsonb(old));
  if tg_op = 'DELETE' then return old; end if;
  new.updated_at := now();
  new.updated_by := coalesce(auth.jwt() ->> 'email', new.updated_by);
  return new;
end $$;
drop trigger if exists fototeca_listas_hist on public.fototeca_listas;
create trigger fototeca_listas_hist before update or delete on public.fototeca_listas
  for each row execute function public.fototeca_listas_hist();
drop trigger if exists fototeca_anuncios_hist on public.fototeca_anuncios;
create trigger fototeca_anuncios_hist before update or delete on public.fototeca_anuncios
  for each row execute function public.fototeca_anuncios_hist();

-- ── permisos: leen hola@ y María José; nadie escribe directo ──
do $rls$
declare t text;
begin
  foreach t in array array['fototeca_listas', 'fototeca_listas_historial', 'fototeca_anuncios', 'fototeca_anuncios_historial'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $rls$;
drop policy if exists "contenido lee listas" on public.fototeca_listas;
create policy "contenido lee listas" on public.fototeca_listas
  for select to authenticated using (public.fototeca_marca_usos());
drop policy if exists "contenido lee anuncios" on public.fototeca_anuncios;
create policy "contenido lee anuncios" on public.fototeca_anuncios
  for select to authenticated using (public.fototeca_marca_usos());
drop policy if exists "admin lee historial listas" on public.fototeca_listas_historial;
create policy "admin lee historial listas" on public.fototeca_listas_historial
  for select to authenticated using (lower(auth.email()) = 'hola@casazaru.cl');
drop policy if exists "admin lee historial anuncios" on public.fototeca_anuncios_historial;
create policy "admin lee historial anuncios" on public.fototeca_anuncios_historial
  for select to authenticated using (lower(auth.email()) = 'hola@casazaru.cl');

-- ── escritura ──
-- Pasa 1 a 500 fotos a lista, descartada o por_clasificar. Devuelve cuántas cambiaron.
create or replace function public.fototeca_marcar_lista(p_ids text[], p_estado text)
returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare n integer;
begin
  if not public.fototeca_marca_usos() then raise exception 'Esta cuenta no puede ordenar las fotos para anuncios'; end if;
  if coalesce(array_length(p_ids, 1), 0) not between 1 and 500 then raise exception 'Hay que mandar entre 1 y 500 fotos'; end if;
  insert into public.fototeca_listas as l (item_id, estado)
  select distinct unnest(p_ids), p_estado
  on conflict (item_id) do update set estado = excluded.estado where l.estado is distinct from excluded.estado;
  get diagnostics n = row_count;
  return n;
end $$;

-- Anota un pedido de anuncio y devuelve su número. Con la misma clave devuelve el que ya estaba.
create or replace function public.fototeca_anuncio_pedir(p_clave uuid, p_nombre text, p_formato text, p_angulo text, p_nota text, p_piezas text[])
returns bigint language plpgsql security definer set search_path = public, pg_temp as $$
declare v bigint;
begin
  if not public.fototeca_marca_usos() then raise exception 'Esta cuenta no puede pedir anuncios'; end if;
  insert into public.fototeca_anuncios (clave, nombre, formato, angulo, nota, piezas)
  values (p_clave, coalesce(nullif(btrim(p_nombre), ''), 'Anuncio nuevo'), p_formato, btrim(coalesce(p_angulo, '')), btrim(coalesce(p_nota, '')), p_piezas)
  on conflict (clave) do nothing returning id into v;
  if v is null then select id into v from public.fototeca_anuncios where clave = p_clave; end if;
  return v;
end $$;

-- aprobar (solo hola@) · cambio (los dos, con el texto de qué cambiar) ·
-- quitar (hola@, o quien lo pidió mientras sigue en pedido) · restaurar (solo hola@)
create or replace function public.fototeca_anuncio_accion(p_id bigint, p_accion text, p_texto text default '')
returns text language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.fototeca_anuncios; yo text := lower(coalesce(auth.email(), '')); admin boolean;
begin
  if not public.fototeca_marca_usos() then raise exception 'Esta cuenta no puede cambiar anuncios'; end if;
  admin := yo = 'hola@casazaru.cl';
  select * into a from public.fototeca_anuncios where id = p_id for update;
  if not found then raise exception 'Ese anuncio no existe'; end if;
  if a.eliminado_at is not null and p_accion <> 'restaurar' then raise exception 'Ese anuncio ya se quitó'; end if;
  if p_accion = 'aprobar' then
    if not admin then raise exception 'Solo Casa Zaru puede aprobar'; end if;
    if a.estado = 'aprobado' then return a.estado; end if;
    if a.estado <> 'por_aprobar' then raise exception 'Ese anuncio no está por aprobar'; end if;
    update public.fototeca_anuncios set estado = 'aprobado', cambio = '' where id = p_id returning estado into a.estado;
  elsif p_accion = 'cambio' then
    if btrim(coalesce(p_texto, '')) = '' then raise exception 'Falta escribir qué hay que cambiar'; end if;
    if a.estado = 'pedido' then raise exception 'Ese anuncio todavía no tiene boceto'; end if;
    update public.fototeca_anuncios set estado = 'pedido', cambio = btrim(p_texto) where id = p_id returning estado into a.estado;
  elsif p_accion = 'quitar' then
    if not admin and not (a.estado = 'pedido' and lower(coalesce(a.created_by, '')) = yo) then
      raise exception 'Solo puedes quitar un pedido tuyo que todavía no se arma';
    end if;
    update public.fototeca_anuncios set eliminado_at = now() where id = p_id;
  elsif p_accion = 'restaurar' then
    if not admin then raise exception 'Solo Casa Zaru puede restaurar'; end if;
    update public.fototeca_anuncios set eliminado_at = null where id = p_id and eliminado_at is not null;
  else
    raise exception 'Acción desconocida: %', p_accion;
  end if;
  return a.estado;
end $$;

-- Deja el material armado: boceto (por_aprobar) o versión final (listo). Solo hola@.
create or replace function public.fototeca_anuncio_material(p_id bigint, p_estado text, p_material jsonb)
returns text language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if lower(coalesce(auth.email(), '')) <> 'hola@casazaru.cl' then raise exception 'Solo Casa Zaru puede entregar el material'; end if;
  if p_estado not in ('por_aprobar', 'listo') then raise exception 'Estado no válido: %', p_estado; end if;
  update public.fototeca_anuncios set estado = p_estado, material = p_material, cambio = ''
   where id = p_id and eliminado_at is null;
  if not found then raise exception 'Ese anuncio no existe o se quitó'; end if;
  return p_estado;
end $$;

do $permisos$
declare f text;
begin
  foreach f in array array['fototeca_marcar_lista(text[], text)', 'fototeca_anuncio_pedir(uuid, text, text, text, text, text[])',
                           'fototeca_anuncio_accion(bigint, text, text)', 'fototeca_anuncio_material(bigint, text, jsonb)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
  revoke all on function public.fototeca_listas_hist() from public, anon, authenticated;
  revoke all on function public.fototeca_anuncios_hist() from public, anon, authenticated;
end $permisos$;

-- ── 4) depósito: también videos cortos ──
update storage.buckets
   set allowed_mime_types = array['image/jpeg', 'application/json', 'video/mp4'], file_size_limit = 10485760
 where id = 'fototeca';

-- ── Comprobación (debe decir 4, 4, 0, 4, true y true) ────────────────────
select
  (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relrowsecurity and relforcerowsecurity
     and relname in ('fototeca_listas', 'fototeca_listas_historial', 'fototeca_anuncios', 'fototeca_anuncios_historial')) as tablas_con_rls,
  (select count(*) from pg_policies where tablename in ('fototeca_listas', 'fototeca_listas_historial', 'fototeca_anuncios', 'fototeca_anuncios_historial')) as politicas,
  (select count(*) from information_schema.role_table_grants where grantee in ('anon', 'authenticated') and privilege_type <> 'SELECT'
     and table_name in ('fototeca_listas', 'fototeca_listas_historial', 'fototeca_anuncios', 'fototeca_anuncios_historial')) as escritura_directa,
  (select count(*) from pg_proc where pronamespace = 'public'::regnamespace
     and proname in ('fototeca_marcar_lista', 'fototeca_anuncio_pedir', 'fototeca_anuncio_accion', 'fototeca_anuncio_material')) as funciones,
  (select 'video/mp4' = any (allowed_mime_types) and not public from storage.buckets where id = 'fototeca') as deposito_privado_con_video,
  (select public.fototeca_id_valido('M10973') and public.fototeca_id_valido('C107-0503') and not public.fototeca_id_valido('M1')) as numeros;

-- Registrar en el panel (Database → Migrations), pegándolo junto con este archivo:
-- insert into supabase_migrations.schema_migrations (version, name, statements)
-- values ('0026', 'fototeca_anuncios', array[<etiqueta m0026 entre signos $> <este archivo> <la misma etiqueta>]);

-- ══ ROLLBACK (se pierden los pedidos y las marcas: respaldar antes las 4 tablas) ══
-- drop function if exists public.fototeca_anuncio_material(bigint, text, jsonb);
-- drop function if exists public.fototeca_anuncio_accion(bigint, text, text);
-- drop function if exists public.fototeca_anuncio_pedir(uuid, text, text, text, text, text[]);
-- drop function if exists public.fototeca_marcar_lista(text[], text);
-- drop table if exists public.fototeca_anuncios_historial, public.fototeca_anuncios, public.fototeca_listas_historial, public.fototeca_listas;
-- drop function if exists public.fototeca_listas_hist();
-- drop function if exists public.fototeca_anuncios_hist();
-- update storage.buckets set allowed_mime_types = array['image/jpeg', 'application/json'], file_size_limit = 5242880 where id = 'fototeca';
-- (Los dos check de item_id se dejan ampliados: volver a M + 4 cifras fallaría si ya se marcó una pieza de 5.)
