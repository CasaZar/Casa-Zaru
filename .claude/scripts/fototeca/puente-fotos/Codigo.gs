/**
 * Puente de fotos de la Fototeca (16-12-2026).
 *
 * La página cotizador.casazaru.cl/fotos.html necesita las fotos en buena calidad para mandarlas por
 * WhatsApp, pero Drive no deja que otra página baje los archivos. Este puente corre como hola@ (que es
 * dueña de los originales) y entrega la foto, pero solo si:
 *   1. quien la pide tiene una sesión del Cotizador con permiso para leer el bucket «fototeca»
 *      (se comprueba pidiéndole a Supabase, con SU sesión, un link firmado de datos.json), y
 *   2. el archivo de Drive está en el índice publicado de la Fototeca (datos.json / datos-2.json).
 *      Así el puente no abre nada más del Drive de hola@ (por ejemplo «_Privado - no compartir»).
 *
 * No guarda nada ni escribe en ninguna parte. No tiene secretos: la llave de Supabase es la pública.
 * Instalación y prueba: LEEME.md de esta carpeta.
 */

var SB_URL = 'https://cmxqorsyxoltrakxawro.supabase.co';
var SB_KEY = 'sb_publishable_Z4Bu9BnRkjiKmuCUzUGz0Q_hwxOc-Go';
var BUCKET = 'fototeca';
var INDICES = ['datos.json', 'datos-2.json'];
var MAX_VIDEO = 16 * 1024 * 1024;   // más que esto no cabe bien en una respuesta del puente
var LADO_MAX = 2048;

function doGet() {
  return salida({ ok: true, puente: 'fototeca', version: 1 });
}

function doPost(e) {
  try {
    var p = JSON.parse((e && e.postData && e.postData.contents) || '{}');
    var token = String(p.t || '');
    var id = String(p.id || '');
    var lado = Math.max(400, Math.min(LADO_MAX, Number(p.lado) || 1600));
    if (!token || !/^[A-Za-z0-9_-]{20,80}$/.test(id)) return salida({ ok: false, error: 'pedido incompleto' });
    if (!sesionValida(token)) return salida({ ok: false, error: 'sin acceso', codigo: 401 });
    if (!enIndice(id, token)) return salida({ ok: false, error: 'esa pieza no está en la Fototeca', codigo: 403 });
    return salida(archivo(id, lado));
  } catch (err) {
    return salida({ ok: false, error: String(err && err.message || err) });
  }
}

function salida(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}

function huella(s) {
  return Utilities.base64EncodeWebSafe(Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, s));
}

/* La sesión vale si Supabase le firma datos.json con ella: eso solo pasa si RLS del bucket la deja leer. */
function firmar(token, nombre) {
  var r = UrlFetchApp.fetch(SB_URL + '/storage/v1/object/sign/' + BUCKET + '/' + nombre, {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    headers: { apikey: SB_KEY, Authorization: 'Bearer ' + token },
    payload: JSON.stringify({ expiresIn: 300 })
  });
  if (r.getResponseCode() !== 200) return null;
  var j = JSON.parse(r.getContentText());
  var u = j.signedURL || j.signedUrl;
  return u ? SB_URL + '/storage/v1' + u : null;
}

function sesionValida(token) {
  var c = CacheService.getScriptCache(), k = 'ses:' + huella(token);
  if (c.get(k)) return true;
  if (!firmar(token, INDICES[0])) return false;
  c.put(k, '1', 600);   // 10 minutos
  return true;
}

/* Lista de ids de Drive publicados, guardada en trozos (la caché acepta hasta 100 KB por clave).
   Dura 6 horas; si piden una pieza que no está y la lista tiene más de 10 minutos, se rehace. */
function enIndice(id, token) {
  var c = CacheService.getScriptCache();
  var lista = leerLista(c);
  if (lista && lista.ids.indexOf('|' + id + '|') !== -1) return true;
  if (lista && Date.now() - lista.t < 10 * 60 * 1000) return false;
  var ids = {};
  INDICES.forEach(function (n) {
    var u = firmar(token, n); if (!u) return;
    var r = UrlFetchApp.fetch(u, { muteHttpExceptions: true });
    if (r.getResponseCode() !== 200) return;
    var re = /"drive"\s*:\s*"([A-Za-z0-9_-]+)"/g, m, tx = r.getContentText();
    while ((m = re.exec(tx))) ids[m[1]] = 1;
  });
  var texto = '|' + Object.keys(ids).join('|') + '|';
  if (Object.keys(ids).length) guardarLista(c, texto);
  return texto.indexOf('|' + id + '|') !== -1;
}
function leerLista(c) {
  var cab = c.get('ids:cab'); if (!cab) return null;
  cab = JSON.parse(cab);
  var claves = []; for (var i = 0; i < cab.n; i++) claves.push('ids:' + i);
  var partes = c.getAll(claves), s = '';
  for (var j = 0; j < cab.n; j++) { if (partes['ids:' + j] == null) return null; s += partes['ids:' + j]; }
  return { t: cab.t, ids: s };
}
function guardarLista(c, texto) {
  var o = {}, n = 0, TROZO = 90000;
  for (var i = 0; i < texto.length; i += TROZO) o['ids:' + (n++)] = texto.slice(i, i + TROZO);
  o['ids:cab'] = JSON.stringify({ n: n, t: Date.now() });
  c.putAll(o, 6 * 3600);
}

/* Foto: la imagen que arma Drive al lado pedido (sirve también para HEIC: sale en JPEG).
   Video: el original, si no pesa demasiado. */
function archivo(id, lado) {
  var oauth = { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() };
  var meta = UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/files/' + id +
    '?fields=name,mimeType,size,thumbnailLink&supportsAllDrives=true', { headers: oauth, muteHttpExceptions: true });
  if (meta.getResponseCode() !== 200) return { ok: false, error: 'Drive no encontró el archivo', codigo: 404 };
  var m = JSON.parse(meta.getContentText());
  var tam = Number(m.size || 0), nombre = m.name || id, r;
  if (/^video\//.test(m.mimeType)) {
    if (tam > MAX_VIDEO) return { ok: false, error: 'el video pesa ' + Math.round(tam / 1048576) + ' MB: mándalo desde Drive', codigo: 413 };
    r = UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/files/' + id + '?alt=media&supportsAllDrives=true', { headers: oauth, muteHttpExceptions: true });
  } else if (m.thumbnailLink) {
    r = UrlFetchApp.fetch(m.thumbnailLink.replace(/=s\d+(-[a-z0-9-]+)?$/i, '') + '=s' + lado, { headers: oauth, muteHttpExceptions: true });
  } else if (/^image\/(jpeg|png|webp)$/.test(m.mimeType) && tam < 12 * 1048576) {
    r = UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/files/' + id + '?alt=media&supportsAllDrives=true', { headers: oauth, muteHttpExceptions: true });
  } else {
    return { ok: false, error: 'Drive todavía no tiene vista de esta foto', codigo: 404 };
  }
  if (r.getResponseCode() !== 200) return { ok: false, error: 'Drive respondió ' + r.getResponseCode(), codigo: 502 };
  var blob = r.getBlob();
  var mime = (blob.getContentType() || m.mimeType || 'image/jpeg').split(';')[0];
  return { ok: true, nombre: nombre, mime: mime, b64: Utilities.base64Encode(blob.getBytes()) };
}

/* Para probar desde el editor: corre esto una vez y autoriza. Debe decir «Drive OK». */
function probarDrive() {
  var r = UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/about?fields=user', {
    headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() }, muteHttpExceptions: true });
  Logger.log(r.getResponseCode() === 200 ? 'Drive OK: ' + r.getContentText() : 'Falla: ' + r.getContentText());
}
