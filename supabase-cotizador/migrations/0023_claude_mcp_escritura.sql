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
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0022') then
    raise exception 'FALTA LA 0022: aplicar antes 0022_bandeja_sombra.sql. No se aplicó nada.';
  end if;
  if to_regclass('public.whatsapp_pendientes_historial') is null then
    raise exception 'Falta whatsapp_pendientes_historial. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0023 · COTIZADOR · Escritura acotada para el MCP de Claude (04-12-2026)
--
-- Par de la 0040 de Gestión. Una sola cosa: marcar un pendiente de WhatsApp
-- (whatsapp_pendientes) como respondido / no corresponde / cerrado, o
-- reabrirlo (estado «pendiente»), igual que wa_marcar() del panel.
--
-- Quién puede: SOLO el usuario de Auth mcp@casazaru.cl de ESTE proyecto (por
-- su correo en el JWT). No tiene acceso a ninguna tabla por su cuenta.
--
-- · Freno de concurrencia: p_antes = el estado que Claude leyó; si ya es otro,
--   aborta sin escribir.
-- · La versión anterior la guarda el trigger de siempre
--   (whatsapp_pendientes_hist → whatsapp_pendientes_historial), y updated_by
--   queda en mcp@casazaru.cl.
-- · Deja una fila en claude_mcp_log con el motivo.
-- · Deshacer = volver a llamarla con el estado anterior (p. ej. «pendiente»).
-- · p_probar = true valida y responde sin escribir.
--
-- Antes de aplicar: mirar supabase_migrations.schema_migrations; si la 0023
-- ya existe, renumerar. Idempotente.
--
-- ROLLBACK (respaldar antes: select * from public.claude_mcp_log):
--   drop function if exists public.claude_pendiente_marcar(uuid, text, text, text, boolean);
--   drop table if exists public.claude_mcp_log;
--   delete from supabase_migrations.schema_migrations where version = '0023';
-- ══════════════════════════════════════════════════════════════════════════

create table if not exists public.claude_mcp_log (
  id           bigint generated always as identity primary key,
  ts           timestamptz not null default now(),
  por          text        not null default coalesce(auth.jwt() ->> 'email', current_user),
  herramienta  text        not null,
  args         jsonb       not null,
  resumen      text        not null,
  filas        jsonb       not null
);
comment on table public.claude_mcp_log is
  'Cada escritura del MCP de Claude (0023), con antes y después. Solo la escriben las funciones claude_*.';
create index if not exists claude_mcp_log_ts_idx on public.claude_mcp_log (ts desc);
alter table public.claude_mcp_log enable row level security;
alter table public.claude_mcp_log force  row level security;
revoke all on public.claude_mcp_log from anon, authenticated;
-- Sin policies: la leen el MCP oficial (solo lectura) y el panel de Supabase.

create or replace function public.claude_pendiente_marcar(
  p_id uuid, p_estado text, p_antes text, p_motivo text, p_probar boolean default false)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_f public.whatsapp_pendientes; v_resumen text; v_log bigint; v_despues jsonb;
begin
  if lower(coalesce(auth.jwt() ->> 'email', '')) <> 'mcp@casazaru.cl' then
    raise exception 'Solo el usuario del MCP puede usar esta función.' using errcode = '42501';
  end if;
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Falta p_motivo.'; end if;
  if p_estado not in ('pendiente', 'respondido', 'no_corresponde', 'cerrado') then
    raise exception 'p_estado: pendiente, respondido, no_corresponde o cerrado.';
  end if;

  select * into v_f from public.whatsapp_pendientes where id = p_id and deleted_at is null for update;
  if not found then raise exception 'No existe ese pendiente (o está borrado).'; end if;
  if v_f.estado is distinct from p_antes then
    raise exception 'CAMBIÓ MIENTRAS TANTO: el pendiente de % hoy está «%», no «%». Vuelve a leer.',
      v_f.cliente, v_f.estado, p_antes;
  end if;
  if v_f.estado = p_estado then
    return jsonb_build_object('ok', true, 'sin_cambios', true, 'resumen', v_f.cliente || ': ya estaba «' || p_estado || '».');
  end if;

  v_resumen := 'Pendiente WhatsApp ' || coalesce(v_f.canal, '') || ' de ' || v_f.cliente || ': «' || v_f.estado || '» → «' || p_estado || '»';
  if p_probar then
    return jsonb_build_object('ok', true, 'probar', true, 'resumen', v_resumen);
  end if;

  update public.whatsapp_pendientes set
    estado       = p_estado,
    resuelto_at  = case when p_estado = 'pendiente' then null else now() end,
    resuelto_por = case when p_estado = 'pendiente' then null else 'mcp@casazaru.cl' end
  where id = p_id
  returning to_jsonb(whatsapp_pendientes.*) into v_despues;

  insert into public.claude_mcp_log (herramienta, args, resumen, filas)
  values ('claude_pendiente_marcar',
          jsonb_build_object('id', p_id, 'estado', p_estado, 'motivo', p_motivo), v_resumen,
          jsonb_build_array(jsonb_build_object('tabla', 'whatsapp_pendientes', 'clave', p_id::text,
            'antes', to_jsonb(v_f), 'despues', v_despues)))
  returning id into v_log;
  return jsonb_build_object('ok', true, 'log_id', v_log, 'resumen', v_resumen,
    'deshacer', jsonb_build_object('p_estado', v_f.estado, 'p_antes', p_estado));
end $$;

revoke all on function public.claude_pendiente_marcar(uuid, text, text, text, boolean) from public, anon;
grant execute on function public.claude_pendiente_marcar(uuid, text, text, text, boolean) to authenticated;

-- ── Comprobación (debe decir 1 y 0) ──────────────────────────────────────
select
  (select count(*) from pg_proc where proname = 'claude_pendiente_marcar') as funcion,
  (select count(*) from public.claude_mcp_log)                            as escrituras;

-- Registrar en el panel (Database → Migrations), pegándolo junto con este archivo:
-- insert into supabase_migrations.schema_migrations (version, name, statements)
-- values ('0023', 'claude_mcp_escritura', array[<etiqueta m0023 entre signos $> <este archivo> <la misma etiqueta>]);
