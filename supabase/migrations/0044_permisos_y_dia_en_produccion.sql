-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es de GESTIÓN (padnttpgzuotxeipjrry). Si se pega en el SQL
-- Editor de otro proyecto, este bloque falla primero y Postgres descarta el
-- resto del script: no se aplica nada.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es de GESTIÓN (padnttpgzuotxeipjrry) y aquí no existe gestion_pedidos. No se aplicó nada.';
  end if;
  if to_regprocedure('public.claude_mover_envio(text,date,text,text,text,boolean)') is null then
    raise exception 'FALTA LA 0040 (claude_mover_envio). No se aplicó nada.';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version = '0044' and name <> 'permisos_y_dia_en_produccion') then
    raise exception 'La 0044 ya existe con otro nombre: hay que renumerar este archivo. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0044 · GESTIÓN · Dos permisos que sobran y el día de envío en Producción
--                  (02-01-2027, revisión de código)
--
-- 1) reemplazar_coleccion() borra y reescribe una tabla entera. La usaba la
--    app antigua; hoy nada la llama, pero cualquier usuario con sesión (también
--    César o el taller) podía ejecutarla. Queda solo para el servidor.
-- 2) gestion_historial se podía EDITAR. Un historial solo se agrega: se quita
--    la edición. Leer, agregar y borrar (solo admin) siguen igual. La app
--    publicada el 02-01-2027 ya agrega sin editar.
-- 3) claude_mover_envio() cambiaba el día en Pedidos, pero en Producción solo
--    la semana, y el taller quedaba con el día viejo. Ahora cambia los dos.
--
-- No cambia ninguna fila. Idempotente. Rollback al final.
-- ══════════════════════════════════════════════════════════════════════════

revoke execute on function public.reemplazar_coleccion(text, jsonb) from public, anon, authenticated;

drop policy if exists usuarios_editar on public.gestion_historial;

do $mover$
declare
  v_def text := pg_get_functiondef('public.claude_mover_envio(text,date,text,text,text,boolean)'::regprocedure);
  v_de  text[] := array[
    $a$and data ->> 'envio' is distinct from v_sem$a$,
    $a$set data = jsonb_set(data, '{envio}', to_jsonb(v_sem)) where num = r.num$a$,
    $a$'despues', jsonb_set(r.data, '{envio}', to_jsonb(v_sem))$a$];
  v_a   text[] := array[
    $a$and (data ->> 'envio' is distinct from v_sem or data ->> 'dia_envio' is distinct from p_fecha::text)$a$,
    $a$set data = data || jsonb_build_object('envio', v_sem, 'dia_envio', p_fecha::text) where num = r.num$a$,
    $a$'despues', r.data || jsonb_build_object('envio', v_sem, 'dia_envio', p_fecha::text)$a$];
  i int;
begin
  if position(v_a[1] in v_def) > 0 then return; end if;   -- ya estaba aplicada
  for i in 1..3 loop
    if (length(v_def) - length(replace(v_def, v_de[i], ''))) / length(v_de[i]) <> 1 then
      raise exception 'claude_mover_envio no es la que se esperaba (parte %). No se aplicó nada.', i;
    end if;
    v_def := replace(v_def, v_de[i], v_a[i]);
  end loop;
  execute v_def;
end
$mover$;


-- ── Prueba automática ────────────────────────────────────────────────────
-- Se hace pasar por un usuario, agrega una línea de mentira al historial,
-- intenta editarla, y DESHACE todo. Si algo no calza, no se aplica nada.
do $prueba$
declare
  v_correo text;
  v_num    text;
  v_filas  integer;
  v_agrega boolean := false;
  v_edita  boolean := true;
begin
  select email into v_correo from public.gestion_usuarios where rol = 'admin' order by email limit 1;
  select num into v_num from public.gestion_pedidos order by num desc limit 1;
  begin
    perform set_config('request.jwt.claims',
      json_build_object('email', v_correo, 'role', 'authenticated')::text, true);
    set local role authenticated;
    insert into public.gestion_historial (num, ts, entry) values (v_num, 'PRUEBA-0044', '{"accion":"prueba"}');
    get diagnostics v_filas = row_count;
    v_agrega := v_filas = 1;
    begin
      update public.gestion_historial set entry = '{"accion":"cambiada"}' where num = v_num and ts = 'PRUEBA-0044';
      get diagnostics v_filas = row_count;
      v_edita := v_filas > 0;
    exception when insufficient_privilege then v_edita := false;
    end;
    raise exception using errcode = 'ZZ044', message = 'deshacer la prueba';
  exception when sqlstate 'ZZ044' then null;
  end;
  if not v_agrega then raise exception 'PRUEBA FALLIDA: no se pudo agregar al historial. No se aplicó nada.'; end if;
  if v_edita then raise exception 'PRUEBA FALLIDA: el historial todavía se puede editar. No se aplicó nada.'; end if;
  if has_function_privilege('authenticated', 'public.reemplazar_coleccion(text,jsonb)', 'execute')
     or has_function_privilege('anon', 'public.reemplazar_coleccion(text,jsonb)', 'execute') then
    raise exception 'PRUEBA FALLIDA: reemplazar_coleccion sigue abierta. No se aplicó nada.';
  end if;
  if exists (select 1 from public.gestion_historial where ts = 'PRUEBA-0044') then
    raise exception 'PRUEBA FALLIDA: la prueba no se deshizo. No se aplicó nada.';
  end if;
end
$prueba$;


-- ── Registro ─────────────────────────────────────────────────────────────
insert into supabase_migrations.schema_migrations (version, name, statements)
values ('0044', 'permisos_y_dia_en_produccion', array[
  'revoke execute reemplazar_coleccion; gestion_historial sin edición; claude_mover_envio escribe también dia_envio en gestion_produccion'
])
on conflict (version) do nothing;


-- ── Verificación (solo lee) ──────────────────────────────────────────────
-- Esperado: historial_se_edita = 0 · reemplazar_abierta = false · mover_pone_el_dia = true · ultima = 0044
select
  (select count(*) from pg_policies where tablename = 'gestion_historial' and cmd = 'UPDATE')          as historial_se_edita,
  has_function_privilege('authenticated', 'public.reemplazar_coleccion(text,jsonb)', 'execute')        as reemplazar_abierta,
  (select prosrc like '%''dia_envio'', p_fecha::text) where num = r.num%' from pg_proc where proname = 'claude_mover_envio') as mover_pone_el_dia,
  (select max(version) from supabase_migrations.schema_migrations)                                     as ultima;


-- ── ROLLBACK (no correr junto con lo de arriba) ──────────────────────────
--   grant execute on function public.reemplazar_coleccion(text, jsonb) to authenticated;
--   create policy usuarios_editar on public.gestion_historial
--     for update to authenticated using (es_usuario()) with check (es_usuario());
--   -- claude_mover_envio: volver a correr su definición de la 0040.
--   delete from supabase_migrations.schema_migrations where version = '0044';
