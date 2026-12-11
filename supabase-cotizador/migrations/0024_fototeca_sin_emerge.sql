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
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0023') then
    raise exception 'FALTA LA 0023: aplicar antes 0023_claude_mcp_escritura.sql. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ═════════════════════════════════════════════════════════════════════════
-- 0024 · COTIZADOR · Emerge ya no entra a la Fototeca (11-12-2026)
--
-- Emerge.smm (contenido) dejó de trabajar con Casa Zaru. Se le quita todo:
--   1) su correo sale de las tres políticas que lo nombraban (bucket
--      «fototeca», fototeca_ediciones, fototeca_usos) y de fototeca_marca_usos();
--   2) su cuenta de Auth queda BLOQUEADA (banned_until a 100 años) y se le
--      cierran las sesiones abiertas, para que no pueda volver a entrar ni
--      renovar el token. La cuenta NO se borra: se puede reactivar.
--
-- No se toca ningún dato: los usos que marcó en fototeca_usos se quedan
-- (son historia de qué se publicó). María José y César siguen igual.
--
-- ROLLBACK (si vuelve a trabajar con nosotros):
--   update auth.users set banned_until = null where lower(email) = 'emerge.smm@gmail.com';
--   y volver a crear las 3 políticas y la función con 'emerge.smm@gmail.com'
--   en la lista (están tal cual en 0001_estado_actual.sql, líneas 478, 895,
--   898 y 985).
-- ═════════════════════════════════════════════════════════════════════════

-- 1) Políticas y función, sin Emerge --------------------------------------
drop policy if exists "equipo lee fototeca" on storage.objects;
create policy "equipo lee fototeca" on storage.objects
  as permissive for select to authenticated
  using (bucket_id = 'fototeca'
         and lower(auth.email()) = any (array['hola@casazaru.cl', 'crodriguez.casazaru@gmail.com']));

drop policy if exists "lectores fototeca leen ediciones" on public.fototeca_ediciones;
create policy "lectores fototeca leen ediciones" on public.fototeca_ediciones
  as permissive for select to authenticated
  using (lower(auth.email()) = any (array['hola@casazaru.cl', 'crodriguez.casazaru@gmail.com']));

drop policy if exists "lectores fototeca leen usos" on public.fototeca_usos;
create policy "lectores fototeca leen usos" on public.fototeca_usos
  as permissive for select to authenticated
  using (lower(auth.email()) = any (array['hola@casazaru.cl', 'crodriguez.casazaru@gmail.com',
                                          'mariajose.mgrunen@gmail.com']));

create or replace function public.fototeca_marca_usos()
  returns boolean
  language sql
  stable security definer
  set search_path to 'public', 'pg_temp'
as $fn$
  select lower(coalesce(auth.email(), '')) in ('hola@casazaru.cl', 'mariajose.mgrunen@gmail.com')
$fn$;

-- 2) Cuenta bloqueada y sesiones cerradas ---------------------------------
update auth.users
   set banned_until = now() + interval '100 years'
 where lower(email) = 'emerge.smm@gmail.com';

delete from auth.sessions
 where user_id in (select id from auth.users where lower(email) = 'emerge.smm@gmail.com');

-- ── Comprobación (debe decir 0, 0, true y 0) ─────────────────────────────
select
  (select count(*) from pg_policies
    where coalesce(qual, '') || coalesce(with_check, '') ilike '%emerge%')            as politicas_con_emerge,
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f' and p.prosrc ilike '%emerge%')     as funciones_con_emerge,
  (select banned_until > now() + interval '50 years' from auth.users
    where lower(email) = 'emerge.smm@gmail.com')                                      as cuenta_bloqueada,
  (select count(*) from auth.sessions s join auth.users u on u.id = s.user_id
    where lower(u.email) = 'emerge.smm@gmail.com')                                    as sesiones_abiertas;

-- Registrar en el panel (Database → Migrations), pegándolo junto con este archivo:
-- insert into supabase_migrations.schema_migrations (version, name, statements)
-- values ('0024', 'fototeca_sin_emerge', array[<etiqueta m0024 entre signos $> <este archivo> <la misma etiqueta>]);
