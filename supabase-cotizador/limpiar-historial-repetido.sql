-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es del COTIZADOR (cmxqorsyxoltrakxawro). Pegar DESPUÉS de la 0025.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is not null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es del COTIZADOR (cmxqorsyxoltrakxawro) y lo estás corriendo en GESTIÓN. No se aplicó nada.';
  end if;
  if to_regclass('public.mensajes_historial') is null then
    raise exception 'PROYECTO EQUIVOCADO: aquí no existe la tabla mensajes_historial. No se aplicó nada.';
  end if;
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0025') then
    raise exception 'FALTA LA 0025: aplicar antes 0025_historial_sin_repetidos.sql. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ═════════════════════════════════════════════════════════════════════════
-- COTIZADOR · Borra las copias idénticas del historial de ejemplos (13-12-2026)
--
-- CORRIDO el 14-12-2026 con ok explícito del usuario: borró 21.437 y quedaron 754. No volver a correr.
--
-- BORRADO FÍSICO: correr solo con el ok explícito del usuario.
--
-- Solo mira mensajes_historial con tabla = 'mensajes_ejemplos' y hasta el id
-- 22234 (lo que está en el respaldo). Una fila sobra cuando la versión que
-- guarda es igual (sin contar updated_at / updated_by) a la versión siguiente
-- de ese mismo ejemplo, o a la que está viva hoy. Queda una fila por cada
-- cambio real. Chats, borradores, envíos, links, push y campañas no se tocan.
--
-- Esperado el 13-12-2026: borra 21.437 y quedan 754 (20 de ejemplos + 734 de
-- las otras tablas). Si no calza exacto, se detiene y no borra nada.
--
-- RESPALDO (comprobado: 22.191 filas, ids 6 a 22234, misma suma de ids):
--   G:\Mi unidad\Casa Zaru\Respaldos Cotizador\ANTES-de-limpiar-historial-2026-12-13.zip
-- ROLLBACK: volver a insertar desde ese JSON (tablas.mensajes_historial) con
--   insert … overriding system value … on conflict (id) do nothing.
-- ═════════════════════════════════════════════════════════════════════════

do $limpia$
declare
  v_borradas bigint; v_suma numeric; v_quedan bigint;
begin
  lock table public.mensajes_ejemplos, public.mensajes_historial in share row exclusive mode;

  with h as (
    select id, fila_id,
           anterior - array['updated_at', 'updated_by'] as version,
           lead(anterior - array['updated_at', 'updated_by']) over (partition by fila_id order by id) as siguiente
      from public.mensajes_historial
     where tabla = 'mensajes_ejemplos'
  ), sobran as (
    select h.id
      from h left join public.mensajes_ejemplos e on e.id = h.fila_id
     where h.id <= 22234
       and h.version = coalesce(h.siguiente, to_jsonb(e) - array['updated_at', 'updated_by'])
  ), borradas as (
    delete from public.mensajes_historial m using sobran s where m.id = s.id returning m.id
  )
  select count(*), sum(id) into v_borradas, v_suma from borradas;

  select count(*) into v_quedan from public.mensajes_historial where id <= 22234;

  if v_borradas <> 21437 or v_suma <> 241158992 or v_quedan <> 754 then
    raise exception 'NO CALZA: borraría % (se esperaban 21437) y quedarían % (754). No se borró nada: avisar a Claude.', v_borradas, v_quedan;
  end if;
end
$limpia$;

-- ── Comprobación: ejemplos 20 y las demás tablas igual que antes ─────────
select tabla, count(*) as filas from public.mensajes_historial group by 1 order by 2 desc;
