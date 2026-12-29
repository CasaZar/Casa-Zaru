-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es de GESTIÓN (padnttpgzuotxeipjrry). Si se pega en el SQL
-- Editor de otro proyecto, este bloque falla primero y Postgres descarta el
-- resto del script: no se aplica nada.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es de GESTIÓN (padnttpgzuotxeipjrry) y aquí no existe gestion_pedidos. No se aplicó nada.';
  end if;
  if to_regclass('public.envios_starken') is null then
    raise exception 'FALTA LA 0022 (envios_starken). No se aplicó nada.';
  end if;
  if to_regprocedure('public.es_vendedor()') is null or to_regprocedure('public.es_admin()') is null then
    raise exception 'FALTA es_vendedor() o es_admin(). No se aplicó nada.';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version = '0043' and name <> 'starken_vendedor') then
    raise exception 'La 0043 ya existe con otro nombre: hay que renumerar este archivo. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0043 · GESTIÓN · César (vendedor) también emite en Starken (28-12-2026)
--
-- Hasta hoy envios_starken era solo del administrador (0022, 20-10-2026). El
-- dueño pidió que César también emita la orden y saque la etiqueta.
--
-- Qué puede hacer el vendedor desde ahora:
--   · Ver las órdenes (para saber si el pedido ya tiene una y no repetirla).
--   · Crear una orden, solo en estado «emitiendo», que es como parte siempre.
--   · Cerrarla como «emitida» o «error», que es lo que contesta Starken.
-- Qué NO puede:
--   · Marcar una orden como anulada, ni tocar una ya emitida.
--   · Ver el historial de versiones, ni borrar (nadie puede).
--
-- Sigue igual: una sola orden viva por pedido (envios_starken_una_activa), el
-- historial con la versión anterior y quién la cambió, y todo lo del admin.
--
-- Ojo: esto cuida NUESTRA tabla. Quien pide la anulación a Starken es la
-- función starken-emitir, que no distingue al vendedor. La app no le muestra
-- ese botón a César. Hoy Starken además rechaza anular por esa vía (401).
--
-- No cambia ninguna fila. Idempotente. Rollback al final.
-- ══════════════════════════════════════════════════════════════════════════

drop policy if exists envios_starken_leer on public.envios_starken;
create policy envios_starken_leer on public.envios_starken
  for select to authenticated
  using (public.es_admin() or public.es_vendedor());

drop policy if exists envios_starken_crear on public.envios_starken;
create policy envios_starken_crear on public.envios_starken
  for insert to authenticated
  with check (public.es_admin() or (public.es_vendedor() and estado = 'emitiendo'));

drop policy if exists envios_starken_editar on public.envios_starken;
create policy envios_starken_editar on public.envios_starken
  for update to authenticated
  using (public.es_admin() or (public.es_vendedor() and estado = 'emitiendo'))
  with check (public.es_admin() or (public.es_vendedor() and estado in ('emitida','error')));


-- ── Prueba automática ────────────────────────────────────────────────────
-- Se hace pasar por el vendedor, crea una orden de mentira en la tabla (no
-- llama a Starken), intenta lo permitido y lo prohibido, y DESHACE todo en el
-- acto. Solo queda un salto en la numeración interna (id). Si algo no calza,
-- falla y no se aplica la migración.
do $prueba$
declare
  v_correo text;
  v_num    text;
  v_id     bigint;
  v_filas  integer;
  v_antes  bigint;
  v_ve     boolean := false;
  v_directa boolean := true;   -- true = la base lo dejó (mal)
  v_anula1  boolean := true;
  v_anula2  boolean := true;
  v_borra   boolean := true;
  v_emite   boolean := false;
begin
  select email into v_correo from public.gestion_usuarios where rol = 'vendedor' order by email limit 1;
  if v_correo is null then
    raise exception 'No hay ningún usuario vendedor para probar. No se aplicó nada.';
  end if;
  select p.num into v_num from public.gestion_pedidos p
   where not exists (select 1 from public.envios_starken e where e.pedido = p.num)
   order by p.num desc limit 1;
  if v_num is null then
    raise exception 'No encontré un pedido sin orden para probar. No se aplicó nada.';
  end if;
  select count(*) into v_antes from public.envios_starken;

  begin
    perform set_config('request.jwt.claims',
      json_build_object('email', v_correo, 'role', 'authenticated')::text, true);
    set local role authenticated;

    select exists (select 1 from public.envios_starken) into v_ve;

    begin   -- crearla ya emitida: no
      insert into public.envios_starken (pedido, estado, of_numero, destinatario, kilos, medidas)
      values (v_num, 'emitida', 'PRUEBA-0043-A', '{}', 1, '{}');
    exception when insufficient_privilege then v_directa := false;
    end;

    insert into public.envios_starken (pedido, estado, destinatario, kilos, medidas)
    values (v_num, 'emitiendo', '{}', 1, '{}') returning id into v_id;

    begin   -- anular una a medias: no
      update public.envios_starken set estado = 'anulada' where id = v_id;
    exception when insufficient_privilege then v_anula1 := false;
    end;

    update public.envios_starken set estado = 'emitida', of_numero = 'PRUEBA-0043-B' where id = v_id;
    get diagnostics v_filas = row_count;
    v_emite := v_filas = 1;

    begin   -- anular una emitida: no
      update public.envios_starken set estado = 'anulada' where id = v_id;
      get diagnostics v_filas = row_count;
      v_anula2 := v_filas > 0;
    exception when insufficient_privilege then v_anula2 := false;
    end;

    begin   -- borrar: no
      delete from public.envios_starken where id = v_id;
      get diagnostics v_filas = row_count;
      v_borra := v_filas > 0;
    exception when insufficient_privilege then v_borra := false;
    end;

    raise exception using errcode = 'ZZ043', message = 'deshacer la prueba';
  exception when sqlstate 'ZZ043' then
    null;   -- aquí ya se deshizo todo lo de este bloque, también el cambio de usuario
  end;

  if v_antes > 0 and not v_ve then raise exception 'PRUEBA FALLIDA: el vendedor no ve las órdenes. No se aplicó nada.'; end if;
  if not v_emite then raise exception 'PRUEBA FALLIDA: el vendedor no pudo cerrar su orden como emitida. No se aplicó nada.'; end if;
  if v_directa   then raise exception 'PRUEBA FALLIDA: el vendedor pudo crear una orden ya emitida. No se aplicó nada.'; end if;
  if v_anula1 or v_anula2 then raise exception 'PRUEBA FALLIDA: el vendedor pudo anular. No se aplicó nada.'; end if;
  if v_borra     then raise exception 'PRUEBA FALLIDA: el vendedor pudo borrar. No se aplicó nada.'; end if;
  if (select count(*) from public.envios_starken) <> v_antes
     or exists (select 1 from public.envios_starken where of_numero like 'PRUEBA-0043%') then
    raise exception 'PRUEBA FALLIDA: la prueba no se deshizo. No se aplicó nada.';
  end if;
end
$prueba$;


-- ── Registro ─────────────────────────────────────────────────────────────
insert into supabase_migrations.schema_migrations (version, name, statements)
values ('0043', 'starken_vendedor', array[
  'envios_starken: el vendedor puede leer, crear en estado emitiendo y cerrar como emitida o error; no puede anular ni borrar'
])
on conflict (version) do nothing;


-- ── Verificación (solo lee) ──────────────────────────────────────────────
-- Esperado: politicas_con_vendedor = 3 · ordenes_de_prueba = 0 · ultima_migracion = 0043
select
  (select count(*) from pg_policies
    where schemaname = 'public' and tablename = 'envios_starken'
      and coalesce(qual, '') || coalesce(with_check, '') like '%es_vendedor()%') as politicas_con_vendedor,
  (select count(*) from public.envios_starken where of_numero like 'PRUEBA-0043%') as ordenes_de_prueba,
  (select count(*) from public.envios_starken)                                     as ordenes_en_total,
  (select max(version) from supabase_migrations.schema_migrations)                 as ultima_migracion;


-- ── ROLLBACK (no correr junto con lo de arriba) ──────────────────────────
--   drop policy if exists envios_starken_leer on public.envios_starken;
--   create policy envios_starken_leer on public.envios_starken
--     for select to authenticated using (es_admin());
--   drop policy if exists envios_starken_crear on public.envios_starken;
--   create policy envios_starken_crear on public.envios_starken
--     for insert to authenticated with check (es_admin());
--   drop policy if exists envios_starken_editar on public.envios_starken;
--   create policy envios_starken_editar on public.envios_starken
--     for update to authenticated using (es_admin()) with check (es_admin());
--   delete from supabase_migrations.schema_migrations where version = '0043';
-- Las órdenes que César haya emitido quedan: son reales.
