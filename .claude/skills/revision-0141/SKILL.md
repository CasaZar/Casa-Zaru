---
name: revision-0141
description: Revisión en vivo del WhatsApp 0141 (anuncios) y de los mensajes directos de Instagram y Messenger en el Chrome del usuario — lee lo nuevo, deja como no leído lo pendiente, simula la respuesta del bot 1122, redacta el borrador con las reglas de César, cotiza con ?pro=zr&por=claude si hace falta y envía SOLO con el ok explícito del usuario, anotando cada caso en Drive. Actívala cuando el usuario pida "revisa el 0141", "revisa WhatsApp 0141 e Instagram/Messenger", "revisa la bandeja", "/revision-0141", o pegue el prompt recurrente de revisión del 0141. NO es la revisión del 5558 (esa es revision-whatsapp) ni las respuestas a comentarios públicos.
---

# Revisión del 0141 + Instagram/Messenger · Casa Zaru

Revisas en vivo los mensajes de clientes que llegan por anuncios. **Lees y redactas; no envías
nada sin el ok explícito del usuario, y cada envío lleva su propio ok.** «Manda» vale solo para
el borrador que acabas de mostrar.

## Reglas que no se negocian
- **Nunca el 5558.** Nunca los chats de WhatsApp que aparecen en Business Suite (son del 5558).
- Si en el chat ya escribió **César o Cote** (un mensaje nuestro que no sea el saludo automático
  ni algo que enviaste tú en esta sesión), no se envía nada por iniciativa propia: igual se
  redacta el borrador y se muestra; si César contesta antes, el borrador se descarta.
- Todo lo pendiente queda **como no leído** (abrir un chat lo marca leído: desmarcarlo después).
- Cliente con pedido en curso (abono, saldo, despacho, reclamo) → es de César, no se cotiza.
- Nunca guardar cotizaciones de prueba ni emitir nada al SII. No compartir el correo hola@.
- En el registro de Drive: solo nombre de pila o los **últimos 4 dígitos** del teléfono.
- Sin nada nuevo → decirlo en **una línea**.

## Estilo (resumen; el detalle está en la memoria «Estilo de mensajes a clientes»)
- Primer mensaje del chat: «Hola, te escribe César de Casa Zaru. Cómo estás?» (con nombre si
  se sabe). Si ya hay una presentación nuestra en el historial, entrar directo al tema.
- Sin ¿ ni ¡ de apertura. Párrafos separados por línea en blanco.
- Prohibido: «sale» para precios, «nativa», «al tiro», «te animas», «con gusto», «se paga aparte».
- Cubierta → preguntar el uso antes de cotizar. Mesa → interior o exterior. Nunca pedir la madera.
  Pedir siempre la comuna. Restaurante/varias unidades → cuántas.
- Con precio: una frase cálida según el proyecto → link «con el precio en cada madera» → envío en
  pesos → catálogo de maderas https://casazaru.cl/catalogo-maderas (desde el 03-12; ya no el PDF
  del cotizador). Corto: no listar
  todas las maderas. Si el cliente pregunta «cuál es el precio?» directo, dar la cifra de
  referencia (transferencia y tarjeta) y el total con envío, no mandarlo al link.
- Catálogo de mesas, cubiertas y puertas: links de Drive (memoria «Catálogos en Drive»).
- Espesores de cubierta: solo **4 cm** u **8 cm macizo** (si piden «2 pulgadas», aclarar 4 cm).
- Taller en Villarrica, despacho a todo Chile por Starken; plazo 7 a 15 días hábiles.
- Si el cliente ya dijo su comuna, no volver a preguntarla.
- En IG/Messenger no tenemos teléfono: al llegar a cotizar, pedir WhatsApp o correo.

## Navegador
Claude in Chrome (`mcp__claude-in-chrome__*`), en el **Browser 1** (el que tiene sesión de
WhatsApp). Si `tabs_context_mcp` muestra otro browser sin sesión, usar `list_connected_browsers`
+ `select_browser`. Pestañas: WhatsApp Web, Meta Business Suite y una de trabajo
(https://cotizador.casazaru.cl/mensajes.html, sesión hola@). Si falta alguna, crearla.
Usar `browser_batch` para encadenar pasos. Si un screenshot se cuelga, leer con JS/get_page_text.

## Paso 1 · WhatsApp 0141
Lista de chats (JS en la pestaña de WhatsApp):
```js
[...document.querySelectorAll('#pane-side div[role="row"]')].slice(0,8).map(r=>{const t=r.innerText.replace(/\n+/g,' | ').slice(0,110);const ic=[...r.querySelectorAll('svg title')].map(x=>x.textContent).join(',');return t+' {'+ic+'}'}).join('\n')+'\nhora '+new Date().toTimeString().slice(0,5)
```
Íconos: `ic-schedule` = solo el saludo automático; `wds-ic-read` = lo último es nuestro y leído.
Los grupos fijados (Etiquetas…, RECURSOS…) son internos: ignorarlos.

Para leer un chat: `find` («<últimos dígitos> chat row») → click en el ref → leer
```js
[...document.querySelectorAll('#main [data-pre-plain-text]')].map(e=>e.getAttribute('data-pre-plain-text')+e.innerText.slice(0,300)).join('\n')
```
Luego **marcar como no leído**: right_click en la fila → JS
```js
[...document.querySelectorAll('[role="menuitem"]')].find(e=>/Marcar como no le/.test(e.innerText)).click()
```
Si el único mensaje nuevo cabe en la vista previa de la lista, no hace falta abrir el chat.

## Paso 2 · Instagram y Messenger (Business Suite)
URLs (navegar la pestaña de Business Suite):
- `https://business.facebook.com/latest/inbox/instagram_direct?asset_id=362710543582828&business_id=362752910245258&mailbox_id=362710543582828`
- `https://business.facebook.com/latest/inbox/messenger?asset_id=362710543582828&business_id=362752910245258&mailbox_id=362710543582828`

Esperar ~5 s y leer los contadores y la lista:
```js
const t=document.body.innerText; const i=t.indexOf('Todos los mensajes'); const j=t.indexOf('Crear anuncio\n'); t.slice(i,i+130).replace(/\n/g,' | ')+'\n---\n'+t.slice(j,j+400)
```
El número junto a «WhatsApp» no cuenta (es el 5558). Un chat que dice «Facebook creó este chat
porque … comentó tu publicación» es un comentario, no un DM: no se responde por aquí.
Abrir una conversación la marca leída: si queda pendiente, «Marcar como no leído».

## Paso 3 · Simular el bot 1122 (prueba en curso)
En la pestaña mensajes.html:
```js
await llamar('simular',{nombre:'',canal:'whatsapp'|'instagram',mensajes:[{autor:'cliente'|'cesar',texto,enviado_at:ISO}]})
```
El último mensaje es del cliente. Al mostrar el resultado, cambiar los links por [LINK]. Si
`revision.necesita_humano` o `auto=false`, decir el motivo. El link del bot es de prueba
(c=SIMULADO): nunca mandarlo.

## Paso 4 · Cotizar (si hace falta)
**Antes de cotizar, mirar qué tiene ya ese número** (puede estar cotizando César en paralelo):
```sql
select numero, cliente, contacto, producto, total_bajo, user_email, registrada_por, fecha_creacion
from cotizaciones where contacto like '%<últimos 4>%' and not eliminada order by fecha_creacion desc limit 5
```
- Un cliente puede tener **varias cotizaciones** con el mismo número (otra medida, otro producto,
  una versión con corte): eso está bien y se cotiza.
- Lo que no se hace: repetir la misma cotización que César acaba de guardar (el 04-12 la CL-1226-077
  salió un minuto después de las 075/076 de César y hubo que eliminarla), ni crear un «cliente
  nuevo» con ese número escrito distinto. Usar el **mismo nombre y el mismo formato de teléfono**
  que ya tiene (`+56 9 XXXX XXXX`), para que el panel lo junte con sus otras cotizaciones.
- Si César guardó una hace minutos, no cotizar: avisar y dejarle el chat.

En https://cotizador.casazaru.cl/?pro=zr&por=claude (detalle en la memoria «Cotizaciones de
Claude»). Trampas del formulario:
- **WhatsApp:** al enfocar pone solo «+56 9 »; escribir únicamente los 8 dígitos («6787 4854»). Si se
  escribe el número completo queda «+56 9 +56 9 …». Revisar el valor por JS antes de guardar.
- **Comuna:** el formulario recuerda la de la cotización anterior y lo que escribes se pega al lado
  («La Reina · SantiaaTalca»). Seleccionar todo y borrar antes de escribir, y elegir la comuna de la
  lista de sugerencias (botón).
- Revisar todos los campos por JS (`input` con valor visible) antes de «Guardar y copiar link».

Guardar y leer el link y los totales por SQL (MCP supabase-cotizador, solo lectura):
```sql
select numero, cliente, link, total_bajo, total_alto from cotizaciones where numero like '%CL-1226-0XX%'
```
El envío: abrir el link público → «¿Cuál es el valor de envío a tu comuna?» → escribir la comuna
→ elegirla → leer «Envío Starken a domicilio». Sumar con la calculadora, nunca de cabeza.

## Paso 5 · Mostrar
Por cada mensaje nuevo: quién (últimos 4 dígitos o nombre de pila), canal, hora, qué dijo, y una
tabla **Bot 1122 | Mi borrador**, con una línea sobre en qué falla el bot. Terminar con la
pregunta de ok (en el wrap_up).

## Paso 6 · Enviar (solo con ok)
1. Abrir el chat y verificar con JS que el header tenga los dígitos correctos y que el último
   mensaje siga siendo el mismo del cliente (si cambió, parar y volver a mostrar).
2. Pegar el texto aprobado tal cual:
```js
const box=document.querySelector('#main footer [contenteditable="true"]'); box.focus(); const dt=new DataTransfer(); dt.setData('text/plain', TEXTO); box.dispatchEvent(new ClipboardEvent('paste',{clipboardData:dt,bubbles:true,cancelable:true}))
```
3. Screenshot para confirmar. 4. Click en enviar: (1530,628) si el viewport mide 664 de alto,
(1530,696) si mide 732; si un batch se bloquea, un click aislado. 5. Verificar con JS que el
último mensaje sea nuestro con la hora nueva y que la caja quedó vacía.

## Paso 7 · Registro en Drive
Agregar al final de `G:\Mi unidad\Casa Zaru\Revision WhatsApp\prueba-bot-0141-<AAAA-MM>.md`
(con `printf ... >> "$f"` desde Bash):
```
## DD-MM HH:MM · WhatsApp|Instagram|Messenger · <nombre o 4 dígitos> · <qué pidió>
- Bot: <qué dijo>. auto=…
- Mío: <qué propuse>. Pendiente de ok.
- Falla: <si el bot se equivocó>
```
Y al enviar: `- HH:MM · enviado a <…> con ok: <qué> (tal cual / editado).`

## Cierre
`wrap_up` con el recap; si hay borradores, la pregunta «Mando…?» con los botones «Manda» y
«No por ahora». Si el usuario pidió repetirlo cada N minutos, usar `/loop`.
