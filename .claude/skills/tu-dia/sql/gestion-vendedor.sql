-- Cerebro Zaru · El día del vendedor, desde la GESTIÓN (padnttpgzuotxeipjrry). Solo lectura.
-- Correr con mcp__supabase-gestion__execute_sql y guardar el resultado TAL CUAL.
-- Autor de un aviso = quién editó ese pedido según gestion_versiones (0038, lo anota el servidor) a menos de
-- 10 s de la marca; si no hay versión, el usuario del historial (desde 02-12-2026). «Sistema» = sin autor.
-- Ventas = tipo VENTA del vendedor, del lunes al día; val_prod es CON IVA.
with p as (select h, case when extract(isodow from h)=1 then h-2 else h-1 end d
           from (select (now() at time zone 'America/Santiago')::date h) x),
v as (select email, lower(translate(split_part(nombre,' ',1),'áéíóúÁÉÍÓÚ','aeiouAEIOU')) pila from gestion_usuarios where rol='vendedor' order by creado_at limit 1),
h as (select distinct on (num, entry->>'accion') num, entry->>'usuario' usuario, to_timestamp(ts::bigint/1000.0) ts
      from gestion_historial, p
      where ts ~ '^\d{13}$' and (to_timestamp(ts::bigint/1000.0) at time zone 'America/Santiago')::date=p.d
        and entry->>'accion' ~ '^✓ Marcado: (Aviso|Comprobante|Recib|Pidi)'
      order by num, entry->>'accion', gestion_historial.ts),
a as (select h.ts, coalesce((select g.por from gestion_versiones g where g.tabla='gestion_pedidos' and g.clave=h.num
        and g.ts between h.ts - interval '10 seconds' and h.ts + interval '10 seconds' order by abs(extract(epoch from g.ts-h.ts)) limit 1),
        nullif(h.usuario,'Sistema')) autor from h),
f as (select case when data->>'fecha' ~ '^\d{1,2}[/-]\d{1,2}[/-]\d{4}$' then to_date(replace(data->>'fecha','-','/'),'DD/MM/YYYY') end fecha,
        coalesce(nullif(data->>'val_prod','')::numeric,0) vp
      from gestion_finanzas, v
      where coalesce(nullif(data->>'tipo',''),'VENTA')='VENTA'
        and lower(translate(data->>'vendedor','áéíóúÁÉÍÓÚ','aeiouAEIOU'))=v.pila)
select json_build_object(
  'fecha',(select d from p),
  'avisos',(select coalesce(json_agg(to_char(a.ts at time zone 'America/Santiago','HH24:MI:SS') order by a.ts),'[]') from a,v where a.autor=v.email),
  'avisos_sin_autor',(select count(*) from a where autor is null),
  'ventas_n',(select count(*) from f,p where fecha between date_trunc('week',p.d)::date and p.d),
  'ventas_monto',(select coalesce(sum(vp),0) from f,p where fecha between date_trunc('week',p.d)::date and p.d)
) r;
