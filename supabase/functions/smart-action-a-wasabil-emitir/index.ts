// Supabase Edge Function: wasabil-emitir
// Puente entre Finanzas (Firebase) y Wasabil. No guarda nada, solo reenvía y espera la respuesta del SII.

const WASABIL_BASE = "https://api.wasabil.com/api";
const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

function sanitizeFilename(name: string): string {
  return name.replace(/[\\/:*?"<>|]/g, "-").replace(/\s+/g, " ").trim();
}

// Wasabil devuelve la URL del PDF/XML con distinto nombre segun el endpoint:
// al crear el documento viene como document_pdf_url, pero al consultar el estado
// (que es lo que pasa siempre despues de emitir) viene como public_pdf_url / pdf_url.
function pdfUrlDe(d: any): string | undefined {
  return d?.document_pdf_url || d?.public_pdf_url || d?.pdf_url || undefined;
}
function xmlUrlDe(d: any): string | undefined {
  return d?.document_xml_url || d?.public_xml_url || d?.xml_url || undefined;
}

function limpiarRut(rutSucio: string): string {
  return String(rutSucio).replace(/[^0-9kK]/g, "").toUpperCase();
}

function rutValido(rutSucio: string): boolean {
  const rut = limpiarRut(rutSucio);
  if (rut.length < 2) return false;
  const cuerpo = rut.slice(0, -1);
  const dv = rut.slice(-1);
  if (!/^\d+$/.test(cuerpo)) return false;
  let suma = 0, multiplo = 2;
  for (let i = cuerpo.length - 1; i >= 0; i--) {
    suma += parseInt(cuerpo[i], 10) * multiplo;
    multiplo = multiplo < 7 ? multiplo + 1 : 2;
  }
  const resto = 11 - (suma % 11);
  const dvEsperado = resto === 11 ? "0" : resto === 10 ? "K" : String(resto);
  return dv === dvEsperado;
}

function formatearRut(rutSucio: string): string {
  const rut = limpiarRut(rutSucio);
  return rut.slice(0, -1) + "-" + rut.slice(-1);
}

async function subirADrive(pdfUrl: string, token: string, filename: string): Promise<any> {
  try {
    const driveUrl = Deno.env.get("DRIVE_UPLOAD_URL");
    const driveSecret = Deno.env.get("DRIVE_UPLOAD_SECRET");
    if (!driveUrl || !driveSecret) {
      console.error("Drive: faltan DRIVE_UPLOAD_URL o DRIVE_UPLOAD_SECRET");
      return { success: false, error: "Drive no configurado" };
    }

    console.log("Drive: descargando PDF de", pdfUrl);
    const pdfRes = await fetch(pdfUrl, { headers: { Authorization: `Bearer ${token}` } });
    if (!pdfRes.ok) {
      const t = await pdfRes.text();
      console.error("Drive: fallo al descargar PDF", pdfRes.status, t.slice(0, 300));
      return { success: false, error: `No se pudo descargar el PDF (${pdfRes.status})` };
    }
    const buf = new Uint8Array(await pdfRes.arrayBuffer());
    console.log("Drive: PDF descargado, bytes =", buf.length);
    let binary = "";
    for (let i = 0; i < buf.length; i++) binary += String.fromCharCode(buf[i]);
    const pdfBase64 = btoa(binary);

    console.log("Drive: subiendo a Apps Script", driveUrl);
    const upRes = await fetch(driveUrl, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ secret: driveSecret, filename: sanitizeFilename(filename) + ".pdf", pdfBase64 }),
    });
    const text = await upRes.text();
    console.log("Drive: respuesta de Apps Script", upRes.status, text.slice(0, 300));
    try {
      return JSON.parse(text);
    } catch {
      return { success: false, error: "Respuesta inválida de Drive: " + text.slice(0, 200) };
    }
  } catch (err) {
    console.error("Drive: excepción no controlada", String(err));
    return { success: false, error: "Excepción en subida a Drive: " + String(err) };
  }
}

// CAMBIO 28-08: el folio va SIEMPRE en el nombre del archivo.
// Sin él, el segundo documento de un mismo pedido (abono y saldo, o una
// factura re-emitida) repetía el nombre, y la rama de "archivo ya existe"
// del Apps Script escribe como TEXTO: el PDF llegaba corrupto a Drive
// (los "en blanco" del 13 al 28 de agosto). Con folio, cada documento
// tiene nombre propio y esa rama no se ejecuta nunca.
function nombreArchivo(base: string, detalle: unknown, folio: unknown): string {
  const conDetalle = detalle ? `${base} - ${detalle}` : base;
  return folio ? `${conDetalle} - Folio ${folio}` : conDetalle;
}

async function pollStatus(uuid: string, token: string, maxTries = 8): Promise<any> {
  for (let i = 0; i < maxTries; i++) {
    const res = await fetch(`${WASABIL_BASE}/documents/${uuid}/status`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    const json = await res.json();
    const statusId = json?.data?.status_id;
    if (statusId === 3 || statusId === 4) return json;
    if (i < maxTries - 1) await new Promise((r) => setTimeout(r, 2000));
  }
  return null;
}

// ── Quién puede llamar ──────────────────────────────────────────────
// «Verify JWT» APAGADO desde el 01-12-2026 (el secreto JWT antiguo se revocó y
// ese ajuste solo entiende el antiguo): esta comprobación es la ÚNICA puerta.
// Solo un admin con sesión iniciada. La llave pública no identifica a nadie, así que no alcanza para ninguna
// rama. Se le pregunta a la base con es_admin() y el token del usuario. Hasta el
// 02-01-2027 se miraba si podía leer gestion_finanzas, pero el vendedor también
// la lee. Ante cualquier duda (sin token, la base no contesta) responde false.
// Llave pública para el header `apikey`: la nueva (sb_publishable_, P069, 17-11-2026)
// si Supabase la inyecta; la antigua de formato JWT solo mientras siga encendida.
function llavePublica(): string {
  try {
    const k = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}");
    if (typeof k.default === "string" && k.default) return k.default;
  } catch { /* sigue con la antigua */ }
  return Deno.env.get("SUPABASE_ANON_KEY") ?? "";
}

async function esAdmin(req: Request): Promise<boolean> {
  const auth = req.headers.get("Authorization") || "";
  const url = Deno.env.get("SUPABASE_URL");
  const anon = llavePublica();
  if (!auth.startsWith("Bearer ") || !url || !anon) return false;
  try {
    const r = await fetch(`${url}/rest/v1/rpc/es_admin`, {
      method: "POST",
      headers: { apikey: anon, Authorization: auth, "Content-Type": "application/json" },
      body: "{}",
    });
    if (!r.ok) return false;
    return (await r.json()) === true;
  } catch {
    return false;
  }
}

// ── Boletas de Shopify ──────────────────────────────────────────────
// Shopify emite la boleta solo (integración de Wasabil) y guarda el número de
// orden en invoice_reference. Acá se buscan para pegarlas a la venta en la app.
//
// Listar es POST /documents/query con los filtros en el cuerpo (GET /documents
// responde 405). Ver app.wasabil.com/api-docs/documents.
async function listarDocumentos(token: string, filtros: Record<string, unknown>) {
  const res = await fetch(`${WASABIL_BASE}/documents/query`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, Accept: "application/json", "Content-Type": "application/json" },
    body: JSON.stringify({ siiDocumentTypeCodes: ["39"], ...filtros }),
  });
  const text = await res.text();
  let j: any;
  try {
    j = JSON.parse(text);
  } catch {
    return { ok: false, status: res.status, items: [] as any[], error: text.slice(0, 200) };
  }
  const items = j?.data?.list?.items || j?.data?.items || (Array.isArray(j?.data) ? j.data : []);
  return { ok: res.ok, status: res.status, items: (items || []) as any[], error: res.ok ? null : (j?.message || j?.error || null) };
}

function resumenDoc(d: any) {
  return {
    folio: d?.folio != null ? String(d.folio) : null,
    uuid: d?.uuid || null,
    fecha: d?.document_date || null,
    monto: Math.round(Number(d?.current_ntotal ?? d?.sent_ntotal ?? 0)),
    ref: d?.invoice_reference != null ? String(d.invoice_reference) : null,
    receptor: d?.receiver_name || null,
    email: d?.receiver_email || null,
    origen: d?.origin_platform || null,
    pago: d?.custom?.payment_gateway || null,
    pdf: pdfUrlDe(d) || null,
  };
}

const esBoletaEmitida = (d: any) => Number(d?.sii_document_type_id) === 39 && Number(d?.status_id) === 3;
const esDeShopify = (d: any) => String(d?.origin_platform || "").toLowerCase() === "shopify";
const normNombre = (s: unknown) =>
  String(s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/\s+/g, " ").trim();

async function buscarBoletasWeb(body: any, token: string) {
  const pedidos: any[] = Array.isArray(body?.items) ? body.items.slice(0, 30) : [];
  const resultados: any[] = [];
  let error: string | null = null;

  for (const p of pedidos) {
    const orden = String(p?.orden || "").replace(/[^0-9]/g, "");
    let match: any = null, via = "";

    // 1) Por número de orden de Shopify.
    if (orden) {
      const r = await listarDocumentos(token, { search: `ref:${orden}`, perPage: 20 });
      if (!r.ok && !error) error = `Wasabil ${r.status}: ${r.error || ""}`;
      match = r.items.find((d) => esBoletaEmitida(d) && String(d.invoice_reference) === orden);
      if (match) via = "orden";
    }
    // 2) Hay ventas donde se anotó el folio de la boleta en vez de la orden.
    if (!match && orden) {
      const r = await listarDocumentos(token, { search: `folio:${orden}`, perPage: 20 });
      match = r.items.find((d) => esBoletaEmitida(d) && esDeShopify(d) && String(d.folio) === orden);
      if (match) via = "folio";
    }
    // 3) Por nombre: solo si hay UNA boleta de Shopify a ese nombre, para no adivinar.
    if (!match && p?.nombre) {
      const r = await listarDocumentos(token, { search: `receptor:"${String(p.nombre).replace(/"/g, "")}"`, perPage: 20 });
      const nom = normNombre(p.nombre);
      const cand = r.items.filter((d) => esBoletaEmitida(d) && esDeShopify(d) && normNombre(d.receiver_name) === nom);
      if (cand.length === 1) { match = cand[0]; via = "nombre"; }
    }
    resultados.push({ num: String(p?.num || ""), via, boleta: match ? resumenDoc(match) : null });
  }

  // Boletas recientes de Shopify, para que la app avise las que no calzan con
  // ninguna venta web (p. ej. una orden creada solo para sacar el envío).
  let recientes: any[] = [];
  if (body?.recientes) {
    const r = await listarDocumentos(token, { perPage: 100, sortBy: "lastCreated" });
    if (!r.ok && !error) error = `Wasabil ${r.status}: ${r.error || ""}`;
    const dias = Math.min(Number(body.recientes) || 30, 120);
    const desde = new Date(Date.now() - dias * 86400000).toISOString().slice(0, 10);
    recientes = r.items
      .filter((d) => esBoletaEmitida(d) && esDeShopify(d) && String(d.document_date || "") >= desde)
      .map(resumenDoc);
  }

  return { success: !error, error, resultados, recientes };
}

// ── Documento de un pedido que quedó sin uuid ───────────────────────
// Solo lectura. La factura lleva el pedido en invoice_reference; la boleta no, y
// se reconoce por el monto. Se devuelven todos los candidatos salvo los que
// Wasabil dio por fallidos. Si no se puede estar seguro de haber mirado todo, es
// un error y no "no existe": con ese "no existe" la app libera el pedido.
async function buscarDocPedido(body: any, token: string) {
  const num = String(body?.numStr || "");
  const desde = String(body?.desde || "");
  const monto = Math.round(Number(body?.monto) || 0);
  const tipo = body?.tipo === "FACTURA" ? 33 : 39;
  if (!num || !/^\d{4}-\d{2}-\d{2}$/.test(desde)) return { success: false, error: "Faltan numStr o desde" };
  if (tipo === 39 && monto <= 0) return { success: false, error: "Falta el monto de la boleta" };
  const r = await listarDocumentos(token, { siiDocumentTypeCodes: [String(tipo)], perPage: 100, sortBy: "lastCreated" });
  if (!r.ok) return { success: false, error: `Wasabil ${r.status}: ${r.error || ""}` };
  const delTipo = r.items.filter((d) => Number(d?.sii_document_type_id) === tipo && !d?.received);
  if (!delTipo.length) return { success: false, error: "Wasabil no devolvió documentos" };
  const masVieja = delTipo.map((d) => String(d.document_date || "")).sort()[0];
  if (r.items.length >= 100 && masVieja >= desde) return { success: false, error: "hay demasiados documentos desde esa fecha" };
  const docs = delTipo
    .filter((d) => String(d.document_date || "") >= desde && Number(d.status_id) !== 4)
    .filter((d) => tipo === 33
      ? String(d.invoice_reference ?? "") === num
      : Math.abs(Number(d.sent_ntotal ?? d.current_ntotal ?? 0) - monto) <= 2)
    .map((d) => ({ ...resumenDoc(d), status_id: d.status_id }));
  return { success: true, docs };
}

Deno.serve(async (req) => {
  try {
    return await handleRequest(req);
  } catch (err) {
    console.error("Excepción no controlada en el handler:", String(err));
    return jsonResponse({ success: false, error: "Excepción no controlada: " + String(err) }, 500);
  }
});

async function handleRequest(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS_HEADERS });
  if (req.method !== "POST") return jsonResponse({ success: false, error: "Método no permitido" }, 405);

  const token = Deno.env.get("WASABIL_API_TOKEN");
  if (!token) return jsonResponse({ success: false, error: "Falta WASABIL_API_TOKEN en los secretos" }, 500);

  let body: any;
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ success: false, error: "Body inválido" }, 400);
  }

  // ── Puerta de entrada: todas las ramas ──────────────────────────────
  // Crear manda un documento real al SII; `check` y `buscar_web` devuelven
  // folios y PDFs de clientes. Nada de eso es para quien no sea admin.
  //
  // Va ANTES de cualquier llamada a Wasabil y la app cuenta con eso: lee un
  // 403 como "no se creó nada" y suelta el candado. No mover esta
  // comprobación más abajo ni devolver 403 después de crear.
  if (!(await esAdmin(req))) {
    const rechazo: Record<string, unknown> = { success: false, error: "Requiere sesión de administrador" };
    // Una pestaña que quedó abierta con la app vieja lee cualquier rechazo de
    // `check` como "el documento falló" y lo saca de Procesando. Con
    // status_id 2 lo lee como "sigue en cola" y no toca nada hasta recargar.
    if (body?.action === "check") rechazo.status_id = 2;
    return jsonResponse(rechazo, 403);
  }

  const {
    numStr, docType, total, producto, detalle,
    nombre, apellido, email, rut, razon_social, giro, direccion, comuna, ciudad,
    idempotency_key,
  } = body || {};

  if (body?.action === "check") {
    if (!body.uuid) return jsonResponse({ success: false, error: "Falta uuid" }, 400);
    const nombreCompletoCheck = (razon_social || `${nombre || ""} ${apellido || ""}`).trim();
    const checked = await pollStatus(body.uuid, token, 1);
    const dc = checked?.data;
    if (!dc) return jsonResponse({ success: false, status_id: 2, uuid: body.uuid, error: "Sigue Procesando" });
    let driveCheck: any = null;
    const pdfCheck = pdfUrlDe(dc);
    if (dc.status_id === 3 && pdfCheck) {
      const baseCheck = docType === "FACTURA" && razon_social
        ? `${numStr}. ${nombreCompletoCheck}. ${razon_social}`
        : `${numStr}. ${nombreCompletoCheck}`;
      // CAMBIO 28-08: folio en el nombre (antes: solo base + detalle)
      const filenameCheck = nombreArchivo(baseCheck, detalle, dc.folio);
      driveCheck = await subirADrive(pdfCheck, token, filenameCheck);
    }
    return jsonResponse({
      success: dc.status_id === 3,
      status_id: dc.status_id,
      uuid: dc.uuid,
      folio: dc.folio,
      document_pdf_url: pdfCheck,
      document_xml_url: xmlUrlDe(dc),
      display_error: dc.display_error,
      drive: driveCheck,
    });
  }

  // Búsqueda de boletas que emitió Shopify por su cuenta. Solo lectura: esta
  // rama termina siempre en un return y nunca llega a la creación de abajo.
  if (body?.action === "buscar_web") {
    return jsonResponse(await buscarBoletasWeb(body, token));
  }

  // Busca el documento de un pedido sin uuid. Solo lectura, igual que la anterior.
  if (body?.action === "buscar_pedido") {
    return jsonResponse(await buscarDocPedido(body, token));
  }

  // Una acción que esta función no conoce no puede terminar creando un documento.
  if (body?.action) return jsonResponse({ success: false, error: "Acción desconocida" }, 400);

  if (!numStr) return jsonResponse({ success: false, error: "Falta numStr (número de pedido)" }, 400);
  if (!total || Number(total) <= 0) return jsonResponse({ success: false, error: "Falta total o es 0" }, 400);
  if (docType !== "BOLETA" && docType !== "FACTURA") {
    return jsonResponse({ success: false, error: "docType debe ser BOLETA o FACTURA" }, 400);
  }

  const nombreCompleto = (razon_social || `${nombre || ""} ${apellido || ""}`).trim();
  const itemName = String(producto || "Producto").slice(0, 80);

  if ((docType === "FACTURA" || rut) && !rutValido(rut || "")) {
    return jsonResponse({ success: false, error: `El RUT "${rut}" no es válido (revisá el dígito verificador)` }, 400);
  }
  const rutFormateado = rut ? formatearRut(rut) : undefined;

  // Clave de idempotencia (03-12-2026). La app manda `pedido-documento-idDelCandado`:
  // lleva el id del candado porque en Wasabil una clave queda atada a UN documento
  // para siempre, y una reemisión tras nota de crédito tiene candado nuevo. Wasabil
  // la recibe en el body; repetir la misma clave devuelve el mismo documento en vez
  // de crear otro. Si viene mal formada se rechaza ANTES de llamar (400: no se creó
  // nada) en vez de emitir sin protección.
  let claveIdem: string | undefined;
  if (idempotency_key !== undefined && idempotency_key !== null && idempotency_key !== "") {
    claveIdem = String(idempotency_key);
    if (claveIdem.length > 191 || claveIdem.startsWith("#wasabil:")) {
      return jsonResponse({ success: false, error: "idempotency_key inválida (máx. 191 caracteres, sin el prefijo #wasabil:)" }, 400);
    }
  }

  let wasabilBody: Record<string, unknown>;

  if (docType === "FACTURA") {
    const faltantes = ["giro", "direccion", "comuna", "ciudad"].filter((k) => !body[k]);
    if (!nombreCompleto) faltantes.push("razon_social o nombre");
    if (faltantes.length) {
      return jsonResponse({ success: false, error: `Faltan datos para factura: ${faltantes.join(", ")}` }, 400);
    }
    wasabilBody = {
      sii_document_type_id: 33,
      issue: true,
      currency_symbol: "CLP",
      payment_method: "contado",
      price_includes_iva: true,
      receiver_rut: rutFormateado,
      receiver_name: nombreCompleto,
      receiver_address: direccion,
      receiver_comuna: comuna,
      receiver_city: ciudad,
      receiver_giro: giro,
      receiver_email: email || undefined,
      invoice_reference: String(numStr),
      details: [{ name: itemName, description: detalle || undefined, price: Number(total), quantity: 1 }],
    };
  } else {
    wasabilBody = {
      sii_document_type_id: 39,
      issue: true,
      currency_symbol: "CLP",
      price_includes_iva: true,
      receiver_input: rutFormateado ? "rut" : "none",
      receiver_rut: rutFormateado,
      receiver_name: nombreCompleto || undefined,
      receiver_email: email || undefined,
      details: [{ name: itemName, description: detalle || undefined, price: Number(total), quantity: 1 }],
    };
  }

  if (claveIdem) wasabilBody.idempotency_key = claveIdem;

  // Sin nombre, RUT ni correo: los registros quedan guardados (02-01-2027).
  console.log("Wasabil: creando documento", "tipo", (wasabilBody as any).sii_document_type_id, "clave", claveIdem || "sin clave");
  const createRes = await fetch(`${WASABIL_BASE}/documents`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify(wasabilBody),
  });
  const createText = await createRes.text();
  console.log("Wasabil: respuesta creación", createRes.status, "largo", createText.length);

  // Respuestas que NO dicen «no se creó nada»: 409 (otra llamada con la misma clave
  // está creando el documento) y 5xx de Wasabil (pudo crearse antes de caerse). Se
  // devuelven como 503 para que la app deje el candado puesto, igual que un corte
  // de red. Antes salían como 400 y la app soltaba el candado.
  if (createRes.status === 409 || createRes.status >= 500) {
    return jsonResponse({
      success: false,
      error: `Wasabil respondió ${createRes.status}: el documento puede existir. No volver a emitir; revisar con «Verificar estado».`,
    }, 503);
  }

  let createJson: any;
  try {
    createJson = JSON.parse(createText);
  } catch {
    // Sin JSON no se sabe qué pasó: mismo trato que una caída (candado puesto).
    return jsonResponse({ success: false, error: "Wasabil devolvió una respuesta inválida: " + createText.slice(0, 200) }, 502);
  }

  if (!createRes.ok || !createJson?.success) {
    const detalleValidacion = createJson?.validation
      ? Object.entries(createJson.validation).map(([campo, msg]) => `${campo}: ${msg}`).join(" | ")
      : null;
    console.warn("Wasabil: rechazada, campos", createJson?.validation ? Object.keys(createJson.validation).join(",") : "sin detalle");
    return jsonResponse({ success: false, error: detalleValidacion || createJson?.error || createJson?.message || "Wasabil rechazó la solicitud", raw: createJson }, 400);
  }

  const uuid = createJson.data.uuid;
  console.log("Wasabil: documento creado", uuid);
  let finalJson = createJson;
  if (createJson.data.status_id === 2) {
    const polled = await pollStatus(uuid, token);
    if (polled) finalJson = polled;
  }

  const d = finalJson.data;
  let drive: any = null;
  const pdfUrl = pdfUrlDe(d);
  if (d.status_id === 3 && pdfUrl) {
    const baseFilename = docType === "FACTURA" && razon_social
      ? `${numStr}. ${nombreCompleto}. ${razon_social}`
      : `${numStr}. ${nombreCompleto}`;
    // CAMBIO 28-08: folio en el nombre (antes: solo base + detalle)
    const filename = nombreArchivo(baseFilename, detalle, d.folio);
    drive = await subirADrive(pdfUrl, token, filename);
  }

  return jsonResponse({
    success: d.status_id === 3,
    status_id: d.status_id,
    uuid: d.uuid,
    folio: d.folio,
    document_pdf_url: pdfUrl,
    document_xml_url: xmlUrlDe(d),
    display_error: d.display_error,
    drive,
  });
}
