-- ── CANDADO DE PROYECTO (no borrar) ──────────────────────────────────────
-- Este archivo es de GESTIÓN (padnttpgzuotxeipjrry). Si se pega en el SQL
-- Editor de otro proyecto, este bloque falla primero y Postgres descarta el
-- resto del script: no se aplica nada.
do $candado$
begin
  if to_regclass('public.gestion_pedidos') is null then
    raise exception 'PROYECTO EQUIVOCADO: este SQL es de GESTIÓN (padnttpgzuotxeipjrry) y aquí no existe gestion_pedidos. No se aplicó nada.';
  end if;
  if not exists (select 1 from supabase_migrations.schema_migrations where version = '0035') then
    raise exception 'FALTA LA 0035 (origen_clientes): esta migración solo cambia su función. No se aplicó nada.';
  end if;
  if to_regprocedure('public.origen_clasificar(jsonb)') is null then
    raise exception 'Falta public.origen_clasificar(jsonb): revisar antes de seguir. No se aplicó nada.';
  end if;
end
$candado$;
-- ─────────────────────────────────────────────────────────────────────────

-- ══════════════════════════════════════════════════════════════════════════
-- 0041 · GESTIÓN · Canal «ChatGPT u otra IA» en el origen de clientes (11-12-2026)
--
-- Plan de visibilidad en asistentes de IA: para saber si de verdad llega gente
-- desde ChatGPT, Gemini, Claude o Perplexity hay que poder contarla. Hasta hoy
-- una visita con utm_source=chatgpt.com caía en «Web» (por el sitio previo
-- casazaru.cl) y una que venía de gemini.google.com, en «Google orgánico / Maps».
--
-- Qué cambia: SOLO la función origen_clasificar. Es la misma de la 0035 con un
-- bloque nuevo (marcado «NUEVO 0041»), puesto ANTES de la regla de Google
-- orgánico porque gemini.google.com también calza con «google.».
--   · ChatGPT agrega utm_source=chatgpt.com a los links que cita.
--   · Perplexity, Claude y Copilot: por utm_source o por el sitio previo.
--   · Gemini: solo por el sitio previo.
--   · El «Modo IA» del buscador de Google no deja marca propia: sigue en
--     «Google orgánico / Maps». No se puede separar.
-- Un clic en anuncio (gclid, Meta pagado) sigue ganando: van antes.
--
-- El nombre del canal es el de index.html (CANAL_IA). Si se cambia en un lado,
-- se cambia en el otro.
--
-- No toca filas: al 11-12-2026 ninguna cotización traía marca de un asistente
-- (0 en cotizaciones del Cotizador), así que no hay nada que reclasificar. Los
-- eventos que entren desde ahora se clasifican con la regla nueva.
-- Idempotente. Rollback al final.
-- ══════════════════════════════════════════════════════════════════════════

create or replace function public.origen_clasificar(o jsonb)
returns jsonb language plpgsql immutable as $$
declare
  src  text := lower(coalesce(o->>'utm_source', ''));
  med  text := coalesce(o->>'utm_medium', '');
  cont text := coalesce(o->>'utm_content', '');
  ref  text := lower(coalesce(o->>'ref', ''));
  camp text := nullif(o->>'utm_campaign', '');
  gcid text := coalesce(o->>'gad_campaignid', '');
  ubi  text;
begin
  if o is null or o = '{}'::jsonb then return null; end if;

  if (o->>'profesional') = 'true' then
    return jsonb_build_object('canal', 'Referido', 'ubicacion', 'Profesional');
  end if;

  if (o->>'gclid') = 'true' or (o->>'gbraid') = 'true' or gcid <> ''
     or (src ~ 'google' and lower(med) ~ '(cpc|ppc|paid|ads)') then
    return jsonb_strip_nulls(jsonb_build_object('canal', 'Google anuncio',
      'codigo', case gcid when '23374012785' then 'GB' when '24179981440' then 'GS' else 'G' end,
      'ubicacion', case gcid when '23374012785' then 'Búsqueda' when '24179981440' then 'Shopping' end,
      'campana', camp, 'anuncio', nullif(o->>'utm_term', '')));
  end if;

  if src in ('fb', 'ig', 'facebook', 'instagram', 'meta', 'an', 'msg', 'th') then
    if cont = 'link_in_bio' or lower(med) in ('social', 'organic', 'bio', '') then
      return jsonb_strip_nulls(jsonb_build_object('canal', 'Instagram',
        'ubicacion', case when cont = 'link_in_bio' then 'Link de la bio' end));
    end if;
    ubi := case med
      when 'Instagram_Stories'      then 'Historia IG'
      when 'Instagram_Reels'        then 'Reel IG'
      when 'Instagram_Feed'         then 'Feed IG'
      when 'Instagram_Explore'      then 'Explorar IG'
      when 'Instagram_Profile_Feed' then 'Perfil IG'
      when 'Facebook_Stories'       then 'Historia FB'
      when 'Facebook_Mobile_Reels'  then 'Reel FB'
      when 'Facebook_Reels'         then 'Reel FB'
      when 'Facebook_Mobile_Feed'   then 'Feed FB'
      when 'Facebook_Desktop_Feed'  then 'Feed FB'
      when 'Facebook_Marketplace'   then 'Marketplace FB'
      when 'Facebook_Right_Column'  then 'Columna FB'
      when 'Messenger_Inbox'        then 'Messenger'
      else case when lower(med) ~ '^paid' then null else nullif(replace(med, '_', ' '), '') end end;
    return jsonb_strip_nulls(jsonb_build_object('canal', 'Meta anuncio', 'ubicacion', ubi,
      'campana', camp, 'anuncio', nullif(cont, '')));
  end if;

  if src ~ '(klaviyo|email|mail|newsletter)' or lower(med) ~ 'email' then
    return jsonb_strip_nulls(jsonb_build_object('canal', 'Correo', 'campana', camp));
  end if;

  -- ── NUEVO 0041: asistentes de IA. Antes de Google orgánico (gemini.google.com). ──
  if src ~ '(chatgpt|openai|perplexity|claude|copilot|gemini)'
     or ref ~ '(chatgpt\.com|chat\.openai\.com|perplexity\.ai|claude\.ai|copilot\.microsoft\.com|gemini\.google\.com)' then
    return jsonb_build_object('canal', 'ChatGPT u otra IA', 'ubicacion', case
      when src ~ '(chatgpt|openai)' or ref ~ '(chatgpt|openai)' then 'ChatGPT'
      when src ~ 'perplexity'       or ref ~ 'perplexity'       then 'Perplexity'
      when src ~ 'claude'           or ref ~ 'claude'           then 'Claude'
      when src ~ 'copilot'          or ref ~ 'copilot'          then 'Copilot'
      else 'Gemini' end);
  end if;

  if src ~ 'google' or ref ~ '(^|\.)google\.' then
    return jsonb_build_object('canal', 'Google orgánico / Maps');
  end if;

  if ref ~ 'manychat' then
    return jsonb_build_object('canal', 'Many Chat');
  end if;

  if ref ~ 'instagram' then
    return jsonb_build_object('canal', 'Instagram');
  end if;

  if ref ~ 'casazaru' then
    return jsonb_build_object('canal', 'Web');
  end if;

  return null;
end $$;
comment on function public.origen_clasificar(jsonb) is 'Marcas de origen del Cotizador → canal de la lista fija de la Gestión (0035; canal de IA desde la 0041). Única fuente de esta regla.';


-- ── Registro ─────────────────────────────────────────────────────────────
insert into supabase_migrations.schema_migrations (version, name, statements)
values ('0041', 'origen_canal_ia', array[
  'origen_clasificar(jsonb): canal «ChatGPT u otra IA» por utm_source o sitio previo de un asistente, antes de Google orgánico'
])
on conflict (version) do nothing;


-- ── Verificación ─────────────────────────────────────────────────────────
-- prueba_chatgpt   → ChatGPT u otra IA / ChatGPT   (antes: Web)
-- prueba_gemini    → ChatGPT u otra IA / Gemini    (antes: Google orgánico / Maps)
-- prueba_google    → Google orgánico / Maps        (no cambia)
-- prueba_anuncio   → Google anuncio                (el anuncio sigue ganando)
-- prueba_meta      → Meta anuncio / Historia IG    (no cambia)
-- prueba_web       → Web                           (no cambia)
select
  public.origen_clasificar('{"utm_source":"chatgpt.com","ref":"www.casazaru.cl"}')                                               as prueba_chatgpt,
  public.origen_clasificar('{"ref":"gemini.google.com"}')                                                                         as prueba_gemini,
  public.origen_clasificar('{"ref":"www.google.com"}')                                                                            as prueba_google,
  public.origen_clasificar('{"utm_source":"chatgpt.com","gclid":true}')                                                           as prueba_anuncio,
  public.origen_clasificar('{"utm_source":"ig","utm_medium":"Instagram_Stories","utm_content":"VIDEO_X","utm_campaign":"TOFU"}')  as prueba_meta,
  public.origen_clasificar('{"ref":"www.casazaru.cl"}')                                                                           as prueba_web,
  (select max(version) from supabase_migrations.schema_migrations)                                                                as ultima_migracion;


-- ── ROLLBACK (no correr junto con lo de arriba) ──────────────────────────
-- Volver a correr el bloque «2. Clasificar un origen» de 0035_origen_clientes.sql
-- (create or replace function public.origen_clasificar + su comment) y después:
--   delete from supabase_migrations.schema_migrations where version = '0041';
-- Los eventos ya clasificados como «ChatGPT u otra IA» quedarían con ese canal;
-- para volverlos atrás: mostrar primero el select y esperar el ok.
--   select id, ref, canal, ubicacion from public.origen_eventos where canal = 'ChatGPT u otra IA';
