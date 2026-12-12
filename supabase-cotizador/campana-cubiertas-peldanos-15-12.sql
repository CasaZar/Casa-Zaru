-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es del COTIZADOR (cmxqorsyxoltrakxawro). Pegar DESPUÉS de la 0019.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is not null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es del COTIZADOR y lo estás corriendo en GESTIÓN. No se aplicó nada.';
  end if;
  if to_regclass('public.campanas') is null then
    raise exception 'PROYECTO EQUIVOCADO: aquí no existe la tabla campanas. No se aplicó nada.';
  end if;
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0019') then
    raise exception 'FALTA LA 0019: aplicar antes 0019_campanas_varias_activas.sql. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- Campaña 4 (nota «Campaña cubiertas 11-12») pasa a cubiertas Y peldaños,
-- desde $200.000, hasta el martes 15-12 a las 12:00 (12-12-2026, decidido
-- por Tomás: «Sí, arámalo»).
--
-- Requiere el panel con las variables {lo_tuyo}, {te_la} y {minimo}
-- (Cotizador 9d9e757, en vivo el 12-12). {minimo} sale de filtros.tramos:
-- «$500.000» a quien cotizó eso o más, «$200.000» al resto.
--
-- Se mantiene la nota: es la que marca a quién ya se le escribió. Solo se
-- cambia si a nadie se le ha escrito todavía con esta campaña (al 12-12 eran 0):
-- así nadie recibe dos versiones distintas de la oferta.
update public.campanas
   set nombre      = 'Cubiertas y peldaños · 10 % con transferencia · hasta el 15-12',
       hasta       = date '2026-12-15',
       producto    = 'varios',
       filtros     = filtros
                     || jsonb_build_object(
                          'productos',          jsonb_build_array('cubierta', 'peldano'),
                          'monto_min',          200000,
                          'monto_min_cerradas', 200000,
                          'tramos',             jsonb_build_array(200000, 500000),
                          -- fuera a quien ya se le ofreció descuento (pedido del usuario, 12-12):
                          -- le llegó una campaña anterior, o tiene una cotización con
                          -- descuento especial (sacar_con_dcto, panel 39319b7)
                          'excluir_notas',      jsonb_build_array('Campaña peldaños', 'Campaña peldaños · ronda 2', 'Campaña Black Friday'),
                          'sacar_con_dcto',     true),
       mensaje     = E'{saludo}, cómo estás?{soy}\n\n{hace} cotizaste {lo_tuyo} {con_nosotros}. Sigues con el proyecto?\n\nEsta semana tenemos espacio en producción y puedo ofrecerte un 10% de descuento pagando con transferencia, en proyectos sobre {minimo}.\n\nSi me confirmas antes del martes 15 a las 12:00, entra a producción el miércoles 16 y {te_la} enviamos el jueves 24 de diciembre.',
       oferta      = '10 % pagando por transferencia sobre $200.000 o $500.000 según lo cotizado, confirmando hasta el martes 15-12 a las 12:00',
       instruccion = 'Cubiertas y peldaños desde $200.000. El mensaje ya dice el monto de su tramo: «sobre $500.000» si cotizó eso o más, «sobre $200.000» si no. De las cerradas, escribe solo a las marcadas «le pareció caro» (salen primero). Si contesta, recotiza con «＋ Nueva cotización» y en Descuento especial elige «10 % con transf.»: 5 % con tarjeta y 10 % justo pagando por transferencia. No uses el «10 %» (con transferencia daría 14,5 %). Confirmado hasta el martes 15 a las 12:00: producción el miércoles 16, despacho el jueves 24-12.',
       updated_at  = now()
 where id = 4
   and nota = 'Campaña cubiertas 11-12'
   and estado = 'activa'
   and deleted_at is null
   and not exists (select 1 from public.cotizaciones q
                    where q.seg_historial::text like '%"Campaña cubiertas 11-12"%');

-- Verificación: debe salir hasta 2026-12-15, producto «varios» y tramos [200000, 500000].
select id, nombre, estado, desde, hasta, producto, filtros->'productos' as productos,
       filtros->'monto_min' as monto_min, filtros->'tramos' as tramos
  from public.campanas where id = 4;

-- Para deshacer (vuelve a como estaba el 11-12):
--   update public.campanas
--      set nombre = 'Cubiertas · 10 % con transferencia · 11-12', hasta = date '2026-12-13', producto = 'cubierta',
--          filtros = (filtros - 'tramos' - 'sacar_con_dcto') || jsonb_build_object('productos', jsonb_build_array(), 'monto_min', 0, 'monto_min_cerradas', 0, 'excluir_notas', jsonb_build_array()),
--          mensaje = E'{saludo}, cómo estás?{soy}\n\n{hace} cotizaste tu cubierta {con_nosotros}. Si te interesa, avísame en qué madera la prefieres y te actualizo la cotización con un 10% de descuento pagando con transferencia.\n\nSi confirmas antes del domingo, entra a producción el lunes y la enviamos la semana del 21 de diciembre.',
--          oferta = '10 % pagando por transferencia, confirmando hasta el domingo 13-12',
--          instruccion = 'De las cerradas, escribe solo a las marcadas «le pareció caro» (salen primero); las cerradas por silencio o por distancia, no. Si contesta, recotiza con «＋ Nueva cotización» y en Descuento especial elige «10 % con transf.»: 5 % con tarjeta y 10 % justo pagando por transferencia. No uses el «10 %» (con transferencia daría 14,5 %). Confirmado hasta el domingo 13: producción semana del 14-12, despacho semana del 21-12.'
--    where id = 4;
