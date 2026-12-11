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

-- Campaña cubiertas 11-12 (11-12-2026, decidida por Tomás: «va el 10»).
--
-- 1) Termina las dos campañas vencidas que seguían «activas»: peldaños
--    ronda 2 (venció el 05-12) y Black Friday (venció el 30-11). Ya no se
--    mostraban en Seguimiento; terminarlas cierra sus resultados. Solo cambia
--    el estado de esas dos filas, por id, nota y estado anterior.
update public.campanas
   set estado = 'terminada', updated_at = now()
 where id in (2, 3)
   and nota in ('Campaña peldaños · ronda 2', 'Campaña Black Friday')
   and estado = 'activa'
   and deleted_at is null;

-- 2) Inserta la campaña nueva como BORRADOR: se revisa y se activa en el
--    panel (pestaña Campañas → Ver → Activar). Si ya existe la nota, no hace nada.
--   A quién: cotizaron cubierta desde el 01-11, sin monto mínimo; abiertas y
--   cerradas, sin los que compraron, compraron en otro lado o desistieron.
--   Los de 2 mensajes sin respuesta NO salen (mostrar_tope = false).
--   El panel no puede filtrar las cerradas por motivo: la instrucción le pide
--   a César escribirles solo a las marcadas «le pareció caro» (salen primero).
insert into public.campanas (nombre, nota, estado, desde, hasta, producto, filtros, mensaje, oferta, instruccion)
select
  'Cubiertas · 10 % con transferencia · 11-12',
  'Campaña cubiertas 11-12',
  'borrador',
  date '2026-12-11',
  date '2026-12-13',
  'cubierta',
  jsonb_build_object(
    'productos',          jsonb_build_array(),
    'cotizo_desde',       '2026-11-01',
    'monto_min',          0,
    'monto_min_cerradas', 0,
    'incluir_cerradas',   true,
    'sacar_compraron',    true,
    'sacar_otro_lado',    true,
    'sacar_desistio',     true,
    'solo_antes_de',      '',
    'sacar_si_cotizo',    jsonb_build_array(),
    'excluir_notas',      jsonb_build_array(),
    'mostrar_tope',       false
  ),
  E'{saludo}, cómo estás?{soy}\n\n{hace} cotizaste tu cubierta {con_nosotros}. Si te interesa, avísame en qué madera la prefieres y te actualizo la cotización con un 10% de descuento pagando con transferencia.\n\nSi confirmas antes del domingo, entra a producción el lunes y la enviamos la semana del 21 de diciembre.',
  '10 % pagando por transferencia, confirmando hasta el domingo 13-12',
  'De las cerradas, escribe solo a las marcadas «le pareció caro» (salen primero); las cerradas por silencio o por distancia, no. Si contesta, recotiza con «＋ Nueva cotización» y en Descuento especial elige «10 % con transf.»: 5 % con tarjeta y 10 % justo pagando por transferencia. No uses el «10 %» (con transferencia daría 14,5 %). Confirmado hasta el domingo 13: producción semana del 14-12, despacho semana del 21-12.'
where not exists (select 1 from public.campanas where nota = 'Campaña cubiertas 11-12' and deleted_at is null);

-- Verificación: la 2 y la 3 deben salir «terminada» y la nueva «borrador».
select id, nombre, estado, desde, hasta, producto from public.campanas order by id;

-- Para deshacer:
--   la campaña nueva (solo si sigue en borrador y nadie fue escrito con la nota):
--     update public.campanas set deleted_at = now() where nota = 'Campaña cubiertas 11-12' and estado = 'borrador';
--   volver a activar las vencidas (no hace falta: ya no se mostraban):
--     update public.campanas set estado = 'activa' where id in (2, 3) and estado = 'terminada';
