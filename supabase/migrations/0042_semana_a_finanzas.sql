-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es de GESTIÓN (padnttpgzuotxeipjrry). Si se pega en el SQL
-- Editor de otro proyecto, este bloque falla primero y Postgres descarta el
-- resto del script: no se aplica nada.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es de GESTIÓN (padnttpgzuotxeipjrry) y aquí no existe gestion_pedidos. No se aplicó nada.';
  end if;
  if not exists (select 1 from pg_trigger
                 where tgname = 'tr_versiones' and tgrelid = 'public.gestion_finanzas'::regclass) then
    raise exception 'FALTA LA 0038 (versiones_al_editar): sin ella no quedaría guardada la semana anterior. No se aplicó nada.';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version = '0042' and name <> 'semana_a_finanzas') then
    raise exception 'La 0042 ya existe con otro nombre: hay que renumerar este archivo. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0042 · GESTIÓN · La semana de Producción pasa sola a Finanzas (28-12-2026)
--
-- Producción es la fuente de verdad de la semana. Cuando un admin cambia una
-- fecha, la app copia la semana a Finanzas; cuando la cambia César (vendedor)
-- no puede, porque la base no lo deja escribir en gestion_finanzas. Así
-- quedaron pedidos con una semana en Producción y otra en Finanzas.
--
-- Qué hace: un trigger en gestion_produccion. Si cambia data->>'envio', copia
-- ese valor a data->>'semana' del MISMO pedido en gestion_finanzas.
--
-- · Copia SOLO la semana. No toca montos, pagos, documentos ni ningún otro dato.
-- · No da permisos nuevos: el vendedor sigue sin poder escribir Finanzas. La
--   función corre como dueña de la tabla y solo la llama el trigger.
-- · No crea filas: si el pedido no está en Finanzas, no hace nada.
-- · Una semana vacía no se copia.
-- · La semana anterior queda en gestion_versiones (0038), con quién la cambió.
-- · Si la copia falla, avisa en el registro de Postgres y NO frena el guardado
--   de Producción: perder el cambio de fecha sería peor.
-- · Si alguien corrige la semana a mano en Finanzas, se respeta hasta que la
--   semana vuelva a cambiar en Producción.
--
-- No cambia ninguna fila al aplicarse: los pedidos que hoy tienen semanas
-- distintas siguen igual (se listan al final). Idempotente. Rollback al final.
-- ══════════════════════════════════════════════════════════════════════════

create or replace function public.produccion_semana_a_finanzas()
returns trigger language plpgsql security definer set search_path = public as $fn$
declare
  v_num    text := coalesce(nullif(btrim(new.data ->> 'pedido'), ''), new.num);
  v_semana text := btrim(coalesce(new.data ->> 'envio', ''));
begin
  if v_semana = '' then
    return new;
  end if;
  begin
    update public.gestion_finanzas f
       set data = jsonb_set(f.data, '{semana}', to_jsonb(v_semana))
     where f.num = v_num
       and f.data ->> 'semana' is distinct from v_semana;
  exception when others then
    raise warning 'La semana del pedido % no pasó a Finanzas: %', v_num, sqlerrm;
  end;
  return new;
end $fn$;
comment on function public.produccion_semana_a_finanzas() is
  'Copia data.envio de gestion_produccion a data.semana de gestion_finanzas, y nada más (0042). La llama solo el trigger tr_semana_a_finanzas.';
revoke all on function public.produccion_semana_a_finanzas() from public, anon, authenticated;

create or replace trigger tr_semana_a_finanzas
  after update of data on public.gestion_produccion
  for each row
  when (old.data ->> 'envio' is distinct from new.data ->> 'envio')
  execute function public.produccion_semana_a_finanzas();


-- ── Prueba automática ────────────────────────────────────────────────────
-- Cambia la semana de un pedido, mira Finanzas y DESHACE el cambio en el acto:
-- no queda nada escrito. Si algo no calza, falla y no se aplica la migración.
do $prueba$
declare
  v_num     text;
  v_antes   jsonb;
  v_despues jsonb;
begin
  select f.num, f.data into v_num, v_antes
    from public.gestion_finanzas f
    join public.gestion_produccion p on p.num = f.num and p.data ->> 'pedido' = f.num
   order by f.num desc limit 1;
  if v_num is null then
    raise exception 'No encontré un pedido para probar. No se aplicó nada.';
  end if;
  begin
    update public.gestion_produccion
       set data = jsonb_set(data, '{envio}', '"SEMANA DE PRUEBA"')
     where num = v_num;
    select data into v_despues from public.gestion_finanzas where num = v_num;
    raise exception using errcode = 'ZZ042', message = 'deshacer la prueba';
  exception when sqlstate 'ZZ042' then
    null;   -- aquí ya se deshizo todo lo de este bloque
  end;
  if v_despues ->> 'semana' is distinct from 'SEMANA DE PRUEBA' then
    raise exception 'PRUEBA FALLIDA: la semana no llegó a Finanzas. No se aplicó nada.';
  end if;
  if (v_despues - 'semana') is distinct from (v_antes - 'semana') then
    raise exception 'PRUEBA FALLIDA: cambió algo más que la semana. No se aplicó nada.';
  end if;
  if (select data from public.gestion_finanzas where num = v_num) is distinct from v_antes then
    raise exception 'PRUEBA FALLIDA: la prueba no se deshizo. No se aplicó nada.';
  end if;
end
$prueba$;


-- ── Registro ─────────────────────────────────────────────────────────────
insert into supabase_migrations.schema_migrations (version, name, statements)
values ('0042', 'semana_a_finanzas', array[
  'trigger tr_semana_a_finanzas en gestion_produccion: al cambiar data.envio copia el valor a data.semana de gestion_finanzas (mismo pedido), solo ese campo'
])
on conflict (version) do nothing;


-- ── Verificación (solo lee) ──────────────────────────────────────────────
-- Esperado: trigger_activo = 1 · semanas_de_prueba = 0 · ultima_migracion = 0042
-- semanas_distintas: los pedidos que ya venían con otra semana (no se tocan).
select
  (select count(*) from pg_trigger
    where tgname = 'tr_semana_a_finanzas' and tgenabled = 'O')            as trigger_activo,
  (select count(*) from public.gestion_produccion
    where data ->> 'envio' = 'SEMANA DE PRUEBA')
  + (select count(*) from public.gestion_finanzas
    where data ->> 'semana' = 'SEMANA DE PRUEBA')                         as semanas_de_prueba,
  (select string_agg(f.num, ', ' order by f.num desc)
     from public.gestion_finanzas f
     join public.gestion_produccion p on p.num = f.num
    where coalesce(p.data ->> 'envio', '') <> coalesce(f.data ->> 'semana', '')) as semanas_distintas,
  (select max(version) from supabase_migrations.schema_migrations)        as ultima_migracion;


-- ── ROLLBACK (no correr junto con lo de arriba) ──────────────────────────
--   drop trigger if exists tr_semana_a_finanzas on public.gestion_produccion;
--   drop function if exists public.produccion_semana_a_finanzas();
--   delete from supabase_migrations.schema_migrations where version = '0042';
-- Las semanas ya copiadas quedan; la anterior de cada una está en
-- gestion_versiones (tabla = 'gestion_finanzas', clave = número de pedido).
