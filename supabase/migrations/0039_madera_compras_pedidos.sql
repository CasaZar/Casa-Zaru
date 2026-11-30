-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es de GESTIÓN (padnttpgzuotxeipjrry). Si se pega en el SQL
-- Editor de otro proyecto, este bloque falla primero y Postgres descarta el
-- resto del script: no se aplica nada.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es de GESTIÓN (padnttpgzuotxeipjrry) y aquí no existe gestion_pedidos. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0039 · Compras de madera asociadas a pedidos (30-11-2026)
--
-- La 0025 dejó dos piezas: los tablones que el taller anota por pedido y la
-- foto del cuaderno cuando llega madera. Faltaba la tercera: decir a qué
-- pedido(s) fue cada COMPRA (lo que se pagó), para poder responder «¿qué
-- pedido no tiene respaldo de compra?» y «¿qué plata de madera no sabemos
-- dónde fue?».
--
--   1) madera_compras: una fila por compra pagada. Puede venir de una factura
--      recibida (documentos_recibidos), de una factura que todavía no está en
--      la base (folio), de un pago sin factura (banco, tarjeta, efectivo) o de
--      una foto del cuaderno (madera_llegadas). Monto NETO en pesos enteros.
--
--   2) madera_compra_destinos: en qué se fue esa compra, en partes:
--        pedido          → un pedido de Producción (pedido_num obligatorio)
--        postventa       → reposición o arreglo (pedido original si se sabe)
--        bodega          → stock sin pedido todavía
--        deuda_anterior  → paga una compra de un mes anterior
--      con su certeza: confirmado (lo dijo el admin), chat (lo dice el chat o
--      el comprobante), deducido (inferencia: hay que confirmarlo).
--      La base no deja repartir más que el neto de la compra.
--
--   3) v_madera_compras: cada compra con lo asignado y lo que falta.
--      v_madera_pedidos_respaldo: cada pedido de Producción con su compra
--      asociada y sus tablones anotados (lo que el boceto llama «sin respaldo»).
--
-- No mueve bodega ni el mayor: eso sigue siendo de la factura (entrada) y de
-- madera_anotar (consumo). Esto es el cruce pago → pedido, nada más.
-- Solo admin: tiene pesos. Sin DELETE: se anula (borrado lógico).
-- Ningún nombre de proveedor ni monto va en este archivo (el repo es público).
-- Antes de aplicar: mirar supabase_migrations.schema_migrations; si la 0039 ya
-- existe, renumerar. Idempotente.
-- ══════════════════════════════════════════════════════════════════════════


-- ══════════════════════════════════════════════════════════════════════════
-- 1) COMPRAS
-- ══════════════════════════════════════════════════════════════════════════
create table if not exists public.madera_compras (
  id                    bigint generated always as identity primary key,
  client_id             uuid not null unique,
  fecha                 date not null check (fecha >= date '2026-01-01'),
  proveedor_id          bigint references public.proveedores(id),
  proveedor_texto       text check (proveedor_texto is null or btrim(proveedor_texto) <> ''),
  fuente                text not null check (fuente in ('factura','banco','tarjeta','efectivo')),
  documento_recibido_id bigint references public.documentos_recibidos(id),
  folio                 text check (folio is null or btrim(folio) <> ''),
  llegada_id            bigint references public.madera_llegadas(id),
  referencia            text,          -- n° de operación, comprobante, cuenta
  neto                  integer not null check (neto > 0),
  nota                  text,
  anulada_at            timestamptz,
  anulada_por           text,
  created_at            timestamptz not null default now(),
  created_by            text default (auth.jwt() ->> 'email'),
  updated_at            timestamptz not null default now(),
  updated_by            text default (auth.jwt() ->> 'email'),
  constraint madera_compra_quien check (proveedor_id is not null or proveedor_texto is not null),
  -- Una compra «factura» dice cuál: la de la base o, mientras no esté cargada, su folio.
  constraint madera_compra_factura check (fuente <> 'factura' or documento_recibido_id is not null or folio is not null)
);
comment on table public.madera_compras is 'Compras de madera pagadas (factura, banco, tarjeta o efectivo). Se reparten a pedidos en madera_compra_destinos. No mueven bodega.';
comment on column public.madera_compras.neto is 'Pesos sin IVA (el IVA de compra es crédito fiscal). Una compra sin factura va por lo pagado.';

-- La misma factura no se carga dos veces.
create unique index if not exists madera_compras_doc_uq on public.madera_compras (documento_recibido_id)
  where documento_recibido_id is not null and anulada_at is null;
create unique index if not exists madera_compras_folio_uq
  on public.madera_compras (coalesce(proveedor_id::text, upper(proveedor_texto)), folio)
  where folio is not null and anulada_at is null;
create index if not exists madera_compras_fecha_idx on public.madera_compras (fecha) where anulada_at is null;


-- ══════════════════════════════════════════════════════════════════════════
-- 2) DESTINOS
-- ══════════════════════════════════════════════════════════════════════════
create table if not exists public.madera_compra_destinos (
  id             bigint generated always as identity primary key,
  client_id      uuid not null unique,
  compra_id      bigint not null references public.madera_compras(id),
  destino        text not null check (destino in ('pedido','postventa','bodega','deuda_anterior')),
  pedido_num     text check (pedido_num is null or btrim(pedido_num) <> ''),
  monto          integer not null check (monto > 0),
  inventario_id  bigint references public.inventario(id),          -- especie, si se sabe
  pulgadas       numeric(14,3) check (pulgadas is null or pulgadas > 0),
  certeza        text not null default 'deducido' check (certeza in ('confirmado','chat','deducido')),
  nota           text,
  anulada_at     timestamptz,
  anulada_por    text,
  created_at     timestamptz not null default now(),
  created_by     text default (auth.jwt() ->> 'email'),
  updated_at     timestamptz not null default now(),
  updated_by     text default (auth.jwt() ->> 'email'),
  constraint madera_destino_pedido check (destino <> 'pedido' or pedido_num is not null),
  constraint madera_destino_sin_pedido check (destino not in ('bodega','deuda_anterior') or pedido_num is null)
);
comment on table public.madera_compra_destinos is 'A qué pedido (o bodega, postventa, deuda anterior) fue cada compra de madera, en pesos netos.';
comment on column public.madera_compra_destinos.pedido_num is 'numStr del pedido (gestion_produccion: num o data->>pedido). Sin FK: Producción tiene filas con llave de Firebase; lo valida el trigger.';

create index if not exists madera_destinos_compra_idx on public.madera_compra_destinos (compra_id) where anulada_at is null;
create index if not exists madera_destinos_pedido_idx on public.madera_compra_destinos (pedido_num) where anulada_at is null;


-- ── Historial (nunca se pierde el estado anterior) ────────────────────────
create table if not exists public.madera_compras_historial (
  id          bigint generated always as identity primary key,
  tabla       text not null check (tabla in ('madera_compras','madera_compra_destinos')),
  fila_id     bigint not null,
  ts          timestamptz not null default now(),
  por         text default (auth.jwt() ->> 'email'),
  accion      text not null check (accion in ('UPDATE','DELETE')),
  anterior    jsonb not null
);
create index if not exists madera_compras_hist_idx on public.madera_compras_historial (tabla, fila_id, ts);

create or replace function public.madera_compras_historial_guardar()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.madera_compras_historial (tabla, fila_id, accion, anterior)
  values (tg_table_name, old.id, tg_op, to_jsonb(old));
  return coalesce(new, old);
end $$;

drop trigger if exists tr_madera_compras_historial on public.madera_compras;
create trigger tr_madera_compras_historial after update or delete on public.madera_compras
  for each row execute function public.madera_compras_historial_guardar();
drop trigger if exists tr_madera_destinos_historial on public.madera_compra_destinos;
create trigger tr_madera_destinos_historial after update or delete on public.madera_compra_destinos
  for each row execute function public.madera_compras_historial_guardar();


-- ── Compras: sellos y anulación ───────────────────────────────────────────
-- La llave, la creación y el «quién» no cambian. Una compra anulada no vuelve,
-- y anularla anula también sus destinos (si no, quedarían repartiendo plata
-- de una compra que no existe).
create or replace function public.madera_compras_antes()
returns trigger language plpgsql as $$
begin
  new.client_id  := old.client_id;
  new.created_at := old.created_at;
  new.created_by := old.created_by;
  new.updated_at := now();
  new.updated_by := coalesce(auth.jwt() ->> 'email', new.updated_by);
  if old.anulada_at is not null and new.anulada_at is distinct from old.anulada_at then
    raise exception 'Una compra anulada no vuelve: cárgala de nuevo';
  end if;
  if old.anulada_at is null and new.anulada_at is not null then
    new.anulada_por := coalesce(auth.jwt() ->> 'email', new.anulada_por);
  elsif new.anulada_at is null and new.neto < (select coalesce(sum(d.monto), 0) from public.madera_compra_destinos d
                                               where d.compra_id = old.id and d.anulada_at is null) then
    raise exception 'El neto (%) no puede quedar bajo lo ya repartido a pedidos', new.neto;
  end if;
  return new;
end $$;
drop trigger if exists tr_madera_compras_antes on public.madera_compras;
create trigger tr_madera_compras_antes before update on public.madera_compras
  for each row execute function public.madera_compras_antes();

create or replace function public.madera_compras_anula_destinos()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.madera_compra_destinos
     set anulada_at = new.anulada_at, anulada_por = new.anulada_por,
         nota = concat_ws(' · ', nota, 'anulado con la compra')
   where compra_id = new.id and anulada_at is null;
  return new;
end $$;
drop trigger if exists tr_madera_compras_anula_destinos on public.madera_compras;
create trigger tr_madera_compras_anula_destinos after update of anulada_at on public.madera_compras
  for each row when (old.anulada_at is null and new.anulada_at is not null)
  execute function public.madera_compras_anula_destinos();


-- ── Destinos: el pedido existe y no se reparte más que la compra ──────────
create or replace function public.madera_destinos_validar()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_compra  public.madera_compras%rowtype;
  v_usado   bigint;
begin
  if tg_op = 'UPDATE' then
    new.client_id  := old.client_id;
    new.compra_id  := old.compra_id;          -- un destino no se cambia de compra: se anula y se crea otro
    new.created_at := old.created_at;
    new.created_by := old.created_by;
    new.updated_at := now();
    new.updated_by := coalesce(auth.jwt() ->> 'email', new.updated_by);
    if old.anulada_at is not null and new.anulada_at is distinct from old.anulada_at then
      raise exception 'Un destino anulado no vuelve: créalo de nuevo';
    end if;
    if old.anulada_at is null and new.anulada_at is not null then
      new.anulada_por := coalesce(auth.jwt() ->> 'email', new.anulada_por);
      return new;                              -- anular siempre se puede
    end if;
  end if;
  if new.anulada_at is not null then
    return new;
  end if;

  if new.pedido_num is not null and not exists (
       select 1 from public.gestion_produccion g
        where g.num = new.pedido_num or g.data ->> 'pedido' = new.pedido_num) then
    raise exception 'El pedido % no está en Producción', new.pedido_num;
  end if;

  -- Bloquea la compra: dos repartos a la vez no pueden pasarse del neto entre los dos.
  select * into v_compra from public.madera_compras where id = new.compra_id for update;
  if v_compra.anulada_at is not null then
    raise exception 'La compra % está anulada', new.compra_id;
  end if;
  select coalesce(sum(d.monto), 0) into v_usado
    from public.madera_compra_destinos d
   where d.compra_id = new.compra_id and d.anulada_at is null and d.id is distinct from new.id;
  if v_usado + new.monto > v_compra.neto then
    raise exception 'La compra % es de $% neto y ya hay $% repartidos: no caben $% más',
      new.compra_id, v_compra.neto, v_usado, new.monto;
  end if;
  return new;
end $$;
drop trigger if exists tr_madera_destinos_validar on public.madera_compra_destinos;
create trigger tr_madera_destinos_validar before insert or update on public.madera_compra_destinos
  for each row execute function public.madera_destinos_validar();


-- ══════════════════════════════════════════════════════════════════════════
-- 3) VISTAS
-- ══════════════════════════════════════════════════════════════════════════
create or replace view public.v_madera_compras with (security_invoker = true) as
select c.id, c.fecha, c.proveedor_id,
       coalesce(p.alias, p.nombre, c.proveedor_texto) as proveedor,
       c.fuente, c.documento_recibido_id, c.folio, c.llegada_id, c.referencia, c.neto, c.nota,
       coalesce(a.asignado, 0)                      as asignado,
       c.neto - coalesce(a.asignado, 0)             as sin_asignar,
       coalesce(a.a_pedidos, 0)                     as a_pedidos,
       coalesce(a.deducido, 0)                      as deducido,
       a.pedidos,
       case when coalesce(a.asignado, 0) = 0       then 'sin_asignar'
            when coalesce(a.asignado, 0) < c.neto  then 'parcial'
            else 'completa' end                     as estado,
       (c.documento_recibido_id is not null or c.folio is not null) as con_factura
from public.madera_compras c
left join public.proveedores p on p.id = c.proveedor_id
left join lateral (
  select sum(d.monto) as asignado,
         sum(d.monto) filter (where d.destino in ('pedido','postventa')) as a_pedidos,
         sum(d.monto) filter (where d.certeza = 'deducido') as deducido,
         array_agg(distinct d.pedido_num) filter (where d.pedido_num is not null) as pedidos
    from public.madera_compra_destinos d
   where d.compra_id = c.id and d.anulada_at is null
) a on true
where c.anulada_at is null;

-- Cada pedido de Producción (ventas, no muestrarios ni devoluciones) con lo
-- que se le asignó de compras y lo que el taller anotó en tablones.
-- «Sin respaldo» = sin compra asignada y sin tablones anotados.
create or replace view public.v_madera_pedidos_respaldo with (security_invoker = true) as
with ped as (
  select coalesce(nullif(g.data ->> 'pedido', ''), g.num) as pedido_num,
         nullif(g.data ->> 'dia_envio', '')               as dia_envio,
         g.data ->> 'tipo'                                 as tipo,
         g.data ->> 'estado'                               as estado
    from public.gestion_produccion g
   where coalesce(g.data ->> 'tipo', 'VENTA') not in ('MUESTRARIO','DEVOLUCION')
),
comp as (
  select d.pedido_num, sum(d.monto) as compra_neto,
         bool_or(d.certeza = 'deducido') as hay_deducido, count(distinct d.compra_id) as compras
    from public.madera_compra_destinos d
    join public.madera_compras c on c.id = d.compra_id and c.anulada_at is null
   where d.anulada_at is null and d.pedido_num is not null
   group by 1
),
anot as (
  select pedido_num, sum(pulgadas) as anotado_pulg
    from public.madera_anotaciones where anulada_at is null group by 1
)
select p.pedido_num,
       case when p.dia_envio ~ '^\d{4}-\d{2}-\d{2}$' then p.dia_envio::date end as dia_envio,
       p.estado,
       coalesce(c.compra_neto, 0)        as compra_neto,
       coalesce(c.compras, 0)            as compras,
       coalesce(c.hay_deducido, false)   as hay_deducido,
       round(coalesce(a.anotado_pulg, 0), 3) as anotado_pulg,
       case when c.compra_neto is null and a.anotado_pulg is null then 'sin_respaldo'
            when c.compra_neto is null then 'solo_tablones'
            when a.anotado_pulg is null then 'solo_compra'
            else 'completo' end          as respaldo
from ped p
left join comp c on c.pedido_num = p.pedido_num
left join anot a on a.pedido_num = p.pedido_num;


-- ── RLS ───────────────────────────────────────────────────────────────────
-- Solo admin: son pesos. Insertar y editar (anular) sí; borrar, nadie.
alter table public.madera_compras            enable row level security;
alter table public.madera_compras            force  row level security;
alter table public.madera_compra_destinos    enable row level security;
alter table public.madera_compra_destinos    force  row level security;
alter table public.madera_compras_historial  enable row level security;
alter table public.madera_compras_historial  force  row level security;

drop policy if exists madera_compras_admin_leer on public.madera_compras;
create policy madera_compras_admin_leer on public.madera_compras
  for select to authenticated using (public.zaru_rol() = 'admin');
drop policy if exists madera_compras_admin_crear on public.madera_compras;
create policy madera_compras_admin_crear on public.madera_compras
  for insert to authenticated with check (public.zaru_rol() = 'admin' and anulada_at is null);
drop policy if exists madera_compras_admin_editar on public.madera_compras;
create policy madera_compras_admin_editar on public.madera_compras
  for update to authenticated using (public.zaru_rol() = 'admin') with check (public.zaru_rol() = 'admin');

drop policy if exists madera_destinos_admin_leer on public.madera_compra_destinos;
create policy madera_destinos_admin_leer on public.madera_compra_destinos
  for select to authenticated using (public.zaru_rol() = 'admin');
drop policy if exists madera_destinos_admin_crear on public.madera_compra_destinos;
create policy madera_destinos_admin_crear on public.madera_compra_destinos
  for insert to authenticated with check (public.zaru_rol() = 'admin' and anulada_at is null);
drop policy if exists madera_destinos_admin_editar on public.madera_compra_destinos;
create policy madera_destinos_admin_editar on public.madera_compra_destinos
  for update to authenticated using (public.zaru_rol() = 'admin') with check (public.zaru_rol() = 'admin');

drop policy if exists madera_compras_hist_leer on public.madera_compras_historial;
create policy madera_compras_hist_leer on public.madera_compras_historial
  for select to authenticated using (public.zaru_rol() = 'admin');

grant select, insert, update on public.madera_compras, public.madera_compra_destinos to authenticated;
grant select on public.madera_compras_historial, public.v_madera_compras,
                public.v_madera_pedidos_respaldo to authenticated;
revoke all on public.madera_compras, public.madera_compra_destinos, public.madera_compras_historial,
              public.v_madera_compras, public.v_madera_pedidos_respaldo from anon;
revoke all on function public.madera_compras_historial_guardar() from public, anon;
revoke all on function public.madera_compras_anula_destinos() from public, anon;
revoke all on function public.madera_destinos_validar() from public, anon;


-- Rollback (las tablas no tienen nada que dependa de ellas; si ya hay compras
-- cargadas, respaldar antes: select * from madera_compras / madera_compra_destinos):
--   drop view public.v_madera_pedidos_respaldo; drop view public.v_madera_compras;
--   drop table public.madera_compra_destinos; drop table public.madera_compras;
--   drop table public.madera_compras_historial;
--   drop function public.madera_destinos_validar(); drop function public.madera_compras_anula_destinos();
--   drop function public.madera_compras_antes(); drop function public.madera_compras_historial_guardar();

-- Registrar en el panel (Database → Migrations), pegándolo junto con este archivo.
-- La cita es «reg0039» entre signos de dólar (así no aparece en el archivo y no se corta):
-- insert into supabase_migrations.schema_migrations (version, name, statements)
-- values ('0039', 'madera_compras_pedidos', array[ <cita reg0039> <este archivo> <cita reg0039> ]);
