-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es de GESTIÓN (padnttpgzuotxeipjrry). Si se pega en el SQL
-- Editor de otro proyecto, este bloque falla primero y Postgres descarta el
-- resto del script: no se aplica nada.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es de GESTIÓN (padnttpgzuotxeipjrry) y aquí no existe gestion_pedidos. No se aplicó nada.';
  end if;
  if to_regprocedure('public.recibir_venta_cotizador(jsonb)') is null then
    raise exception 'FALTA LA 0029 (recibir_venta_cotizador). No se aplicó nada.';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version = '0045' and name <> 'ventas_por_cargar_al_dia') then
    raise exception 'La 0045 ya existe con otro nombre: hay que renumerar este archivo. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0045 · GESTIÓN · «Por cargar» sigue a la venta del Cotizador (02-01-2027)
--
-- Antes: si César corregía una venta ya enviada, la Gestión se quedaba con los
-- datos viejos (contestaba «ya_estaba»), y si la deshacía seguía «Por cargar».
--
-- Ahora, solo mientras la venta NO esté cargada como pedido:
--   · recibir_venta_cotizador: si la ficha cambió, la actualiza («actualizada»).
--     Si es la misma (un reintento), «ya_estaba», como siempre.
--   · retirar_venta_cotizador (nueva): la deja «descartada», con su motivo.
-- Una venta ya cargada no cambia nunca: contesta con el N° de pedido.
--
-- Sigue igual: nada se borra, la versión anterior queda en
-- ventas_por_cargar_historial, y el trigger no deja editar la ficha a mano.
-- Las dos funciones se llaman con la llave pública (el panel no tiene sesión
-- acá), igual que en la 0029: solo sirven si se conoce el id de la cotización,
-- que es un uuid al azar y no aparece en los links de los clientes.
--
-- No cambia ninguna fila. Idempotente. Rollback al final.
-- ══════════════════════════════════════════════════════════════════════════

create or replace function public.recibir_venta_cotizador(p jsonb)
returns text language plpgsql security definer set search_path to 'public'
as $recibir$
declare
  v_cot   uuid;
  v_fila  public.ventas_por_cargar%rowtype;
  v_total integer;
  v_res   text;
begin
  if p is null or jsonb_typeof(p) <> 'object' or length(p::text) > 20000 then
    raise exception 'ficha inválida';
  end if;
  begin
    v_cot := (p->>'cotizacion_id')::uuid;
  exception when others then
    raise exception 'cotizacion_id inválido';
  end;
  if v_cot is null then raise exception 'falta cotizacion_id'; end if;
  if jsonb_typeof(p->'ficha') <> 'object' or p->'ficha'->>'estado' <> 'confirmada' then
    raise exception 'la ficha no está confirmada';
  end if;
  v_total := round((p->'ficha'->'calc'->>'total')::numeric);

  select * into v_fila from public.ventas_por_cargar where cotizacion_id = v_cot for update;
  if found and v_fila.estado = 'cargada' then return 'ya_cargada'; end if;
  if found and v_fila.estado = 'por_cargar' and v_fila.ficha = p->'ficha' then return 'ya_estaba'; end if;

  -- freno contra un llenado masivo con la llave pública
  if v_fila.estado is distinct from 'por_cargar'
     and (select count(*) from public.ventas_por_cargar where estado = 'por_cargar') >= 300 then
    raise exception 'demasiadas ventas por cargar: revisar la Gestión';
  end if;

  if v_fila.id is null then
    insert into public.ventas_por_cargar (cotizacion_id, cotizacion_num, cliente, contacto, vendedor, total, ficha)
    values (v_cot, left(nullif(p->>'cotizacion_num',''), 40), left(btrim(p->>'cliente'), 200), left(p->>'contacto', 200),
            left(p->>'vendedor', 60), v_total, p->'ficha');
    return 'nueva';
  end if;

  v_res := case when v_fila.estado = 'por_cargar' then 'actualizada' else 'reabierta' end;
  perform set_config('zaru.vpc_reenvio', 'si', true);
  update public.ventas_por_cargar
     set estado = 'por_cargar', ficha = p->'ficha', total = v_total, cliente = left(btrim(p->>'cliente'), 200),
         contacto = left(p->>'contacto', 200), vendedor = left(p->>'vendedor', 60),
         cotizacion_num = left(nullif(p->>'cotizacion_num',''), 40), recibida_at = now()
   where id = v_fila.id;
  perform set_config('zaru.vpc_reenvio', '', true);
  return v_res;
end
$recibir$;

create or replace function public.retirar_venta_cotizador(p_cotizacion uuid, p_motivo text default null)
returns text language plpgsql security definer set search_path to 'public'
as $retirar$
declare
  v_fila public.ventas_por_cargar%rowtype;
begin
  if p_cotizacion is null then raise exception 'falta la cotización'; end if;
  select * into v_fila from public.ventas_por_cargar where cotizacion_id = p_cotizacion for update;
  if not found then return 'no_estaba'; end if;
  if v_fila.estado = 'cargada' then return 'ya_cargada:' || coalesce(v_fila.pedido_num, ''); end if;
  if v_fila.estado = 'descartada' then return 'ya_descartada'; end if;
  update public.ventas_por_cargar
     set estado = 'descartada',
         motivo = left(coalesce(nullif(btrim(p_motivo), ''), 'La venta se deshizo en el Cotizador'), 300)
   where id = v_fila.id;
  return 'retirada';
end
$retirar$;

revoke execute on function public.recibir_venta_cotizador(jsonb) from public;
revoke execute on function public.retirar_venta_cotizador(uuid, text) from public;
grant execute on function public.recibir_venta_cotizador(jsonb) to anon, authenticated, service_role;
grant execute on function public.retirar_venta_cotizador(uuid, text) to anon, authenticated, service_role;


-- ── Prueba automática ────────────────────────────────────────────────────
-- Una venta de mentira: llega, se repite, cambia, se retira, vuelve, se carga
-- y ya no se puede tocar. Todo se DESHACE. Si algo no calza, no se aplica nada.
do $prueba$
declare
  v_id    uuid := gen_random_uuid();
  v_p     jsonb;
  v_antes bigint;
  v_r     text[] := '{}';
  v_total integer;
  v_num   text;
begin
  select count(*) into v_antes from public.ventas_por_cargar;
  select num into v_num from public.gestion_pedidos order by num desc limit 1;
  v_p := jsonb_build_object('cotizacion_id', v_id, 'cotizacion_num', 'PRUEBA-0045', 'cliente', 'PRUEBA 0045',
         'ficha', jsonb_build_object('estado', 'confirmada', 'calc', jsonb_build_object('total', 1000)));
  begin
    v_r := v_r || public.recibir_venta_cotizador(v_p);
    v_r := v_r || public.recibir_venta_cotizador(v_p);
    v_p := jsonb_set(v_p, '{ficha,calc,total}', '2000');
    v_r := v_r || public.recibir_venta_cotizador(v_p);
    select total into v_total from public.ventas_por_cargar where cotizacion_id = v_id;
    v_r := v_r || public.retirar_venta_cotizador(v_id, null);
    v_r := v_r || public.retirar_venta_cotizador(v_id, null);
    v_r := v_r || public.recibir_venta_cotizador(v_p);
    update public.ventas_por_cargar set estado = 'cargada', pedido_num = v_num where cotizacion_id = v_id;
    v_r := v_r || public.recibir_venta_cotizador(jsonb_set(v_p, '{ficha,calc,total}', '3000'));
    v_r := v_r || split_part(public.retirar_venta_cotizador(v_id, null), ':', 1);
    v_r := v_r || public.retirar_venta_cotizador(gen_random_uuid(), null);
    raise exception using errcode = 'ZZ045', message = 'deshacer la prueba';
  exception when sqlstate 'ZZ045' then null;
  end;
  if v_r <> array['nueva','ya_estaba','actualizada','retirada','ya_descartada','reabierta','ya_cargada','ya_cargada','no_estaba']
     or v_total is distinct from 2000 then
    raise exception 'PRUEBA FALLIDA: % (total %). No se aplicó nada.', v_r, v_total;
  end if;
  if (select count(*) from public.ventas_por_cargar) <> v_antes then
    raise exception 'PRUEBA FALLIDA: la prueba no se deshizo. No se aplicó nada.';
  end if;
end
$prueba$;


-- ── Registro ─────────────────────────────────────────────────────────────
insert into supabase_migrations.schema_migrations (version, name, statements)
values ('0045', 'ventas_por_cargar_al_dia', array[
  'recibir_venta_cotizador actualiza una venta por cargar si la ficha cambió; retirar_venta_cotizador la descarta si se deshace en el Cotizador'
])
on conflict (version) do nothing;


-- ── Verificación (solo lee) ──────────────────────────────────────────────
-- Esperado: puede_retirar = true · ventas_de_prueba = 0 · ultima = 0045
select
  has_function_privilege('anon', 'public.retirar_venta_cotizador(uuid,text)', 'execute') as puede_retirar,
  (select count(*) from public.ventas_por_cargar where cotizacion_num = 'PRUEBA-0045')   as ventas_de_prueba,
  (select max(version) from supabase_migrations.schema_migrations)                       as ultima;


-- ── ROLLBACK (no correr junto con lo de arriba) ──────────────────────────
--   drop function if exists public.retirar_venta_cotizador(uuid, text);
--   -- recibir_venta_cotizador: volver a correr su definición de la 0029.
--   delete from supabase_migrations.schema_migrations where version = '0045';
-- El panel del Cotizador sigue andando sin esto: avisa que hay que descartarla a mano.
