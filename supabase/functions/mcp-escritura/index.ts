// mcp-escritura — MCP de escritura ACOTADA para Claude Code — vive en Gestión (padnttpgzuotxeipjrry).
//
// Reemplaza el «preparo un SQL y lo pegas en el SQL Editor» para cosas chicas y frecuentes.
// Esta función NO tiene reglas de negocio ni escribe SQL: solo traduce cada herramienta MCP
// a UNA llamada /rest/v1/rpc/claude_* (migraciones Gestión 0040 y Cotizador 0023), que son
// las que validan, frenan la concurrencia, guardan la versión anterior y dejan historial.
//
// Transporte: MCP «Streamable HTTP» sin estado, respuestas JSON (initialize, tools/list,
// tools/call, ping). Una sola URL: POST /functions/v1/mcp-escritura
//
// Puerta: encabezado  Authorization: Bearer <MCP_SECRETO>  (comparación en tiempo constante).
// «Verify JWT» APAGADO: Claude Code no tiene sesión de Supabase; la puerta es el secreto propio.
//
// Identidad hacia la base: inicia sesión como el usuario dedicado mcp@casazaru.cl (uno por
// proyecto) con la llave PÚBLICA, y llama la RPC con el JWT de ese usuario. Nunca usa la llave
// de servicio. Ese usuario no está en gestion_usuarios: para RLS es un desconocido y solo
// puede ejecutar las funciones claude_*.
//
// Si MCP_SECRETO se filtrara, lo peor posible es marcar casillas, mover fechas de envío,
// tocar post venta o marcar pendientes de WhatsApp — todo con versión previa y deshacible.
// Nada de plata, SII, borrar ni SQL libre.
//
// Despliegue: panel de Gestión → Edge Functions → Via Editor, nombre `mcp-escritura`,
// «Verify JWT» APAGADO. El repo manda: si se edita en el panel, copiarlo de vuelta acá.
//
// Secretos (los carga el administrador; NUNCA van al repo):
//   MCP_SECRETO              texto largo al azar (≥ 40). La copia del PC vive en la variable de
//                            entorno de usuario ZARU_MCP_SECRETO (la lee .mcp.json).
//   MCP_CLAVE_GESTION        contraseña de mcp@casazaru.cl en Auth de Gestión.
//   MCP_CLAVE_COTIZADOR      contraseña de mcp@casazaru.cl en Auth del Cotizador.
//   COTIZADOR_LLAVE_PUBLICA  llave pública (sb_publishable_…) del Cotizador.
// SUPABASE_URL y la llave pública de Gestión los inyecta Supabase.

const CORREO_MCP = 'mcp@casazaru.cl';
const COTIZADOR_URL = 'https://cmxqorsyxoltrakxawro.supabase.co';
const MAX_BYTES = 100000;
const VERSIONES = ['2025-06-18', '2025-03-26', '2024-11-05'];

// ── Utilidades ──────────────────────────────────────────────────────────────
function iguales(a: string, b: string) {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

function llavePublicaGestion(): string {
  try {
    const k = JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS') ?? '{}');
    if (typeof k.default === 'string' && k.default) return k.default;
  } catch (_e) { /* sigue */ }
  return Deno.env.get('SUPABASE_ANON_KEY') ?? '';
}

type Proyecto = 'gestion' | 'cotizador';
function proyecto(p: Proyecto) {
  return p === 'gestion'
    ? { url: Deno.env.get('SUPABASE_URL') ?? '', llave: llavePublicaGestion(), clave: Deno.env.get('MCP_CLAVE_GESTION') ?? '' }
    : { url: COTIZADOR_URL, llave: Deno.env.get('COTIZADOR_LLAVE_PUBLICA') ?? '', clave: Deno.env.get('MCP_CLAVE_COTIZADOR') ?? '' };
}

// Sesión de mcp@ por proyecto, en memoria mientras la función esté tibia.
const sesiones: Record<string, { token: string; vence: number }> = {};
async function tokenDe(p: Proyecto): Promise<string> {
  const s = sesiones[p];
  if (s && s.vence > Date.now() + 60_000) return s.token;
  const { url, llave, clave } = proyecto(p);
  if (!url || !llave || !clave) throw new Error('Falta configurar el proyecto ' + p + ' (URL, llave pública o clave de mcp@).');
  const r = await fetch(url + '/auth/v1/token?grant_type=password', {
    method: 'POST',
    headers: { apikey: llave, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: CORREO_MCP, password: clave }),
  });
  if (!r.ok) {
    console.error('login mcp@', p, r.status, await r.text());
    throw new Error('No se pudo iniciar sesión como ' + CORREO_MCP + ' en ' + p + '.');
  }
  const j = await r.json();
  sesiones[p] = { token: j.access_token, vence: Date.now() + (Number(j.expires_in) || 3600) * 1000 };
  return j.access_token;
}

async function rpc(p: Proyecto, fn: string, args: Record<string, unknown>) {
  const { url, llave } = proyecto(p);
  const token = await tokenDe(p);
  const r = await fetch(url + '/rest/v1/rpc/' + fn, {
    method: 'POST',
    headers: { apikey: llave, Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
    body: JSON.stringify(args),
  });
  const texto = await r.text();
  let cuerpo: unknown = texto;
  try { cuerpo = JSON.parse(texto); } catch { /* texto plano */ }
  if (!r.ok) {
    const msg = (cuerpo && typeof cuerpo === 'object' && 'message' in cuerpo) ? String((cuerpo as { message: unknown }).message) : texto;
    return { error: true, mensaje: msg };
  }
  return { error: false, cuerpo };
}

// ── Herramientas ────────────────────────────────────────────────────────────
// Cada una: esquema para Claude + cómo se arma la llamada a la RPC.
type Herr = {
  descripcion: string;
  esquema: Record<string, unknown>;
  proyecto: Proyecto;
  fn: string;
  args: (a: Record<string, unknown>) => Record<string, unknown>;
};
const MOTIVO = { type: 'string', description: 'Por qué se hace (queda en el historial del pedido). Ej.: «aviso visto en el chat, revisión WhatsApp 03-12».' };
const CASILLAS = ['word', 'produccion', 'aviso_sem', 'aviso_lun', 'aviso_dia', 'cambio', 'comprobante', 'recibido', 'resena'];

const HERRAMIENTAS: Record<string, Herr> = {
  marcar_casillas: {
    descripcion: 'Marca o desmarca casillas de Seguimiento de un pedido de la Gestión (data.checks). ' +
      'p_antes es lo que leíste de esas mismas casillas antes (una que no existe cuenta como false): si cambiaron, no escribe. ' +
      'Casillas: ' + CASILLAS.join(', ') + '.',
    esquema: {
      type: 'object', additionalProperties: false, required: ['num', 'checks', 'antes', 'motivo'],
      properties: {
        num: { type: 'string', description: 'N° de pedido, ej. "1642".' },
        checks: { type: 'object', description: 'Ej. {"aviso_dia": true}', additionalProperties: { type: 'boolean' } },
        antes: { type: 'object', description: 'Valor leído de cada casilla de checks. Ej. {"aviso_dia": false}', additionalProperties: { type: 'boolean' } },
        motivo: MOTIVO,
      },
    },
    proyecto: 'gestion', fn: 'claude_marcar_casillas',
    args: (a) => ({ p_num: String(a.num), p_checks: a.checks, p_antes: a.antes, p_motivo: a.motivo }),
  },
  mover_envio: {
    descripcion: 'Fija o mueve la fecha de envío de un pedido (dia_envio + semana), como el «Reporte de envíos» de la app: ' +
      'si ya tenía fecha, reabre los avisos por fecha y deja pendiente el aviso de cambio; corrige también Producción. ' +
      'La semana se calcula sola (lunes del envío − 7) salvo que des «semana».',
    esquema: {
      type: 'object', additionalProperties: false, required: ['num', 'fecha', 'antes', 'motivo'],
      properties: {
        num: { type: 'string' },
        fecha: { type: 'string', description: 'Nueva fecha de envío, AAAA-MM-DD.' },
        antes: { type: 'string', description: 'El dia_envio que leíste ("" si no tenía).' },
        semana: { type: 'string', description: 'Opcional, como «SEMANA 07 DICIEMBRE».' },
        motivo: MOTIVO,
      },
    },
    proyecto: 'gestion', fn: 'claude_mover_envio',
    args: (a) => ({ p_num: String(a.num), p_fecha: a.fecha, p_antes: a.antes ?? '', p_motivo: a.motivo, p_semana: a.semana ?? null }),
  },
  postventa_abrir: {
    descripcion: 'Abre un caso de post venta para un pedido (se niega si ya tiene uno abierto). Cliente, celular y producto salen del pedido si no los das.',
    esquema: {
      type: 'object', additionalProperties: false, required: ['pedido_origen', 'motivo_caso', 'motivo'],
      properties: {
        pedido_origen: { type: 'string' },
        motivo_caso: { type: 'string', enum: ['danado', 'falla', 'cambio', 'otro'] },
        accion: { type: 'string', enum: ['por_definir', 'reparar', 'rehacer', 'reenviar', 'reembolsar'] },
        notas: { type: 'string' },
        cliente: { type: 'string' }, celular: { type: 'string' }, producto: { type: 'string' },
        motivo: MOTIVO,
      },
    },
    proyecto: 'gestion', fn: 'claude_postventa_abrir',
    args: (a) => ({
      p_pedido_origen: String(a.pedido_origen), p_motivo_caso: a.motivo_caso, p_accion: a.accion ?? 'por_definir',
      p_notas: a.notas ?? null, p_motivo: a.motivo, p_cliente: a.cliente ?? null, p_celular: a.celular ?? null, p_producto: a.producto ?? null,
    }),
  },
  postventa_actualizar: {
    descripcion: 'Cambia estado, acción, OF de retiro, pedido de trabajo o notas de un caso de post venta. ' +
      'antes = valor leído de cada campo que cambias (null si estaba vacío). Estados: abierto, retiro, taller, reenviado, cerrado.',
    esquema: {
      type: 'object', additionalProperties: false, required: ['id', 'cambios', 'antes', 'motivo'],
      properties: {
        id: { type: 'integer' },
        cambios: { type: 'object', description: 'Solo estado, accion, of_retiro, pedido_trabajo, notas.' },
        antes: { type: 'object' },
        motivo: MOTIVO,
      },
    },
    proyecto: 'gestion', fn: 'claude_postventa_actualizar',
    args: (a) => ({ p_id: a.id, p_cambios: a.cambios, p_antes: a.antes, p_motivo: a.motivo }),
  },
  deshacer: {
    descripcion: 'Deshace una escritura de este MCP en la Gestión por su log_id (de menos de 7 días), solo si nadie tocó esas filas después. Todo o nada.',
    esquema: {
      type: 'object', additionalProperties: false, required: ['log_id', 'motivo'],
      properties: { log_id: { type: 'integer' }, motivo: MOTIVO },
    },
    proyecto: 'gestion', fn: 'claude_deshacer',
    args: (a) => ({ p_log_id: a.log_id, p_motivo: a.motivo }),
  },
  pendiente_marcar: {
    descripcion: 'Cotizador: marca un pendiente de WhatsApp (whatsapp_pendientes) como respondido, no_corresponde o cerrado, ' +
      'o lo reabre con «pendiente» (así se deshace). antes = el estado que leíste.',
    esquema: {
      type: 'object', additionalProperties: false, required: ['id', 'estado', 'antes', 'motivo'],
      properties: {
        id: { type: 'string', description: 'uuid del pendiente.' },
        estado: { type: 'string', enum: ['pendiente', 'respondido', 'no_corresponde', 'cerrado'] },
        antes: { type: 'string' },
        motivo: MOTIVO,
      },
    },
    proyecto: 'cotizador', fn: 'claude_pendiente_marcar',
    args: (a) => ({ p_id: a.id, p_estado: a.estado, p_antes: a.antes, p_motivo: a.motivo }),
  },
};
const CON_PRUEBA = ['marcar_casillas', 'mover_envio', 'postventa_abrir', 'postventa_actualizar', 'pendiente_marcar'];

function listaHerramientas() {
  const lista = Object.entries(HERRAMIENTAS).map(([nombre, h]) => ({
    name: nombre, description: h.descripcion, inputSchema: h.esquema,
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true },
  }));
  lista.push({
    name: 'vista_previa',
    description: 'NO escribe nada. Valida una escritura y devuelve lo que haría (mismas reglas que la real). ' +
      'Herramientas: ' + CON_PRUEBA.join(', ') + '. Úsala antes de escribir para mostrarle al usuario el resumen.',
    inputSchema: {
      type: 'object', additionalProperties: false, required: ['herramienta', 'argumentos'],
      properties: { herramienta: { type: 'string', enum: CON_PRUEBA }, argumentos: { type: 'object' } },
    } as Record<string, unknown>,
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  });
  return lista;
}

async function llamar(nombre: string, a: Record<string, unknown>) {
  let probar = false;
  if (nombre === 'vista_previa') {
    probar = true;
    nombre = String(a.herramienta || '');
    a = (a.argumentos && typeof a.argumentos === 'object') ? a.argumentos as Record<string, unknown> : {};
    if (!CON_PRUEBA.includes(nombre)) return { isError: true, content: [{ type: 'text', text: 'vista_previa no sirve para ' + nombre + '.' }] };
  }
  const h = HERRAMIENTAS[nombre];
  if (!h) return { isError: true, content: [{ type: 'text', text: 'Herramienta desconocida: ' + nombre }] };
  const args = h.args(a);
  if (probar) args.p_probar = true;
  try {
    const r = await rpc(h.proyecto, h.fn, args);
    if (r.error) return { isError: true, content: [{ type: 'text', text: 'No se escribió nada: ' + r.mensaje }] };
    return { content: [{ type: 'text', text: JSON.stringify(r.cuerpo, null, 2) }] };
  } catch (e) {
    return { isError: true, content: [{ type: 'text', text: 'No se escribió nada: ' + (e instanceof Error ? e.message : String(e)) }] };
  }
}

// ── JSON-RPC ────────────────────────────────────────────────────────────────
type Msg = { jsonrpc?: string; id?: string | number | null; method?: string; params?: Record<string, unknown> };
async function atender(m: Msg) {
  const id = m.id ?? null;
  const ok = (result: unknown) => ({ jsonrpc: '2.0', id, result });
  const err = (code: number, message: string) => ({ jsonrpc: '2.0', id, error: { code, message } });
  switch (m.method) {
    case 'initialize': {
      const pedida = String(m.params?.protocolVersion ?? '');
      return ok({
        protocolVersion: VERSIONES.includes(pedida) ? pedida : VERSIONES[0],
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: 'zaru-escritura', version: '1.0.0' },
        instructions: 'Escrituras acotadas en la Gestión y el Cotizador de Casa Zaru. Leer antes con el MCP oficial ' +
          '(solo lectura), mostrar vista_previa al usuario y escribir solo con su ok. Cada respuesta trae log_id para deshacer.',
      });
    }
    case 'ping': return ok({});
    case 'tools/list': return ok({ tools: listaHerramientas() });
    case 'tools/call': {
      const nombre = String(m.params?.name ?? '');
      const a = (m.params?.arguments && typeof m.params.arguments === 'object') ? m.params.arguments as Record<string, unknown> : {};
      return ok(await llamar(nombre, a));
    }
    default: return err(-32601, 'Método no soportado: ' + m.method);
  }
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('solo POST', { status: 405, headers: { Allow: 'POST' } });

  const esperado = (Deno.env.get('MCP_SECRETO') || '').trim();
  if (esperado.length < 40) return new Response('MCP_SECRETO sin configurar', { status: 500 });
  const dado = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '').trim();
  if (!iguales(dado, esperado)) return new Response('no autorizado', { status: 401 });

  const texto = await req.text();
  if (texto.length > MAX_BYTES) return new Response('demasiado grande', { status: 413 });
  let cuerpo: Msg | Msg[];
  try { cuerpo = JSON.parse(texto); } catch {
    return Response.json({ jsonrpc: '2.0', id: null, error: { code: -32700, message: 'JSON inválido' } }, { status: 400 });
  }

  const lote = Array.isArray(cuerpo) ? cuerpo : [cuerpo];
  const respuestas = [];
  for (const m of lote) {
    if (m.id === undefined || m.id === null) continue;   // notificación: no lleva respuesta
    respuestas.push(await atender(m));
  }
  if (!respuestas.length) return new Response(null, { status: 202 });
  return Response.json(Array.isArray(cuerpo) ? respuestas : respuestas[0]);
});
