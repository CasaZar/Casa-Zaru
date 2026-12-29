-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is not null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es del COTIZADOR (cmxqorsyxoltrakxawro) y lo estás corriendo en GESTIÓN. No se aplicó nada.';
  end if;
  if to_regclass('public.fototeca_anuncios') is null then
    raise exception 'FALTA LA 0026. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────
-- Prueba de la 0026. NO DEJA NADA GUARDADO: termina SIEMPRE con un error a propósito, que deshace todo.
-- Si todo está bien, el error dice «PRUEBA 0026 OK».
do $prueba$
declare
  cote text := '{"email":"mariajose.mgrunen@gmail.com","role":"authenticated"}';
  tomas text := '{"email":"hola@casazaru.cl","role":"authenticated"}';
  otro text := '{"email":"crodriguez.casazaru@gmail.com","role":"authenticated"}';
  k uuid := gen_random_uuid(); a bigint; b bigint; n int; s text; fallo text := '';
begin
  perform set_config('request.jwt.claims', cote, true);
  -- 1) marcar: cuenta lo que cambia, repetir no cambia nada, un número malo no entra
  if public.fototeca_marcar_lista(array['C999-0001', 'M99999', 'C999-0001'], 'lista') <> 2 then fallo := fallo || ' [1 marcar]'; end if;
  if public.fototeca_marcar_lista(array['C999-0001'], 'lista') <> 0 then fallo := fallo || ' [1 repetir]'; end if;
  if public.fototeca_marcar_lista(array['C999-0001'], 'descartada') <> 1 then fallo := fallo || ' [1 descartar]'; end if;
  select count(*) into n from public.fototeca_listas_historial where item_id = 'C999-0001' and antes ->> 'estado' = 'lista' and por like 'mariajose%';
  if n <> 1 then fallo := fallo || ' [1 historial]'; end if;
  begin perform public.fototeca_marcar_lista(array['x; drop'], 'lista'); fallo := fallo || ' [1 id malo]'; exception when check_violation then null; end;
  -- 2) pedir: la misma clave no crea dos
  a := public.fototeca_anuncio_pedir(k, ' ', 'reel', 'A tu medida', '', array['C999-0002', 'C999-0001']);
  b := public.fototeca_anuncio_pedir(k, 'otro', 'reel', '', '', array['C999-0002']);
  if a <> b then fallo := fallo || ' [2 duplicado]'; end if;
  select nombre || piezas::text || created_by into s from public.fototeca_anuncios where id = a;
  if s <> 'Anuncio nuevo{C999-0002,C999-0001}mariajose.mgrunen@gmail.com' then fallo := fallo || ' [2 datos: ' || s || ']'; end if;
  begin perform public.fototeca_anuncio_pedir(gen_random_uuid(), 'x', 'reel', '', '', array[]::text[]); fallo := fallo || ' [2 sin fotos]'; exception when check_violation then null; end;
  -- 3) María José no entrega ni aprueba
  begin perform public.fototeca_anuncio_material(a, 'listo', '{}'); fallo := fallo || ' [3 material]'; exception when raise_exception then null; end;
  perform set_config('request.jwt.claims', tomas, true);
  perform public.fototeca_anuncio_material(a, 'por_aprobar', '{"laminas":["anuncios/x/1.jpg"]}');
  begin perform public.fototeca_anuncio_material(a, 'por_aprobar', '{"otra":1}'); fallo := fallo || ' [3 campo raro]'; exception when check_violation then null; end;
  perform set_config('request.jwt.claims', cote, true);
  begin perform public.fototeca_anuncio_accion(a, 'aprobar'); fallo := fallo || ' [3 aprobar]'; exception when raise_exception then null; end;
  begin perform public.fototeca_anuncio_accion(a, 'quitar'); fallo := fallo || ' [3 quitar con boceto]'; exception when raise_exception then null; end;
  begin perform public.fototeca_anuncio_accion(a, 'cambio', '  '); fallo := fallo || ' [3 cambio vacio]'; exception when raise_exception then null; end;
  -- 4) ella pide un cambio, se entrega de nuevo, Tomás aprueba (dos veces no molesta)
  if public.fototeca_anuncio_accion(a, 'cambio', 'más luz') <> 'pedido' then fallo := fallo || ' [4 cambio]'; end if;
  perform set_config('request.jwt.claims', tomas, true);
  perform public.fototeca_anuncio_material(a, 'por_aprobar', '{}');
  if public.fototeca_anuncio_accion(a, 'aprobar') <> 'aprobado' or public.fototeca_anuncio_accion(a, 'aprobar') <> 'aprobado' then fallo := fallo || ' [4 aprobar]'; end if;
  perform public.fototeca_anuncio_accion(a, 'quitar');
  begin perform public.fototeca_anuncio_accion(a, 'aprobar'); fallo := fallo || ' [4 quitado]'; exception when raise_exception then null; end;
  perform public.fototeca_anuncio_accion(a, 'restaurar');
  select count(*) into n from public.fototeca_anuncios_historial where anuncio_id = a;
  if n <> 6 then fallo := fallo || ' [4 historial ' || n || ']'; end if;
  -- 5) una pieza M de 5 cifras y una de la cámara se pueden marcar como usadas
  if public.fototeca_marcar_uso(array['M99999', 'C999-0001'], 'reel') <> 2 then fallo := fallo || ' [5 usos]'; end if;
  -- 6) César: ni lee ni escribe. María José lee, pero no escribe directo ni ve el historial
  perform set_config('request.jwt.claims', otro, true);
  begin perform public.fototeca_marcar_lista(array['C999-0003'], 'lista'); fallo := fallo || ' [6 César marca]'; exception when raise_exception then null; end;
  begin perform public.fototeca_anuncio_pedir(gen_random_uuid(), 'x', 'reel', '', '', array['C999-0003']); fallo := fallo || ' [6 César pide]'; exception when raise_exception then null; end;
  set local role authenticated;
  select count(*) into n from public.fototeca_anuncios; if n <> 0 then fallo := fallo || ' [6 César lee]'; end if;
  perform set_config('request.jwt.claims', cote, true);
  select count(*) into n from public.fototeca_anuncios where id = a; if n <> 1 then fallo := fallo || ' [6 María José no lee]'; end if;
  select count(*) into n from public.fototeca_anuncios_historial; if n <> 0 then fallo := fallo || ' [6 historial visible]'; end if;
  begin update public.fototeca_anuncios set nombre = 'x' where id = a; fallo := fallo || ' [6 escribe directo]'; exception when insufficient_privilege then null; end;
  set local role anon;
  begin select count(*) into n from public.fototeca_listas; fallo := fallo || ' [6 público lee]'; exception when insufficient_privilege then null; end;
  begin perform public.fototeca_marcar_lista(array['C999-0003'], 'lista'); fallo := fallo || ' [6 público marca]'; exception when insufficient_privilege then null; end;
  reset role;
  if fallo = '' then raise exception 'PRUEBA 0026 OK (no quedó nada guardado)'; end if;
  raise exception 'PRUEBA 0026 CON FALLAS:%', fallo;
end
$prueba$;
