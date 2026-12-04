-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es de GESTIÓN (padnttpgzuotxeipjrry). Si se pega en el SQL
-- Editor de otro proyecto, este bloque falla primero y Postgres descarta el
-- resto del script: no se aplica nada.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es de GESTIÓN (padnttpgzuotxeipjrry) y aquí no existe gestion_pedidos. No se aplicó nada.';
  end if;
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0039') then
    raise exception 'FALTA LA 0039: aplicar antes 0039_madera_compras_pedidos.sql. No se aplicó nada.';
  end if;
  if to_regclass('public.gestion_versiones') is null or to_regprocedure('public.zaru_rol()') is null then
    raise exception 'Falta gestion_versiones (0038) o zaru_rol(). No se aplicó nada.';
  end if;
  -- El usuario del MCP NO puede tener fila en gestion_usuarios: es_usuario()
  -- no mira el rol, y con una fila podría escribir las tablas directo.
  if exists (select 1 from public.gestion_usuarios where lower(email) = 'mcp@casazaru.cl') then
    raise exception 'mcp@casazaru.cl está en gestion_usuarios: sacarlo antes. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0040 · GESTIÓN · Escrituras acotadas para el MCP de Claude (04-12-2026)
--
-- Reemplaza el «preparo un SQL y lo pegas en el SQL Editor» para cinco cosas
-- chicas y frecuentes. Las reglas viven AQUÍ, no en el MCP: la Edge Function
-- mcp-escritura solo sabe llamar estas funciones.
--
--   claude_marcar_casillas      casillas de Seguimiento (data.checks)
--   claude_mover_envio          dia_envio + semana, reabre avisos como la app
--   claude_postventa_abrir      caso nuevo de post venta
--   claude_postventa_actualizar estado / acción / OF / trabajo / notas
--   claude_deshacer             vuelve atrás una escritura del MCP
--
-- Quién puede: SOLO el usuario de Auth mcp@casazaru.cl (por su correo en el
-- JWT). Ese usuario NO va en gestion_usuarios, así que para RLS es un
-- desconocido: no lee ni escribe ninguna tabla por su cuenta. Solo puede
-- ejecutar estas funciones (security definer). Nada de service_role.
--
-- Cada escritura:
--   · bloquea la fila (for update) y compara p_antes con lo que hay: si
--     alguien la cambió desde que Claude la leyó, aborta sin escribir;
--   · cambia SOLO las llaves que le tocan (jsonb ||), nunca reemplaza data;
--   · deja la versión anterior en gestion_versiones (trigger tr_versiones;
--     esta migración se lo agrega también a postventa, que no lo tenía);
--   · deja una línea en gestion_historial (usuario «Claude (MCP)»);
--   · deja una fila en claude_mcp_log con antes/después, que es lo que usa
--     claude_deshacer;
--   · es idempotente: si ya está como se pide, responde «sin cambios».
-- Todas aceptan p_probar = true: validan y devuelven lo que harían, sin escribir.
--
-- Fuera, a propósito: abonos y todo lo que toque plata, SII/Wasabil, crear o
-- borrar pedidos, precios, DELETE de cualquier cosa.
--
-- ⚠️ Regla duplicada: mover el envío replica aplicarReporte() de index.html
-- (semanaDeFecha, avisosQueReabre, AVISOS_POR_FECHA, CHECKS). Si eso cambia
-- en el HTML, cambiarlo aquí con una migración nueva.
--
-- Antes de aplicar: mirar supabase_migrations.schema_migrations; si la 0040
-- ya existe, renumerar. Idempotente.
--
-- ROLLBACK (respaldar antes: select * from public.claude_mcp_log):
--   drop function if exists public.claude_deshacer(bigint, text);
--   drop function if exists public.claude_postventa_actualizar(bigint, jsonb, jsonb, text, boolean);
--   drop function if exists public.claude_postventa_abrir(text, text, text, text, text, text, text, text, boolean);
--   drop function if exists public.claude_mover_envio(text, date, text, text, text, boolean);
--   drop function if exists public.claude_marcar_casillas(text, jsonb, jsonb, text, boolean);
--   drop function if exists public._claude_semana(date);
--   drop function if exists public._claude_historial(text, text);
--   drop function if exists public._claude_exigir();
--   drop table if exists public.claude_mcp_log;
--   drop trigger if exists tr_versiones on public.postventa;   -- (opcional: es una mejora del contrato)
--   delete from supabase_migrations.schema_migrations where version = '0040';
-- ══════════════════════════════════════════════════════════════════════════

-- ── postventa: versión anterior al editar (faltaba, contrato) ────────────
drop trigger if exists tr_versiones on public.postventa;
create trigger tr_versiones after update or delete on public.postventa
  for each row execute function public.gestion_versiones_guardar();

-- ── Registro de lo que escribe el MCP ────────────────────────────────────
create table if not exists public.claude_mcp_log (
  id           bigint generated always as identity primary key,
  ts           timestamptz not null default now(),
  por          text        not null default coalesce(auth.jwt() ->> 'email', current_user),
  herramienta  text        not null,
  args         jsonb       not null,
  resumen      text        not null,
  filas        jsonb       not null,   -- [{tabla, clave, antes, despues}]
  deshecho_at  timestamptz,
  deshecho_por text
);
comment on table public.claude_mcp_log is
  'Cada escritura del MCP de Claude (0040), con antes y después por fila. La usa claude_deshacer. Solo la escriben las funciones claude_*.';
create index if not exists claude_mcp_log_ts_idx on public.claude_mcp_log (ts desc);
alter table public.claude_mcp_log enable row level security;
alter table public.claude_mcp_log force  row level security;
drop policy if exists claude_mcp_log_leer on public.claude_mcp_log;
create policy claude_mcp_log_leer on public.claude_mcp_log
  for select to authenticated using (public.zaru_rol() = 'admin');
revoke all on public.claude_mcp_log from anon, authenticated;
grant select on public.claude_mcp_log to authenticated;

-- ── Ayudantes (nadie los ejecuta desde afuera) ───────────────────────────
create or replace function public._claude_exigir()
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if lower(coalesce(auth.jwt() ->> 'email', '')) <> 'mcp@casazaru.cl' then
    raise exception 'Solo el usuario del MCP puede usar esta función.' using errcode = '42501';
  end if;
end $$;

-- Igual que semanaDeFecha() del HTML: lunes de la semana del envío, menos 7
-- días (la producción va una semana antes), «SEMANA 07 DICIEMBRE».
create or replace function public._claude_semana(p_fecha date)
returns text language sql immutable set search_path = public as $$
  select 'SEMANA ' || to_char(d, 'DD') || ' ' ||
         (array['ENERO','FEBRERO','MARZO','ABRIL','MAYO','JUNIO','JULIO','AGOSTO',
                'SEPTIEMBRE','OCTUBRE','NOVIEMBRE','DICIEMBRE'])[extract(month from d)::int]
  from (select (p_fecha - (extract(isodow from p_fecha)::int - 1) - 7) as d) x
$$;

-- Mismo formato que logHistorial() del HTML.
create or replace function public._claude_historial(p_num text, p_texto text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_ms bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
begin
  loop
    begin
      insert into public.gestion_historial (num, ts, entry)
      values (p_num, v_ms::text, jsonb_build_object(
        'accion', p_texto, 'usuario', 'Claude (MCP)', 'ts', v_ms,
        'fecha', to_char(now() at time zone 'America/Santiago', 'DD-MM-YYYY, HH24:MI')));
      return;
    exception when unique_violation then
      v_ms := v_ms + 1;
    end;
  end loop;
end $$;

revoke all on function public._claude_exigir()           from public, anon, authenticated;
revoke all on function public._claude_semana(date)        from public, anon, authenticated;
revoke all on function public._claude_historial(text, text) from public, anon, authenticated;

-- ══ 1. Marcar casillas ═══════════════════════════════════════════════════
-- p_checks: {"aviso_dia": true, "comprobante": true}
-- p_antes:  lo que Claude leyó de esas mismas casillas: {"aviso_dia": false, "comprobante": false}
--           (una casilla que no existe cuenta como false)
create or replace function public.claude_marcar_casillas(
  p_num text, p_checks jsonb, p_antes jsonb, p_motivo text, p_probar boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_validas text[] := array['word','produccion','aviso_sem','aviso_lun','aviso_dia','cambio',
                            'comprobante','recibido','resena'];
  v_data jsonb; v_checks jsonb; v_nuevo jsonb; v_k text; v_v jsonb;
  v_cambios text[] := '{}'; v_resumen text; v_log bigint;
begin
  perform public._claude_exigir();
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Falta p_motivo (queda en el historial).'; end if;
  if jsonb_typeof(p_checks) is distinct from 'object' or p_checks = '{}'::jsonb then
    raise exception 'p_checks tiene que ser un objeto con al menos una casilla.';
  end if;
  if jsonb_typeof(p_antes) is distinct from 'object' then
    raise exception 'p_antes tiene que ser un objeto con el valor leído de cada casilla.';
  end if;

  select data into v_data from public.gestion_pedidos where num = p_num for update;
  if not found then raise exception 'No existe el pedido %.', p_num; end if;
  v_checks := coalesce(v_data -> 'checks', '{}'::jsonb);

  for v_k, v_v in select * from jsonb_each(p_checks) loop
    if not (v_k = any(v_validas)) then
      raise exception 'Casilla desconocida: %. Válidas: %.', v_k, array_to_string(v_validas, ', ');
    end if;
    if jsonb_typeof(v_v) <> 'boolean' then raise exception 'La casilla % tiene que ser true o false.', v_k; end if;
    if not (p_antes ? v_k) or jsonb_typeof(p_antes -> v_k) <> 'boolean' then
      raise exception 'Falta en p_antes el valor leído de %.', v_k;
    end if;
    if coalesce((v_checks ->> v_k)::boolean, false) <> (p_antes ->> v_k)::boolean then
      raise exception 'CAMBIÓ MIENTRAS TANTO: en el pedido % la casilla % hoy es %, no %. Vuelve a leer.',
        p_num, v_k, coalesce((v_checks ->> v_k)::boolean, false), p_antes ->> v_k;
    end if;
    if coalesce((v_checks ->> v_k)::boolean, false) <> (v_v)::text::boolean then
      v_cambios := v_cambios || (v_k || ' → ' || case when (v_v)::text::boolean then 'marcada' else 'desmarcada' end);
    end if;
  end loop;

  if cardinality(v_cambios) = 0 then
    return jsonb_build_object('ok', true, 'sin_cambios', true, 'resumen', 'Pedido ' || p_num || ': ya estaba así.');
  end if;
  v_nuevo := v_checks || p_checks;
  v_resumen := 'Pedido ' || p_num || ': ' || array_to_string(v_cambios, ', ');
  if p_probar then
    return jsonb_build_object('ok', true, 'probar', true, 'resumen', v_resumen);
  end if;

  update public.gestion_pedidos set data = jsonb_set(data, '{checks}', v_nuevo) where num = p_num;
  perform public._claude_historial(p_num, 'Casillas: ' || array_to_string(v_cambios, ', ') || ' — ' || p_motivo);
  insert into public.claude_mcp_log (herramienta, args, resumen, filas)
  values ('claude_marcar_casillas',
          jsonb_build_object('num', p_num, 'checks', p_checks, 'motivo', p_motivo), v_resumen,
          jsonb_build_array(jsonb_build_object('tabla', 'gestion_pedidos', 'clave', p_num,
            'antes', v_data, 'despues', jsonb_set(v_data, '{checks}', v_nuevo))))
  returning id into v_log;
  return jsonb_build_object('ok', true, 'log_id', v_log, 'resumen', v_resumen);
end $$;

-- ══ 2. Mover el envío ════════════════════════════════════════════════════
-- Replica aplicarReporte(): dia_envio + semana; si había fecha, reabre
-- aviso_sem/aviso_lun/aviso_dia (aviso_sem no si queda en la misma semana),
-- cambio=false y cambio_fecha; corrige produccion.envio.
-- p_antes:  el dia_envio que Claude leyó ('' si no tenía).
-- p_semana: opcional. Sin ella, la semana se calcula como semanaDeFecha()
--           (lunes del envío − 7). Hay pedidos con semana puesta a mano que
--           no sigue esa regla (envíos de viernes): dársela explícita.
create or replace function public.claude_mover_envio(
  p_num text, p_fecha date, p_antes text, p_motivo text,
  p_semana text default null, p_probar boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/Santiago')::date;
  v_data jsonb; v_prev text; v_sem text; v_patch jsonb; v_checks jsonb;
  v_lp date; v_ln date; v_resumen text; v_filas jsonb; v_log bigint;
  r record;
begin
  perform public._claude_exigir();
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Falta p_motivo (queda en el historial).'; end if;
  if p_fecha is null then raise exception 'Falta p_fecha.'; end if;
  if p_fecha < v_hoy then raise exception 'La fecha % ya pasó.', p_fecha; end if;
  if p_fecha > v_hoy + 120 then raise exception 'La fecha % está a más de 120 días.', p_fecha; end if;
  if extract(isodow from p_fecha) = 7 then raise exception 'La fecha % es domingo.', p_fecha; end if;

  select data into v_data from public.gestion_pedidos where num = p_num for update;
  if not found then raise exception 'No existe el pedido %.', p_num; end if;
  v_prev := coalesce(v_data ->> 'dia_envio', '');
  if v_prev <> coalesce(p_antes, '') then
    raise exception 'CAMBIÓ MIENTRAS TANTO: el pedido % hoy tiene envío «%», no «%». Vuelve a leer.', p_num, v_prev, coalesce(p_antes, '');
  end if;
  if v_prev = p_fecha::text then
    return jsonb_build_object('ok', true, 'sin_cambios', true, 'resumen', 'Pedido ' || p_num || ': ya tenía envío el ' || v_prev || '.');
  end if;

  if p_semana is not null then
    if upper(trim(p_semana)) !~ '^SEMANA [0-3][0-9] (ENERO|FEBRERO|MARZO|ABRIL|MAYO|JUNIO|JULIO|AGOSTO|SEPTIEMBRE|OCTUBRE|NOVIEMBRE|DICIEMBRE)$' then
      raise exception 'p_semana tiene que ser como «SEMANA 07 DICIEMBRE».';
    end if;
    v_sem := upper(trim(p_semana));
  else
    v_sem := public._claude_semana(p_fecha);
  end if;
  v_patch := jsonb_build_object('dia_envio', p_fecha::text, 'semana', v_sem);
  if v_prev <> '' then
    v_checks := coalesce(v_data -> 'checks', '{}'::jsonb);
    v_lp := v_prev::date - (extract(isodow from v_prev::date)::int - 1);
    v_ln := p_fecha     - (extract(isodow from p_fecha)::int - 1);
    v_checks := v_checks || jsonb_build_object('aviso_lun', false, 'aviso_dia', false, 'cambio', false);
    if v_lp <> v_ln then v_checks := v_checks || jsonb_build_object('aviso_sem', false); end if;
    v_patch := v_patch || jsonb_build_object('checks', v_checks,
      'cambio_fecha', jsonb_build_object('anterior', v_prev, 'nueva', p_fecha::text,
                                         'fecha', to_char(v_hoy, 'DD-MM-YYYY')));
  end if;

  v_resumen := 'Pedido ' || p_num || ': envío ' ||
    case when v_prev = '' then 'fijado el ' else 'movido del ' || v_prev || ' al ' end ||
    p_fecha::text || ' (' || lower(v_sem) || ')' ||
    case when v_prev <> '' then '; se reabren los avisos por fecha' else '' end;
  if p_probar then
    return jsonb_build_object('ok', true, 'probar', true, 'resumen', v_resumen, 'patch', v_patch);
  end if;

  update public.gestion_pedidos set data = data || v_patch where num = p_num;
  v_filas := jsonb_build_array(jsonb_build_object('tabla', 'gestion_pedidos', 'clave', p_num,
    'antes', v_data, 'despues', v_data || v_patch));

  -- Producción es la fuente de verdad de la semana: se corrige también.
  for r in select num, data from public.gestion_produccion
           where (data ->> 'pedido' = p_num or num = p_num)
             and data ->> 'envio' is distinct from v_sem
           for update loop
    update public.gestion_produccion set data = jsonb_set(data, '{envio}', to_jsonb(v_sem)) where num = r.num;
    v_filas := v_filas || jsonb_build_array(jsonb_build_object('tabla', 'gestion_produccion', 'clave', r.num,
      'antes', r.data, 'despues', jsonb_set(r.data, '{envio}', to_jsonb(v_sem))));
  end loop;

  perform public._claude_historial(p_num,
    case when v_prev = '' then 'Envío fijado el ' || p_fecha::text
         else 'Envío movido del ' || v_prev || ' al ' || p_fecha::text end || ' — ' || p_motivo);
  insert into public.claude_mcp_log (herramienta, args, resumen, filas)
  values ('claude_mover_envio', jsonb_build_object('num', p_num, 'fecha', p_fecha, 'motivo', p_motivo), v_resumen, v_filas)
  returning id into v_log;
  return jsonb_build_object('ok', true, 'log_id', v_log, 'resumen', v_resumen);
end $$;

-- ══ 3. Abrir un caso de post venta ═══════════════════════════════════════
-- Cliente, celular y producto salen del pedido si no se dan.
create or replace function public.claude_postventa_abrir(
  p_pedido_origen text, p_motivo_caso text, p_accion text, p_notas text,
  p_motivo text, p_cliente text default null, p_celular text default null,
  p_producto text default null, p_probar boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ped jsonb; v_cli text; v_cel text; v_prod text; v_hist jsonb; v_fila jsonb;
  v_id bigint; v_resumen text; v_log bigint;
begin
  perform public._claude_exigir();
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Falta p_motivo (queda en el historial).'; end if;
  if p_motivo_caso not in ('danado','falla','cambio','otro') then
    raise exception 'p_motivo_caso: danado, falla, cambio u otro.';
  end if;
  if coalesce(p_accion, 'por_definir') not in ('por_definir','reparar','rehacer','reenviar','reembolsar') then
    raise exception 'p_accion: por_definir, reparar, rehacer, reenviar o reembolsar.';
  end if;
  if length(coalesce(p_notas, '')) > 2000 then raise exception 'p_notas: máximo 2000 caracteres.'; end if;

  select data into v_ped from public.gestion_pedidos where num = p_pedido_origen;
  if not found then raise exception 'No existe el pedido original %.', p_pedido_origen; end if;
  if exists (select 1 from public.postventa where pedido_origen = p_pedido_origen and estado <> 'cerrado') then
    raise exception 'El pedido % ya tiene un caso de post venta abierto: actualizarlo en vez de abrir otro.', p_pedido_origen;
  end if;

  v_cli  := left(coalesce(nullif(trim(p_cliente), ''), trim(coalesce(v_ped ->> 'nombre', '') || ' ' || coalesce(v_ped ->> 'apellido', ''))), 120);
  v_cel  := left(coalesce(nullif(trim(p_celular), ''), v_ped ->> 'celular'), 30);
  v_prod := left(coalesce(nullif(trim(p_producto), ''), v_ped ->> 'producto'), 300);
  v_hist := jsonb_build_array(jsonb_build_object('f', now(), 'q', 'mcp@casazaru.cl',
              't', 'Abrió el caso (' || p_motivo_caso || ') — ' || p_motivo));
  v_resumen := 'Post venta: caso nuevo para el pedido ' || p_pedido_origen || ' (' || p_motivo_caso || ', ' ||
               coalesce(p_accion, 'por_definir') || ')';
  if p_probar then
    return jsonb_build_object('ok', true, 'probar', true, 'resumen', v_resumen,
      'cliente', v_cli, 'celular', v_cel, 'producto', v_prod);
  end if;

  insert into public.postventa (pedido_origen, cliente, celular, producto, motivo, accion, estado, notas, historial, creado_por)
  values (p_pedido_origen, nullif(v_cli, ''), v_cel, v_prod, p_motivo_caso, coalesce(p_accion, 'por_definir'),
          'abierto', nullif(trim(p_notas), ''), v_hist, 'mcp@casazaru.cl')
  returning id, to_jsonb(postventa.*) into v_id, v_fila;

  perform public._claude_historial(p_pedido_origen, 'Post venta: se abrió el caso ' || v_id || ' (' || p_motivo_caso || ') — ' || p_motivo);
  insert into public.claude_mcp_log (herramienta, args, resumen, filas)
  values ('claude_postventa_abrir',
          jsonb_build_object('pedido_origen', p_pedido_origen, 'motivo_caso', p_motivo_caso, 'accion', p_accion, 'motivo', p_motivo),
          v_resumen || ' → caso ' || v_id,
          jsonb_build_array(jsonb_build_object('tabla', 'postventa', 'clave', v_id::text, 'antes', null, 'despues', v_fila)))
  returning id into v_log;
  return jsonb_build_object('ok', true, 'log_id', v_log, 'caso', v_id, 'resumen', v_resumen || ' → caso ' || v_id);
end $$;

-- ══ 4. Actualizar un caso de post venta ══════════════════════════════════
-- p_cambios: solo estado, accion, of_retiro, pedido_trabajo, notas.
-- p_antes:   el valor leído de cada una de esas llaves (null si estaba vacío).
create or replace function public.claude_postventa_actualizar(
  p_id bigint, p_cambios jsonb, p_antes jsonb, p_motivo text, p_probar boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_validas text[] := array['estado','accion','of_retiro','pedido_trabajo','notas'];
  v_c public.postventa; v_actual jsonb; v_nuevo jsonb; v_k text; v_v jsonb;
  v_cambios text[] := '{}'; v_resumen text; v_fila jsonb; v_log bigint;
begin
  perform public._claude_exigir();
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Falta p_motivo (queda en el historial).'; end if;
  if jsonb_typeof(p_cambios) is distinct from 'object' or p_cambios = '{}'::jsonb then
    raise exception 'p_cambios tiene que ser un objeto con al menos un campo.';
  end if;
  if jsonb_typeof(p_antes) is distinct from 'object' then raise exception 'p_antes tiene que ser un objeto.'; end if;

  select * into v_c from public.postventa where id = p_id for update;
  if not found then raise exception 'No existe el caso de post venta %.', p_id; end if;
  v_actual := to_jsonb(v_c);

  for v_k, v_v in select * from jsonb_each(p_cambios) loop
    if not (v_k = any(v_validas)) then
      raise exception 'Campo no permitido: %. Permitidos: %.', v_k, array_to_string(v_validas, ', ');
    end if;
    if jsonb_typeof(v_v) not in ('string', 'null') then raise exception '% tiene que ser texto o null.', v_k; end if;
    if not (p_antes ? v_k) then raise exception 'Falta en p_antes el valor leído de %.', v_k; end if;
    if (v_actual ->> v_k) is distinct from (p_antes ->> v_k) then
      raise exception 'CAMBIÓ MIENTRAS TANTO: en el caso % el campo % hoy es «%», no «%». Vuelve a leer.',
        p_id, v_k, v_actual ->> v_k, p_antes ->> v_k;
    end if;
    if v_k in ('estado', 'accion') and jsonb_typeof(v_v) = 'null' then raise exception '% no puede quedar vacío.', v_k; end if;
    if v_k = 'estado' and (p_cambios ->> 'estado') not in ('abierto','retiro','taller','reenviado','cerrado') then
      raise exception 'estado: abierto, retiro, taller, reenviado o cerrado.';
    end if;
    if v_k = 'accion' and (p_cambios ->> 'accion') not in ('por_definir','reparar','rehacer','reenviar','reembolsar') then
      raise exception 'accion: por_definir, reparar, rehacer, reenviar o reembolsar.';
    end if;
    if length(coalesce(p_cambios ->> v_k, '')) > 2000 then raise exception '%: máximo 2000 caracteres.', v_k; end if;
    if (v_actual ->> v_k) is distinct from (p_cambios ->> v_k) then
      v_cambios := v_cambios || (v_k || ': ' || coalesce(p_cambios ->> v_k, '—'));
    end if;
  end loop;

  if cardinality(v_cambios) = 0 then
    return jsonb_build_object('ok', true, 'sin_cambios', true, 'resumen', 'Caso ' || p_id || ': ya estaba así.');
  end if;
  v_resumen := 'Post venta caso ' || p_id || ' (pedido ' || v_c.pedido_origen || '): ' || array_to_string(v_cambios, ', ');
  if p_probar then
    return jsonb_build_object('ok', true, 'probar', true, 'resumen', v_resumen);
  end if;

  update public.postventa set
    estado         = case when p_cambios ? 'estado'         then p_cambios ->> 'estado'         else estado end,
    accion         = case when p_cambios ? 'accion'         then p_cambios ->> 'accion'         else accion end,
    of_retiro      = case when p_cambios ? 'of_retiro'      then nullif(trim(p_cambios ->> 'of_retiro'), '')      else of_retiro end,
    pedido_trabajo = case when p_cambios ? 'pedido_trabajo' then nullif(trim(p_cambios ->> 'pedido_trabajo'), '') else pedido_trabajo end,
    notas          = case when p_cambios ? 'notas'          then nullif(trim(p_cambios ->> 'notas'), '')          else notas end,
    actualizado    = now(),
    cerrado        = case when coalesce(p_cambios ->> 'estado', estado) = 'cerrado'
                          then coalesce(cerrado, now()) else null end,
    historial      = historial || jsonb_build_array(jsonb_build_object('f', now(), 'q', 'mcp@casazaru.cl',
                       't', 'Editó ' || array_to_string(v_cambios, ', ') || ' — ' || p_motivo))
  where id = p_id
  returning to_jsonb(postventa.*) into v_fila;

  perform public._claude_historial(v_c.pedido_origen, 'Post venta caso ' || p_id || ': ' || array_to_string(v_cambios, ', ') || ' — ' || p_motivo);
  insert into public.claude_mcp_log (herramienta, args, resumen, filas)
  values ('claude_postventa_actualizar', jsonb_build_object('id', p_id, 'cambios', p_cambios, 'motivo', p_motivo), v_resumen,
          jsonb_build_array(jsonb_build_object('tabla', 'postventa', 'clave', p_id::text, 'antes', v_actual, 'despues', v_fila)))
  returning id into v_log;
  return jsonb_build_object('ok', true, 'log_id', v_log, 'resumen', v_resumen);
end $$;

-- ══ 5. Deshacer ══════════════════════════════════════════════════════════
-- Vuelve atrás una escritura del MCP (por su log_id), de menos de 7 días,
-- SOLO si cada fila sigue exactamente como la dejó Claude. Si alguien la
-- tocó después, no hace nada y lo dice. Todo o nada.
-- Un caso de post venta abierto por Claude no se borra: queda «cerrado» con
-- la nota «anulado» (borrado lógico).
create or replace function public.claude_deshacer(p_log_id bigint, p_motivo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_log public.claude_mcp_log; f jsonb; v_actual jsonb; v_num text; v_resumen text;
begin
  perform public._claude_exigir();
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Falta p_motivo (queda en el historial).'; end if;
  select * into v_log from public.claude_mcp_log where id = p_log_id for update;
  if not found then raise exception 'No existe la escritura %.', p_log_id; end if;
  if v_log.deshecho_at is not null then raise exception 'La escritura % ya se deshizo el %.', p_log_id, v_log.deshecho_at; end if;
  if v_log.ts < now() - interval '7 days' then
    raise exception 'La escritura % tiene más de 7 días: se recupera a mano desde gestion_versiones.', p_log_id;
  end if;
  if v_log.herramienta = 'claude_deshacer' then raise exception 'No se deshace un deshacer.'; end if;

  -- 1) Comprobar todo antes de tocar nada.
  for f in select * from jsonb_array_elements(v_log.filas) loop
    if f ->> 'tabla' = 'gestion_pedidos' then
      select data into v_actual from public.gestion_pedidos where num = f ->> 'clave' for update;
      v_actual := jsonb_build_object('d', v_actual); f := f || jsonb_build_object('despues', jsonb_build_object('d', f -> 'despues'));
    elsif f ->> 'tabla' = 'gestion_produccion' then
      select data into v_actual from public.gestion_produccion where num = f ->> 'clave' for update;
      v_actual := jsonb_build_object('d', v_actual); f := f || jsonb_build_object('despues', jsonb_build_object('d', f -> 'despues'));
    elsif f ->> 'tabla' = 'postventa' then
      select to_jsonb(p.*) into v_actual from public.postventa p where id = (f ->> 'clave')::bigint for update;
    else
      raise exception 'Tabla inesperada en el registro: %.', f ->> 'tabla';
    end if;
    if v_actual is distinct from f -> 'despues' then
      raise exception 'NO SE DESHIZO NADA: % % cambió después de la escritura de Claude. Revisar a mano en gestion_versiones.',
        f ->> 'tabla', f ->> 'clave';
    end if;
  end loop;

  -- 2) Aplicar.
  for f in select * from jsonb_array_elements(v_log.filas) loop
    if f ->> 'tabla' = 'gestion_pedidos' then
      update public.gestion_pedidos set data = f -> 'antes' where num = f ->> 'clave';
      v_num := f ->> 'clave';
    elsif f ->> 'tabla' = 'gestion_produccion' then
      update public.gestion_produccion set data = f -> 'antes' where num = f ->> 'clave';
    elsif f ->> 'tabla' = 'postventa' and f -> 'antes' = 'null'::jsonb then
      update public.postventa set estado = 'cerrado', cerrado = now(), actualizado = now(),
        historial = historial || jsonb_build_array(jsonb_build_object('f', now(), 'q', 'mcp@casazaru.cl',
          't', 'Anulado: abierto por error — ' || p_motivo))
      where id = (f ->> 'clave')::bigint;
      v_num := f -> 'despues' ->> 'pedido_origen';
    elsif f ->> 'tabla' = 'postventa' then
      update public.postventa set
        estado = f -> 'antes' ->> 'estado', accion = f -> 'antes' ->> 'accion',
        of_retiro = f -> 'antes' ->> 'of_retiro', pedido_trabajo = f -> 'antes' ->> 'pedido_trabajo',
        notas = f -> 'antes' ->> 'notas', cerrado = (f -> 'antes' ->> 'cerrado')::timestamptz, actualizado = now(),
        historial = (f -> 'antes' -> 'historial') || jsonb_build_array(jsonb_build_object('f', now(), 'q', 'mcp@casazaru.cl',
          't', 'Deshecho el último cambio de Claude — ' || p_motivo))
      where id = (f ->> 'clave')::bigint;
      v_num := f -> 'antes' ->> 'pedido_origen';
    end if;
  end loop;

  v_resumen := 'Deshecho: ' || v_log.resumen;
  if v_num is not null then perform public._claude_historial(v_num, v_resumen || ' — ' || p_motivo); end if;
  update public.claude_mcp_log set deshecho_at = now(), deshecho_por = auth.jwt() ->> 'email' where id = p_log_id;
  insert into public.claude_mcp_log (herramienta, args, resumen, filas)
  values ('claude_deshacer', jsonb_build_object('log_id', p_log_id, 'motivo', p_motivo), v_resumen, '[]'::jsonb);
  return jsonb_build_object('ok', true, 'resumen', v_resumen);
end $$;

-- ── Permisos: solo authenticated ejecuta; adentro, solo mcp@ pasa ────────
revoke all on function public.claude_marcar_casillas(text, jsonb, jsonb, text, boolean) from public, anon;
revoke all on function public.claude_mover_envio(text, date, text, text, text, boolean) from public, anon;
revoke all on function public.claude_postventa_abrir(text, text, text, text, text, text, text, text, boolean) from public, anon;
revoke all on function public.claude_postventa_actualizar(bigint, jsonb, jsonb, text, boolean) from public, anon;
revoke all on function public.claude_deshacer(bigint, text) from public, anon;
grant execute on function public.claude_marcar_casillas(text, jsonb, jsonb, text, boolean) to authenticated;
grant execute on function public.claude_mover_envio(text, date, text, text, text, boolean) to authenticated;
grant execute on function public.claude_postventa_abrir(text, text, text, text, text, text, text, text, boolean) to authenticated;
grant execute on function public.claude_postventa_actualizar(bigint, jsonb, jsonb, text, boolean) to authenticated;
grant execute on function public.claude_deshacer(bigint, text) to authenticated;

-- ── Comprobación (debe decir 5, 1, 0, «SEMANA 30 NOVIEMBRE») ─────────────
select
  (select count(*) from pg_proc where proname in ('claude_marcar_casillas','claude_mover_envio',
     'claude_postventa_abrir','claude_postventa_actualizar','claude_deshacer'))      as funciones,
  (select count(*) from pg_trigger where tgname = 'tr_versiones'
     and tgrelid = 'public.postventa'::regclass)                                      as trigger_postventa,
  (select count(*) from public.claude_mcp_log)                                        as escrituras,
  public._claude_semana(date '2026-12-07')                                            as semana_envio_7_dic;

-- Registrar en el panel (Database → Migrations), pegándolo junto con este archivo:
-- insert into supabase_migrations.schema_migrations (version, name, statements)
-- values ('0040', 'claude_mcp_escritura', array[<etiqueta m0040 entre signos $> <este archivo> <la misma etiqueta>]);
