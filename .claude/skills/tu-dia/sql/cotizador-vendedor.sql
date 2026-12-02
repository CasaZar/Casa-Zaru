-- Cerebro Zaru · El día del vendedor, desde el COTIZADOR (cmxqorsyxoltrakxawro). Solo lectura.
-- Correr con mcp__supabase-cotizador__execute_sql y guardar el resultado TAL CUAL. Sin nombres de clientes.
-- Día = ayer en hora de Santiago (los lunes, el sábado). Vendedor = el activo de la tabla vendedores.
-- Primer contacto = cotizaciones de la web cuyo primer toque lo hizo el vendedor ese día (mediana de horas).
with p as (select h, case when extract(isodow from h)=1 then h-2 else h-1 end d
           from (select (now() at time zone 'America/Santiago')::date h) x),
v as (select email, nombre from vendedores where activo order by creado limit 1),
t as (select ts at time zone 'America/Santiago' l, cotizacion_id, hecho_por from toques),
c as (select *, fecha_creacion at time zone 'America/Santiago' l from cotizaciones where coalesce(eliminada,false)=false),
ev as (select l,'s' k from t,v,p where hecho_por=v.email and l::date=p.d
       union all select l,'c' from c,v,p where user_email=v.email and l::date=p.d),
mia as (select coalesce(nullif(regexp_replace(contacto,'\D','','g'),''),cliente) quien from c,v,p where user_email=v.email and l::date=p.d),
primero as (select c.id, c.l, min(t.l) pt, (array_agg(t.hecho_por order by t.l))[1] quien
            from c join t on t.cotizacion_id=c.id where c.user_email is null and c.asignado_a is null group by c.id, c.l)
select json_build_object(
  'fecha',(select d from p),
  'nombre',(select nombre from v),
  'eventos',(select coalesce(json_agg(json_build_object('t',to_char(l,'HH24:MI:SS'),'k',k) order by l),'[]') from ev),
  'clientes',(select count(distinct quien) from mia),
  'meta',(select case extract(isodow from p.d) when 1 then s.meta_toques_lunes when 6 then s.meta_toques_sabado else s.meta_toques_normal end from config_seguimiento s, p limit 1),
  'primer_contacto_n',(select count(*) from primero,v,p where pt::date=p.d and quien=v.email),
  'primer_contacto_horas',(select round((percentile_cont(0.5) within group (order by extract(epoch from pt-primero.l)/3600))::numeric,1) from primero,v,p where pt::date=p.d and quien=v.email)
) r;
