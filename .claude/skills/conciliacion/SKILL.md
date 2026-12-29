---
name: conciliacion
description: Conciliación semanal de pagos de Casa Zaru (app de Gestión) — cruza las cartolas del día (BCI 7175, Banco de Chile y Visa), Mercado Pago y Starken PRO (siempre) contra los abonos marcados en Finanzas y los documentos emitidos, y devuelve qué pagos marcar, qué boletas/facturas emitir, qué saldos cobrar y qué pagos entraron sin respaldo (sin pedido que los explique); revisa además que todas las ventas estén cargadas en la app y sube las que falten; además totales aparte de Point (ferias) y Mercado Libre. Actívala cuando el usuario pida "conciliación", "/conciliacion", "cruzar pagos", "qué pagos faltan marcar", "qué boletas faltan emitir", "estar al día con finanzas" o pase una cartola BCI / export de Mercado Pago.
---

# Conciliación semanal — pagos vs Finanzas vs documentos

Solo **Gestión** (proyecto Supabase `padnttpgzuotxeipjrry`). No mezclar con el Cotizador:
solo se lee para buscarle dueño a un pago sin respaldo (1.4).

Resultado: cuatro tablas cortas que el usuario usa para marcar en Finanzas y
emitir desde el panel. **Lo único que esta skill sube por su cuenta son las ventas
que faltan (1.3); no marca pagos ni emite documentos sin que se lo pidan** — ver "Límites".

## 0. Insumos

| Qué | De dónde | Notas |
|---|---|---|
| Cartola BCI cuenta 7175 (Muvale Diseño SpA) | bajada **hoy** del banco en vivo (ver 0.0) → `Descargas\*Movimientos_Detallado_Cuenta_7175*.xlsx` | la de Descargas solo si es de hoy |
| Banco de Chile (cuenta FAN, cuenta 42159, Visa empresa) | bajadas **hoy** del portal empresas (ver 0.0) → `cartola*.xls`, `MovimientosNoFacturados*.xls` | sobre todo gastos; van a la pestaña Banco (ver 1.1) |
| Mercado Pago | actividad en vivo, export (csv/xlsx) o pantallazos | ver 0.1 |
| Finanzas | en vivo desde Chrome (preferido) o respaldo de Drive | ver 0.2 |
| Documentos emitidos | los campos `doc1_*`/`doc2_*`/`doc3_*` de Finanzas | Wasabil MCP solo para mirar un documento puntual |
| Starken PRO (cuentas 777978 y 777979) | en vivo en Chrome, **siempre** (ver 0.0) | deuda con Starken y despachos cobrados distinto |

### 0.0 Cartolas del día, en vivo (lo pidió el usuario el 05-12-2026)
El insumo son los movimientos **de hoy**. Si la cartola más nueva de Descargas es
anterior a hoy, no conformarse con ella ni con los avisos de Gmail (sirven solo de
apoyo): abrir de entrada, en Chrome, BCI empresas, Banco de Chile empresas y
Mercado Pago, y pedir al usuario que inicie sesión (Claude nunca escribe claves).
Si Mercado Pago abre en la cuenta de otro negocio, pedirle que la cambie a la de
Casa Zaru; no cerrar sesión por él.
- **BCI:** «Mis movimientos» no deja leer el texto con `get_page_text`. Usar
  **Descargar → Excel detallado**.
- **Banco de Chile:** son **tres** fuentes y hay que bajar las tres. Están la cuenta
  FAN 75243-30 (la que se mueve), la cuenta 42159 (casi sin movimientos, pero se
  revisa) y la tarjeta Visa empresa: «Saldos y movimientos no facturados» y, si el
  periodo lo pide, «Movimientos facturados». En Saldos y Movimientos, el selector
  de cuenta cambia la cuenta y el ícono de descarga abre el menú → **Excel**.
- **Starken PRO (siempre; lo pidió el usuario el 21-12-2026):** abrir
  `https://www.starkenpro.cl/dashboard-pro` junto con los bancos y pedir al usuario que
  entre (la sesión vence en pocos minutos: usarla apenas entre). Leer:
  - **Cartola mensual → Resumen de Cuentas:** saldo adeudado y cupo de cada cuenta
    (777978 manual, 777979 plugin web). Va a la deuda de la salida como «Starken
    (PRO, al dd-mm)». Las facturas de Starken ya cargadas en la planilla están dentro
    de «proveedores»: decir cuánto de lo de PRO es nuevo (despachos aún sin facturar)
    para no contarlo dos veces. Cuenta pasada del cupo → ⚠️.
  - **Despachos del período:** correr `revisar.js` de la skill `revision-starken`
    (pasos 2 y 3 de esa skill) y traer sus avisos: perdidos que se cobran, re-medidos
    sobre lo cotizado y cobros por volumen. Si la sesión no está, la cobertura dice
    «Starken PRO: sin revisar»; nunca se omite en silencio.
- Al terminar, cerrar las pestañas de los bancos y de Starken PRO.

⚠️ En Descargas hay archivos de **otros negocios del usuario** (Chilenidad,
Puerto Octay, Gastronómica Valenzuela, Chile Lindo, `mercadopago_settlement*.csv`,
`settlement_v2-*.csv`). **No usarlos** salvo que el usuario diga que son de Casa Zaru.

### 0.1 Mercado Pago → `mp.csv`
Formato que espera `cruzar.ps1`: `fecha,monto,quien,comentario,tipo`, con
`tipo` = `link` (cobro con link, "Venta – Nombre – 70% abono") · `web`
("Compra en Casa Zaru" = checkout Shopify) · `point` ("Venta con Point Smart 2"
= feria) · `ml` ("Venta en Mercado Libre") · `otro`.
- **No** incluir: rechazados, "Acreditación Dinero Plus" (es un crédito), los
  Point de $100 (pruebas — mencionarlos aparte).
- Si vienen pantallazos: transcribir, luego **releer cada imagen contra el csv**
  antes de seguir, y deduplicar las filas que se repiten entre pantallazos
  (mismo n° de operación). Decir hasta qué fecha cubren y si hay huecos entre
  pantallazos.

### 0.2 Finanzas
**En vivo (preferido):** sesión del usuario en Chrome (`mcp__claude-in-chrome__*`,
leer la skill `chrome-browser`). Pestaña nueva en `https://casazar.github.io/Casa-Zaru/`,
esperar ~4 s, y leer `finRecords` en **solo lectura** (no llamar a nada que
guarde). Gotchas del extractor:
- La salida se **corta** pasado cierto largo → leer por tramos de pedidos.
- Si la salida tiene cosas como `a2=123` o `&`, se **bloquea** ("Cookie/query
  string data") → usar `:` o espacios, nunca `=`.
- Cerrar la pestaña al terminar.

```js
await new Promise(r=>setTimeout(r,4000));
finRecords.filter(r=>Number(r.num)>=DESDE&&Number(r.num)<HASTA).sort((a,b)=>a.num-b.num)
 .map(r=>[r.num,(r.nombre||'')+' '+(r.apellido||''),r.tipo||'',r.canal_pago||'',Number(r.total)||0,
   Number(r.abono1)||0,Number(r.abono2)||0,Number(r.abono3)||0,saldoFin(r),Number(r.val_envio)||0,
   r.doc1_emitida?r.doc1_num:(r.doc1_procesando?'PROC':'-'),r.doc2_emitida?r.doc2_num:(r.doc2_procesando?'PROC':'-'),
   r.doc1_tipo||''].join(' | ')).join('\n')
```

**Respaldo (si no hay Chrome):** `scripts/leer-finanzas-respaldo.ps1` lee el
último `respaldo-gestion-*.json` de Drive (corre 03:00). Decir siempre la hora
del respaldo: lo marcado después no aparece.

## 1. Correr los scripts

Todo en el scratchpad de la sesión, nunca en el repo:

```powershell
$sk = "C:\Users\dell\Casa Zaru - Claude\.claude\skills\conciliacion\scripts"
& "$sk\leer-cartola-bci.ps1" -Salida "$tmp\bci.csv"            # toma la cartola más nueva de Descargas
& "$sk\leer-finanzas-respaldo.ps1" -Salida "$tmp\app.csv"       # o armar app.csv desde la lectura en vivo
& "$sk\cruzar.ps1" -Bci "$tmp\bci.csv" -Finanzas "$tmp\app.csv" -Mp "$tmp\mp.csv" -Salida "$tmp\cruce.csv" -Desde <fecha>
```

`cruzar.ps1` **propone** candidatos por monto (abono ya marcado, saldo, 70 %,
30 %), RUT y nombre. La asignación final la decide Claude con las reglas de abajo.
`-Desde`: el día siguiente a la última conciliación (o 1 del mes anterior la
primera vez). Aun así revisar los pedidos con saldo de semanas anteriores.

### 1.1 Gastos a la pestaña Banco de la planilla del mes (siempre)
`C:\Users\dell\Casa Zaru Planillas\cargar-cartolas.ps1` manda los **pagos
salientes** de BCI, Banco de Chile y Visa a la pestaña «Banco» de la planilla
de gastos del mes, cruzados contra las facturas recibidas. Es idempotente:
correrlo dos veces no duplica. Trampas:
- Toma solo el `cartola*.xls` **más nuevo** del Banco de Chile. Si se bajó la
  42159 después de la FAN, la FAN queda fuera. Copiar a una carpeta del
  scratchpad solo la FAN, las BCI y la Visa, y correr con `-Descargas <carpeta>`.
  En PowerShell las variables no distinguen mayúsculas: `$d` y `$D` son la
  misma, así que hay que usar nombres distintos para origen y destino.
- Correr primero con `-Simular` y revisar el conteo y el total; después sin
  `-Simular`.
- Las filas nuevas quedan **desde la fila ~1000**, debajo de las filas vacías
  con casilla, no pegadas a las primeras. Verificar con `get_values` ese tramo y
  avisarle al usuario que ordene por fecha.
- **«Cargo Por Pago Tc»** es el pago de la Visa, no un gasto. Va «Sin factura
  OK» para no contar dos veces los cargos de la tarjeta.
- **Posibles duplicados:** dos pagos iguales en días seguidos que calzan con la
  **misma** factura. Reportarlos: o falta una factura o el banco cobró dos veces.
- Sueldos y honorarios salen «❌ Falta factura»: corresponde «Sin factura OK».
- Mercado Pago todavía no lo lee: decirlo en la cobertura.

### 1.2 Caja y deuda de hoy (siempre; lo pidió el usuario el 16-12-2026)
«La caja no puede estar en cero»: el tablero sumaba solo las cuentas con cartola y no decía de qué día era cada saldo.
1. **Anotar los saldos que no vienen en una cartola de Descargas** con
   `.claude/informes/anotar-saldo.ps1 -Cuenta '<cuenta>' -Saldo <n> -Fuente '<de dónde>'` (va a
   `~\.casazaru\saldos.csv`, privado; nunca borra). Cuentas: `BCI 7175`, `Banco de Chile FAN`,
   `Banco de Chile 42159`, `Mercado Pago`.
   - **Mercado Pago:** el *dinero disponible* de la portada, leído en vivo. Siempre: no tiene cartola.
   - **42159:** su saldo en Saldos y Movimientos, si no se bajó su cartola.
   - BCI y FAN salen solos de la cartola. Se anotan solo si se leyó en la web un saldo más nuevo.
2. **Regenerar el libro del mes en curso:** `& .claude\informes\libro-mensual.ps1 -Mes <AAAA-MM>`. Tarda unos
   3 minutos, así que va en segundo plano. Deja Drive y el tablero al día y escribe `~\.casazaru\caja-hoy.json`.
3. **Leer `caja-hoy.json`** para la sección «Caja y deuda hoy» de la salida. Cada cuenta trae su saldo con su
   fecha; `faltan` y `atrasadas` dicen qué no está o tiene más de dos días.
   - Si falta una cuenta, la caja se informa como **INCOMPLETA** y se dice cuál falta. Nunca se da como total.
   - La deuda sale de dos lados:
     - El calendario de `cuotas-creditos.csv`: cuotas que quedan × cuota, con intereses.
     - Por pagar: proveedores, préstamos por devolver, IVA postergado y tarjeta.
   - Las filas con `aprox: true` se marcan «aprox.»: un crédito sin calendario va con su saldo aproximado, y la Visa
     va sin los abonos.

### 1.3 Ventas sin cargar en la Gestión (siempre; lo pidió el usuario el 24-12-2026)
Revisar que cada venta esté en la app y **subir las que falten**. Hacerlo antes de
proponer pagos: un pago sin respaldo suele ser una venta que nadie cargó.
1. **Juntar las ventas** desde la última conciliación:
   - las fichas «Pedido #» del chat «Ventas ✅» (export de WhatsApp en Descargas; si
     no hay uno del día, pedirlo);
   - los pagos **sin respaldo**: los que entraron y no calzan con ningún pedido (ver 1.4);
   - las ventas web de Shopify.
2. **Buscar cada una en vivo** en `finRecords`, por RUT, celular, correo y monto. El
   nombre solo no basta: a veces la ficha trae el nombre del cliente anterior o paga
   otra persona. Un cliente que ya tiene pedido puede tener un **segundo pedido** sin
   cargar: comparar también producto y monto.
3. **Subir las que faltan**, de a una, en la app abierta en Chrome y por su propio
   camino: Producción → vista previa → `confirmOrder()`. Ese paso crea Producción,
   Seguimiento, Finanzas, Pixel y Costos. Nunca escribir las tablas a mano.
   - El número es el siguiente al último, releído del servidor justo antes. Si la app
     avisa que ya existe, cancelar y tomar el siguiente; nunca sobreescribir.
   - El abono va con el monto y la fecha que se vieron en el banco, no con el 70 % de
     la ficha.
   - Comprobar que productos + envío sumen el total de la ficha.
   - Releer al final y confirmar total, abono, saldo y semana.
4. **No inventar.** Si no hay ficha, falta un dato que la app exige o la suma no
   cuadra, esa venta no se sube: se le pregunta al usuario qué falta.
5. **No cargar:** muestrarios y post venta como si fueran ventas (tienen su propio
   tipo), ni ventas de Mercado Libre anteriores al 01-01-2027.
6. Subir la venta **no** incluye emitir su boleta o factura (ver «Límites»).
7. Si el usuario le encargó la carga a otra sesión, pasarle los datos y no cargarla
   también acá: quedaría duplicada.

### 1.4 Pagos sin respaldo (siempre; lo pidió el usuario el 29-12-2026)
Un pago sin respaldo es plata que entró y no tiene un pedido en la Gestión que la explique.
Se identifican **todos**, uno por uno, y si detrás hay una venta sin cargar, **se sube** (1.3).
1. **Sacar la lista** de los ingresos de BCI, Banco de Chile y links de Mercado Pago del
   período, después de descartar con la sección 2 los que no son ventas, los que paga un
   tercero, los partidos y los depósitos de pasarela. Point y Mercado Libre van aparte.
2. **Buscarle dueño a cada uno**, en este orden, y anotar dónde apareció:
   - la Gestión: un pedido con saldo, u otro pedido del mismo cliente;
   - el chat «Ventas ✅»: la ficha o la foto del comprobante. La foto sola confirma el pago,
     **no** la venta;
   - el Cotizador (solo lectura): por teléfono, nombre y monto; el abono suele ser el 70 %;
   - el chat del cliente en el 5558 (solo lectura, con `lector-meta.js` de `revision-whatsapp`):
     producto, medida, madera, envío, documento y cambios pedidos después de pagar. El chat
     queda como **no leído** si estaba pendiente.
3. **Decidir según lo encontrado:**
   - Es de un pedido ya cargado → va a «Pagos por marcar». No se marca sin que lo pidan.
   - Es una venta sin cargar con los datos completos → se sube por 1.3.
   - Es una venta, pero falta algo (total, producto, medida, semana) → **no** se sube: se dice
     qué falta y quién lo tiene. Lo que la cotización o el chat ya responden no se pregunta.
   - No se encontró nada → queda en «Pagos sin respaldo» y se le pide al usuario la
     conversación de venta.
4. La vista previa pide el código con que termina el primer mensaje del chat: se lee en el
   chat, nunca se supone.
5. **Volver a cruzar** después de subir ventas: el pago sale de la lista, y cambian el por
   cobrar, el neto y los documentos por emitir. La suma de la lista tiene que cuadrar:
   sin respaldo al inicio = con venta subida + por marcar + los que siguen sin respaldo.

## 2. Reglas de cruce (aprendidas, no adivinar)

> El repo es **público**: acá no van nombres de clientes ni montos reales. Los
> casos concretos viven en la memoria local (`reference_conciliacion_pagos.md`).

- **No son ventas:** transferencias desde la otra cuenta de Muvale, desde las
  cuentas personales del dueño, `GETNET` $10, "Transferencia interna". El script
  las marca como internas; los nombres personales se leen de
  `%USERPROFILE%\.claude\conciliacion-excluir.txt` (local, fuera del repo).
- **Flow** deposita el **96,204 %** de lo cobrado: comisión fija de 3,80 % (3,19 % + IVA),
  medida en seis pagos de sep-oct 2026. Deposita desde dos RUT: `FLOW S A` y
  `Flow Pagos Chile Spa`. Un depósito de Flow puede **juntar varios pagos** de
  distintos pedidos. En la app se marca el **bruto**, no el depósito.
- **Venti Pay:** comisión **variable**, 3,27 % a 6,99 % en tres pagos de sep-oct 2026
  (probablemente según cuotas). Un pago por depósito; el comentario de la transferencia
  trae su número de operación. Cruzar por monto contra pedidos web con un margen de 7 %.
- **Mercado Pago** (liquidaciones `settlement_v2-1038334230-*`): link de pago y
  Checkout Pro 3,80 % casi siempre, a veces 5,79 % con tarjeta de crédito; Point
  2,96 % crédito y 2,13 % débito; Mercado Libre cobra cargo fijo + envío (~$5.200 por
  venta de $12.000, no es un porcentaje).
- **Pagan terceros:** empresas, fundaciones o familiares pagan por el cliente, y
  el nombre de la transferencia no se parece al del pedido. Buscar por **monto y
  RUT de facturación** (el pedido guarda el RUT de quien factura), no solo por el
  nombre del cliente.
- **Transferencias partidas:** el cliente divide un pago (una transferencia chica
  de prueba y luego el resto; o el 70 % en dos partes). Probar **sumas** de pagos
  del mismo pagador contra 70 %, 30 %, saldo y abonos antes de declarar algo
  "sin respaldo" — y revisar que la app no haya registrado solo la primera parte.
- **Nombres ambiguos:** un solo nombre en común ("Juan", "Cristóbal") no alcanza.
  Seguro = mismo RUT o nombre + apellido; probable = monto exacto y otro pagador.
  Deducido = inferencia (ej. dentro de un depósito de Flow) — **decirlo así**.
- **Pagos de más/menos chicos** (unos cientos o miles de pesos): reportar, no
  "arreglar" el total.
- **Pagó menos porque desistió de algo** (una pieza, una pata, un accesorio):
  no es un pago de menos ni un saldo por cobrar. Con el ok del usuario, se baja
  el total **y todos los campos que dependen de él** en el mismo PATCH:
  `total`, `val_prod`, `sin_com`, `sin_iva`, `neto_recibido`, `abono_monto`,
  `saldo_monto`. Además `venta_total` en `costos/<num>` y una nota en el historial
  explicando el motivo.
- **Campos mal usados:** un pago escrito en *Envío* en vez de en un abono infla el
  total y crea un saldo fantasma. Si el total de un pedido cambió desde la última
  conciliación, revisar `val_envio`.
- La cartola cubre solo esta cuenta BCI. Pagos a la otra cuenta de Muvale no se
  ven: no afirmar que alguien "no pagó", decir "no encontré el pago".

## 3. Documentos (boletas/facturas)

Desde el 09-11-2026 (migración 0028) cada pedido tiene **hasta tres** documentos,
**uno por abono: doc N = abono N** (`_montoSugeridoDoc` en index.html). Cada pago
lleva su boleta o factura cuando llega; ya no se espera al saldo. Al proponer
cómo marcar:
- Cada transferencia va en el **primer abono libre**: si el doc 1 ya salió y
  llega el resto del 70 %, va a abono2 (doc 2) y el saldo después a abono3 (doc 3).
- Si el doc del abono todavía **no** se emitió y el pago llegó partido (ej. $429 +
  $708.000), se suman en el mismo abono: un documento por la suma.
- Solo hay tres casilleros. Un cuarto pago se suma a abono3 si el doc 3 no salió;
  si ya salió, va directo en Wasabil (como los envíos de oct-2026).
- Pedidos de antes del cambio con el doc 2 emitido por abono2 + abono3 no piden
  doc 3: la app lo detecta (`_doc3Requerido`).

Tipo de documento: el de `doc1_tipo` del pedido (FACTURA si tiene razón social/
giro). Ventas web (`canal_pago` con SHOPIFY) → la boleta la emite Shopify
("Integración"), no la app: no listarlas como pendientes.

Pendiente de emitir = pago marcado (o por marcar) cuyo documento no está emitido.
Documento emitido **sin pago visible** → reportarlo aparte.

## 4. Salida

Números **siempre del script o de un cálculo** (PowerShell), nunca de cabeza.
Formato, en este orden y corto:

0. **Caja y deuda hoy**, arriba de todo y sacado de `caja-hoy.json` (ver 1.2):
   - Una línea por cuenta, con saldo y fecha: `Cuenta | Saldo | Al | De dónde`.
   - El total de caja, o **INCOMPLETA: falta X** si falta alguna cuenta.
   - La deuda total y su detalle por grupo: créditos, proveedores, préstamos, SII y tarjeta, con «aprox.» donde
     corresponda.
   - Por cobrar: `porCobrar`, en `porCobrarPedidos` pedidos (detalle en `porCobrarDetalle`). Se cuenta después de
     aplicar los pagos que se proponen marcar en esta conciliación, y se dice así.
   - El neto: caja + por cobrar − deuda.
1. **Cobertura** — por cuenta (BCI, Banco de Chile FAN y 42159, Visa, MP, Starken PRO),
   desde/hasta y si es del día; MP: si son pantallazos. Finanzas en vivo o
   respaldo de las HH:MM.
   **Ventas cargadas** (ver 1.3), siempre: `Pedido | Cliente | Total | Abono | Saldo` de las
   que se subieron, y aparte las que no se pudieron subir con el dato que falta. Si no
   faltaba ninguna, decirlo en una línea.
2. **Pagos por marcar** — `Pedido | Cliente | Pago (fecha, fuente) | Cómo dejarlo
   en Finanzas (abonoN = $X) | Saldo nuevo`, con ⚠️ donde hay que reordenar
   abonos (sección 3). Total al pie.
3. **Abonos marcados con otro monto** — `Dice Finanzas | Entró | Corregir`.
4. **Documentos por emitir** — `Pedido | Cliente | Doc 1/2 | Tipo | Monto | Ojo`.
   Totales de boletas y facturas por separado.
5. **Saldos sin pago visible** — ordenados por semana de despacho (los ya
   despachados primero). Total.
6. **Pagos sin respaldo** (ver 1.4), siempre — `Fecha | Pagador | Monto | Fuente | Qué encontré |
   Qué falta`, con el total. Solo los que siguen abiertos; los que se resolvieron subiendo la
   venta ya salen en «Ventas cargadas». Si no queda ninguno, decirlo en una línea.
7. **Aparte:** total Point (feria) por día y total Mercado Libre. Recordar
   preguntar si esas ventas tienen boleta.
   **Starken PRO:** saldo por cuenta con su cupo y los avisos de `revisar.js`
   (OF, pedido, antes → ahora, diferencia), con el total por reclamar.
8. **Planillas actualizadas (siempre, al cerrar)**: una línea por cada planilla o
   archivo que se tocó en la sesión, con su **link clickeable** y hasta qué fecha
   quedó. Lo pidió el usuario el 28-11-2026.
   - Google Sheets (p. ej. «Gastos Wasabil» del mes): link
     `https://docs.google.com/spreadsheets/d/<id>/edit`. El id se saca de la
     memoria (reporte de gastos Wasabil) o buscando en Drive por nombre y mes.
     **No escribir ids en este archivo**: el repo es público.
   - Archivos locales (`~\.casazaru\mp-AAAA-MM.csv`, `movs-extra-AAAA-MM.csv`,
     `Casa Zaru Planillas\reglas-cierre.csv`, cartolas en Descargas): ruta
     completa como link `file:///C:/...`.
   - Si no se tocó ninguna, decirlo en una línea.

Guardar el resumen de la semana en la memoria del proyecto solo si aparece una
regla nueva (pagador nuevo, tasa de pasarela, etc.) — no el detalle.

## 5. Después de que el usuario marque

Si pide revisar: releer Finanzas **en vivo** y comparar pedido por pedido contra
lo propuesto (suma de abonos = pagado visto; abonos en el casillero correcto).
Reportar solo lo que no calza.

## Límites (no negociables)

- **Ventas que faltan:** cargarlas sí está autorizado de forma permanente (1.3), siempre
  por `confirmOrder()` y nunca sobre un pedido que ya existe.
- **No escribir en Finanzas** un pedido que ya existe, salvo pedido explícito del usuario para esos pedidos
  puntuales. Si lo pide: releer cada registro del servidor (`_releerFinanzas`),
  verificar que sigue como se revisó, cambiar solo esos campos, guardar con
  `_guardarFinanzasFirme`, dejar nota con `logHistorial` y releer para confirmar.
- **No emitir** boletas/facturas por iniciativa propia: el botón de Finanzas manda
  documentos REALES al SII. Si el usuario pide explícitamente que Claude emita
  (pasó el 28-09 y el 05-12), hacerlo desde su sesión en Chrome llamando a la
  **propia** `toggleFinDoc`, con `window.confirm` devolviendo `true` solo durante
  esa llamada, porque los `confirm()` bloquean la extensión. Así se usa el camino
  real de la app (candado, cola y guardado) y no una copia a mano:
  ```js
  const _c=window.confirm;window.confirm=()=>true;
  try{await toggleFinDoc('<num>',<docN>,{monto:<monto>,detalle:'Abono'|'Saldo final'});}
  finally{window.confirm=_c;}
  ```
  Monto con `_montoSugeridoDoc`; glosa «Abono» para el doc 1 y «Saldo final»
  para el último. Reglas:
  - **De a uno por llamada**: el extractor corta a los 45 s y cada emisión
    tarda **40–80 s** (medido el 05-12). Queda en la cola del SII y la app la
    sigue sola (`_seguirEmisionEnCola`). Dejar la pestaña abierta mientras haya
    documentos en cola.
  - Si una llamada se corta o la extensión se desconecta, **no reintentar a
    ciegas**: mirar si el pedido quedó con `docN_procesando` o con fila en
    `gestion_documentos`. Sin candado = Wasabil nunca se llamó = seguro reintentar.
  - Antes de facturas, revisar razón social, RUT, giro y dirección del receptor.
  - Al final, confirmar en Wasabil (`get_documents`, tipo y `today`) que el SII
    aceptó todo y que los folios quedaron en Finanzas.
  - Wasabil emite con `send_email: false`: al cliente no le llega el documento;
    avisar al usuario para que lo mande.
- **Notas de crédito** por el MCP de Wasabil: solo con un "sí" explícito para esa
  nota, con `idempotencyKey` estable (`nc-<folio>-pedido-<num>`), y sin llamadas
  en paralelo al MCP (se cae). Suele quedar "Procesando" unos minutos: consultar
  con `get_documents` (`search: id:<document>`), nunca reintentar la creación.
- **Datos de clientes** (nombres, montos, RUT) solo en el scratchpad o en la
  respuesta al usuario — nunca en archivos del repo, que es público.
