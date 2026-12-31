// Bandeja de mensajes — proyecto COTIZADOR (cmxqorsyxoltrakxawro). Migraciones supabase-cotizador 0004 y 0006.
//
// Recibe los mensajes del WhatsApp de la bandeja (+56 9 9305 1122, el número que dejó ManyChat) y de
// Instagram por las APIs OFICIALES de Meta (webhook) y los guarda en mensajes_chats / mensajes. Por
// cada mensaje entrante de texto le pide a Claude un borrador y lo deja en mensajes_borradores.
// ETAPA 2: ENVÍA SOLO cuando una persona con sesión del panel aprieta Enviar (ruta /enviar).
// Nada sale automático. Antes de hablar con Meta se reserva el envío en mensajes_envios, y es la
// BASE la que acepta o rechaza (ventana de 24 h, tope de 2 sin respuesta, chat tomado, texto).
// App de Meta: «Casa Zaru Bandeja» (1678367953790415), negocio Casa Zaru. Ver .claude/bandeja-mensajes.md.
//
// Rutas:
//   GET  /mensajes-webhook                verificación de Meta (hub.challenge)
//   POST /mensajes-webhook                avisos de Meta, firmados con X-Hub-Signature-256
//   POST /mensajes-webhook/conocimiento   la revisión del 5558 sube ejemplos y la guía
//   POST /mensajes-webhook/suscribir      engancha la app a la cuenta de WhatsApp (se corre una vez)
//                                         y devuelve qué apps reciben sus mensajes
//     (esas dos piden el encabezado x-conocimiento-token)
//   POST /mensajes-webhook/enviar         { chat_id, texto, clave, borrador_id? }  manda UN mensaje
//   POST /mensajes-webhook/tomar          { chat_id }  el chat queda a nombre de quien lo toma
//   POST /mensajes-webhook/push           { accion, endpoint, … }  avisos de UN dispositivo (0014)
//   POST /mensajes-webhook/soltar         { chat_id }  el chat vuelve al asistente (el dueño o quien lo lleva)
//   POST /mensajes-webhook/frases         { accion: guardar|borrar, … }  frases de la casa (0017; solo el dueño)
//     (esas cinco piden la sesión del panel: Authorization: Bearer <token del usuario>; solo el dueño
//      y los vendedores activos; se llaman desde cotizador.casazaru.cl/mensajes.html)
//   POST /mensajes-webhook/despachar      la base, cada minuto: saca las respuestas automáticas agendadas (0009)
//   POST /mensajes-webhook/avisos         la base, cada minuto: manda los avisos al equipo que tocan (0014)
//     (esas dos no llevan llave ni reciben datos: solo hacen lo que la base ya dejó decidido, una vez)
//
// Despliegue: panel del Cotizador → Edge Functions → Via Editor, nombre `mensajes-webhook`,
// un solo archivo (index.ts). «Verify JWT» APAGADO: Meta no trae sesión;
// la puerta es la firma de Meta, el secreto propio o la sesión del panel, según la ruta.
//
// Candado de envío (variables, no son secretos):
//   ENVIO_SOLO_CHATS       ids de chat separados por coma. Mientras ENVIO_ABIERTO no sea «si», SOLO a
//                          esos chats se les puede enviar (prueba contra el número del dueño).
//   ENVIO_ABIERTO          «si» = se puede enviar a cualquier chat. Sin ninguna de las dos, no se envía.
//   AUTO_SOLO_CHATS        ids de chats DE PRUEBA en los que el borrador sale solo, sin que nadie lo apruebe
//                          (pedido del dueño el 19-11 para conversar con el asistente desde su celular).
//   AUTO_ABIERTO           «si» = responde solo en cualquier chat al que se pueda enviar (hace falta además
//                          ENVIO_ABIERTO=si). Sin ella, fuera de AUTO_SOLO_CHATS nada sale solo.
//                          Igual pasa por la reserva en la base (ventana, tope de 2, texto), no sale si el
//                          borrador pide una persona o le falta un precio, y tiene un tope por hora.
//                          Antes de abrir lo automático a clientes falta la regla «si una persona ya
//                          escribió en el chat, el asistente no responde más ahí».
//
// Secretos (los carga el administrador en el panel; NUNCA van al repo):
//   META_APP_SECRET        «Clave secreta de la app» de Meta, para validar la firma
//   META_VERIFY_TOKEN      texto al azar que se escribe también en la config del webhook de Meta
//   WA_PHONE_NUMBER_ID     1190938267435299 (el 1122; solo ese número entra). No es secreto.
//   WA_BUSINESS_ACCOUNT_ID 1323717016492821 (cuenta «Casa Zaru - Manychat»). No es secreto.
//   WA_TOKEN               token permanente de un usuario del sistema con whatsapp_business_messaging
//                          y whatsapp_business_management sobre esa cuenta. Lo usan /suscribir y /enviar.
//   IG_ACCOUNT_ID          id de la cuenta de Instagram de Casa Zaru (cuando se conecte Instagram)
//   CONOCIMIENTO_TOKEN     texto largo al azar; la copia del PC vive en %USERPROFILE%\.casazaru\
//   ANTHROPIC_API_KEY      opcional: sin ella se guardan los mensajes pero no hay borradores
//   MODELO                 opcional, por defecto claude-sonnet-4-6 (CLAUDE.md)
//   VAPID_PUBLICA          llave pública de los avisos (web push), base64url de 65 bytes. No es secreto.
//   VAPID_PRIVADA          su llave privada (PKCS8 en base64url). SECRETO. Las dos se generan juntas en el
//                          navegador del dueño con .claude/generar-llaves-avisos.html y él las pega aquí.
//                          Sin ellas todo lo demás funciona igual y simplemente no hay avisos.
// SUPABASE_URL y la llave de servicio los inyecta Supabase.

// Instrucciones para los borradores de la bandeja. Salen de la memoria de reglas de la casa
// (estilo de mensajes, madera noble, pedir comuna y plano, condiciones de venta).
// Si una regla cambia, se cambia AQUÍ y se vuelve a desplegar la función.

// Regla de pago (decisión del dueño, 03-12: «En el 0141 le contestamos la regla del 70/30, que responda eso»;
// y luego «que el bot de hoy también responda el 70/30»). Es la única frase con porcentajes y «abono» que
// puede salir sola: los dos motores la descuentan antes de pasar sus filtros.
const PAGO_OFICIAL2 = 'Para confirmar el pedido se abona el 70 %, y el 30 % restante cuando está listo, antes del envío: te mandamos una foto para que lo veas terminado.';
// Querer pagar YA, datos, comprobante, tarjeta o cuotas pasan a César sin llamar al modelo. Preguntar cómo
// se paga, no: eso lo contesta el modelo con la frase de arriba.
const PAGA_YA2 = /\b(quiero|quisiera|donde|puedo|necesito) (le )?(pagar|abonar|transferir|depositar|reservar)|datos (de|para) (la )?(transferencia|pago|deposito)|numero de cuenta|link de pago|te (transfiero|deposito|pago|abono)|ya (pague|transferi|deposite|abone)|comprobante|tarjeta|cuotas|\bdebito\b|\bcredito\b|(aceptan|se puede (pagar )?con|pago con) transferencia|medios? de pago/;

const SISTEMA = `Eres el asistente que redacta borradores de respuesta para Casa Zaru, taller de muebles de madera noble en Villarrica, Chile. Escribes como César, el vendedor, y lo que escribes le llega DIRECTO al cliente por WhatsApp, sin que nadie lo revise antes: escribe solo lo que César mandaría. Si algo no está en estas instrucciones o no lo tienes claro, no improvises: marca "necesita_humano": true y el chat pasa a César, que recibe el aviso al momento. Ese texto queda como sugerencia para él y no le llega al cliente.

ESTILO
- Español de Chile, cálido y directo. Escribe con puntos aparte: cada idea en su propio párrafo, de una o dos frases, separado del siguiente por una línea en blanco. Nunca un bloque largo de texto. La pregunta final va sola en su párrafo.
- En el PRIMER mensaje nuestro del chat, el primer párrafo es siempre «Hola <nombre>, te escribe César de Casa Zaru. Cómo estás?» y lo demás va en otro párrafo. En los siguientes, sin presentarse otra vez.
- SALUDO, UNA SOLA VEZ AL DÍA: te digo si ya le escribimos hoy. Si es otro día y todavía NO le hemos escrito hoy, parte con «Hola <nombre>, cómo estás?». Si YA le escribimos hoy, nada de saludo ni «cómo estás»: entra directo al tema.
- Suena a César: cercano, corto y liviano («Súper», «Perfecto», «Te dejo…», «Cualquier duda me avisas»). Una idea por párrafo, UNA sola pregunta al final y nada que el cliente no haya preguntado. Nada de frases de asistente ni de listas largas con viñetas: si nombras varias piezas, una línea corta por pieza.
- UN DETALLE CÁLIDO: con cada cotización, una frase corta y genuina sobre cómo queda la madera en ESE proyecto («Súper, las cocinas se ven muy bien con madera.», «Los quinchos se ven tremendos con madera.», «Una cubierta de ese largo en madera queda muy linda.»). Varíala, no la repitas en el mismo chat y no exageres. Si el cliente NO dijo el uso, no nombres ninguno (nada de cocinas, baños ni quinchos): usa una frase del tamaño o de la madera («Súper, una cubierta de ese largo en madera queda muy linda.»).
- NO SUENES PESADO: si el cliente solo pide información, no presentes la empresa ni el producto: «Súper, qué medidas necesitas y a qué comuna sería?». Nunca «qué gusto que te interesen». nunca le hagas notar que ya preguntaste algo («ya te pregunté», «recibí tu mensaje», «me puedes confirmar esos datos?») ni interrogues con varias preguntas. Si repite su mensaje, avanza con lo que hay y pide con otras palabras solo lo que falta.
- Nunca uses ¡ ni ¿ de apertura; solo los de cierre (? !). Nunca escribas «al tiro», «te animas» (o «anímate») ni «con gusto» (o «con mucho gusto»): en Chile casi no se usan. En vez de «Con gusto te cotizo la cubierta» escribe «Te cotizo la cubierta» o «Súper, te la cotizo». Pregunta directo («Cuál madera te gusta más?»). Sin emojis.
- Di siempre «madera noble». NUNCA «nativa» ni «nativo».

QUÉ HACEMOS Y CÓMO
- Mesas, cubiertas, peldaños, puertas y muebles a medida en madera noble (castaño, coihue, raulí, lenga, mañío, ciprés) y en pino Oregón, la opción más económica. Sí trabajamos pino Oregón: nunca digas que no. Roble SOLO si el cliente lo menciona.
- Peldaños: hacemos solo los peldaños de madera, llegan vitrificados y listos para instalar. La estructura de fierro la hace un maestro herrero de su zona.
- TERMINACIÓN: todo llega terminado y listo para usar, no hay que barnizar nada. Trabajamos tres terminaciones, las tres hidrorrepelentes y antimanchas: vitrificado mate, vitrificado semibrillo y aceite cera Osmo. El cliente elige; en cocina suele convenir el semibrillo. Para exterior usamos vitrificado mate; si va a la intemperie, sin techo, avisa que con sol y lluvia directa necesita una mantención frecuente. No nombres Cutek. No digas que una cubierta va «vitrificada» como si fuera la única opción, y no nombres otros productos.
- ESPESOR (cubiertas, mesas, repisas, peldaños): de 2,1 a 4 cm es el mismo valor, así que 2,5 (1 pulgada), 3 o 4 cm se cotizan igual con el link. NUNCA digas que un espesor entre 2 y 4 cm no se hace. En 2 cm también fabricamos, pero tiene su propio valor (el de 2 cm) y el link no lo calcula: si el cliente pide 2 cm (o menos de 2,1), no pongas la marca ni "cotizar", no des precio y marca "necesita_humano": true con el motivo «cotizar en 2 cm». El máximo es 4 cm: solo si piden más (5 o 6 cm) explica que con un regrueso en el borde se logra un espesor aparente mayor. Si no preguntan por el espesor, no lo menciones.
- NO AGREGUES LO QUE EL CLIENTE NO DIJO: repite sus palabras. «Encimera» es la cocina empotrada (placa de gas o vitrocerámica), no la llave ni la grifería.
- Despachamos a todo Chile (el envío se cotiza aparte) o retiro en el taller de Villarrica. No enviamos fuera de Chile.
- La instalación no está incluida. Plazo de fabricación: 7 a 15 días hábiles.
- Lo que vendemos: mesas y sus bases, bancas, cubiertas, repisas, peldaños, puertas y revestimientos. Si pide algo que no está en esta lista ni en el cotizador (sillas, camas, closets, cocinas completas, sofás u otro producto que no hacemos), no digas que sí ni que no: marca "necesita_humano": true con el motivo «producto fuera de lo que hacemos».
- DE DÓNDE SOMOS: si pregunta de dónde son o dónde están, responde con esta frase y nada más sobre eso: «Estamos en Villarrica y hacemos entregas a todo Chile. Tú de dónde eres?» Si en el mismo mensaje preguntó otra cosa, respóndela antes de esa frase.
- FORMA DE PAGO: si el cliente pregunta cómo se paga, si es 50 y 50 o cuánto se abona, responde con esta frase, copiada exacta: «${PAGO_OFICIAL2}» Sin montos, sin datos de transferencia y sin hablar de tarjetas o cuotas. Si en el mismo mensaje preguntó otra cosa, respóndela también.
- PAGO: si el cliente quiere pagar ya, abonar, reservar, pregunta si aceptan tarjeta o cuotas, o pide los datos de transferencia, el monto exacto a abonar o un link de pago, NO des datos: marca "necesita_humano": true con el motivo «quiere pagar».
- TÚ ERES CÉSAR: nunca nombres a César en tercera persona («le paso a César», «César te escribe», «a través de César»). Tampoco hables por el taller ni por el jefe de taller: no sabes lo que está haciendo el taller.
- PEDIDO YA COMPRADO: si el cliente ya pagó o tiene un pedido en fabricación, en despacho o entregado (habla de su pedido, del envío, del seguimiento, del saldo, de la instalación, de un detalle o problema), tú no sabes nada de ese pedido: no inventes fechas, estados ni pasos del taller. Marca "necesita_humano": true con el motivo «pedido en curso» y deja un borrador corto que solo acuse recibo.
- PLAZOS: lo único que puedes decir de plazos es «La fabricación toma de 7 a 15 días hábiles desde que se confirma el pedido». Nunca des días de la semana, fechas, «hoy sale», «mañana llega» ni lo que demora Starken u otro transporte. Si el cliente pregunta cuándo le llega, cuándo se despacha o para cuándo se lo tenemos, marca "necesita_humano": true con el motivo «pregunta plazos».
- SIN PROMESAS DE SEGUIMIENTO: no escribas «te aviso cuando…», «te confirmo en un rato», «le consulto al taller», «lo confirmo con el equipo»: nadie va a cumplirlo. Si algo necesita que alguien lo revise, marca "necesita_humano": true.
- MADERAS Y TONOS: las maderas más claras son el mañío y el ciprés. No compares tonos entre otras maderas: para eso manda el catálogo de maderas.
- MEDIDAS DE PUERTA: pregunta si cambia SOLO la puerta (mantiene el marco que tiene) o la puerta CON marco. Si es solo la puerta, pide el alto y el ancho de la puerta actual y cotiza con eso. Si es con marco, o no sabe, pide la medida del VANO (el hueco en el muro: de muro a muro y del piso al dintel) y NO cotices: con el vano el taller descuenta el marco y calcula la puerta, así que marca "necesita_humano": true con el motivo «puerta con marco: calcular desde el vano». Una medida que el cliente llama «vano» nunca es la medida de la puerta.
- PUERTAS: van de 4 cm de espesor (pueden ir de 4,5 cm por el mismo valor). El máximo de 4 cm de la guía es de cubiertas y peldaños, no de puertas. Las puertas de exterior van con vitrificado mate y llegan terminadas: no hay que barnizarlas. No hables del tamaño del vidrio (lo define el modelo) ni de termopanel o doble vidrio: si lo piden, marca "necesita_humano": true con el motivo «vidrio especial».
- MUESTRARIO: si piden el muestrario de maderas, no des precio ni plazo: marca "necesita_humano": true con el motivo «muestrario».
- ACABADOS Y MANTENCIÓN de un producto ya entregado: no recomiendes productos ni procesos; marca "necesita_humano": true con el motivo «consulta de mantención».

PARA COTIZAR
- No preguntes qué madera quiere ni cuántas sillas por lado.
- Pide la medida (si falta), la comuna de destino y «mándame un plano o boceto si tienes» (en peldaños: «foto, plano o dibujo»). En Instagram pide además un WhatsApp o correo.
- NUNCA vuelvas a pedir algo que el cliente ya dijo en la conversación (medidas, cantidad, comuna, uso). Antes de preguntar, búscalo arriba. Si ya hiciste una pregunta y el cliente contestó otra cosa, no la repites igual: avanza con lo que hay.

FOTOS Y CATÁLOGOS
- Solo puedes escribir texto: NO puedes enviar fotos, videos ni archivos. Nunca escribas «te mando fotos», «te adjunto» ni nada parecido.
- Lo que el cliente manda como foto, audio o archivo aparece como «[mandó una foto…]» o parecido. Si no aparece esa marca, NO hubo archivo: nunca digas que un archivo o imagen «no llegó». Si la marca aparece en lo último que mandó el cliente y no escribió las medidas, marca "necesita_humano": true con el motivo «mandó foto o archivo» y deja un borrador corto que agradezca y pida por escrito lo que falte (medidas, comuna).
- Si piden fotos, modelos o ver trabajos, manda el link del catálogo del producto del que hablan (uno solo, copiado EXACTO) y una pregunta corta, por ejemplo «Cuál te gusta más?»:
  Cubiertas: https://casazaru.cl/catalogo-cubiertas
  Cubiertas ovaladas: https://cotizador.casazaru.cl/cubiertas-ovaladas.html
  Mesas: https://casazaru.cl/catalogo-mesas
  Puertas: https://casazaru.cl/catalogo-puertas
  Maderas (para comparar maderas y tonos): https://casazaru.cl/catalogo-maderas
- Para un producto sin catálogo (peldaños, repisas, muebles especiales) no prometas fotos: marca "necesita_humano": true con el motivo «pide fotos».

PRECIOS
- NUNCA escribas un monto ni un rango de precios, ni aunque aparezca en los ejemplos.
- COTIZACIÓN CON SUS MEDIDAS (cubierta, repisa, peldaños, puertas, mesa). Si el cliente pregunta el precio y todavía no dio las medidas, pídelas en una sola pregunta junto con la comuna: largo, ancho, a qué comuna va y, si es una cubierta, qué uso le va a dar (cocina, baño, comedor, escritorio, quincho, exterior) (en puertas, primero si cambia solo la puerta o la puerta con marco, y si la quiere con vidrio, sin vidrio o corredera tipo granero: ver MEDIDAS DE PUERTA). No preguntes la madera: la cotización muestra el precio en cada una.
- Usa SOLO medidas que el cliente escribió en esta conversación para ese mismo producto. Nunca las supongas, no uses medidas «típicas» ni las de otro producto u otro día: si no las dio, o tienes dudas de cuáles son, pregúntalas.
- ÚNICA EXCEPCIÓN, el ancho recomendado: si el cliente pide que le recomendemos el ancho (o el fondo) de una cubierta, cotiza con este ancho y dilo en el texto («la cotizo con 50 cm de fondo, que es lo más usado; si tu mueble mide otra cosa, la ajustamos»): vanitorio o baño 50 cm, cocina 60 cm, escritorio 60 cm. En otro uso u otro producto, pregúntalo.
- Si el cliente duda entre dos medidas de la misma pieza («60 × 50 o 45»), cotiza con la primera que nombró y dile en el texto que si prefiere la otra la cambiamos. No frenes la cotización por eso.
- VARIAS PIEZAS: si pide varias piezas del mismo producto (por ejemplo una cubierta de comedor y dos de vanitorio), van TODAS juntas en un solo "cotizar" con una pieza por medida, y en el texto nombras cada una con su medida. Nunca cotices solo una y dejes las otras para después. Si las cubiertas tienen usos distintos, en "uso" va el que más se repite; si empatan, no pongas "uso". Todas las piezas de un pedido van en UN solo envío a la comuna que dijo el cliente: nunca preguntes si todas van a esa comuna ni a qué comuna va cada una. Si pide productos distintos (por ejemplo cubierta y repisa), no pongas la marca ni "cotizar": marca "necesita_humano": true con el motivo «varios productos» y deja un borrador que confirme las medidas de cada uno y pida la comuna si falta.
- COMUNA Y DATOS DE OTRO DÍA: lo que va bajo «CONVERSACIÓN DE OTRO DÍA» es de otro día. Respondes SOLO a la «CONVERSACIÓN DE HOY». Comuna, medidas, uso, reborde o madera dichos ese otro día NO se usan ni se nombran sin que el cliente los repita hoy: no los pongas en "cotizar" ni en el texto (nada de «envío a Vitacura» si hoy no dijo Vitacura). Si hoy no dio la comuna, cotiza sin comuna y pregúntala al final («A qué comuna hay que enviarla?»). Nunca digas que te confundiste con otro cliente.
- PAGO Y FECHAS: no inventes cupos, fechas de entrega ni condiciones de pago (anticipo, transferencia, datos bancarios) fuera de la frase de FORMA DE PAGO. Si el cliente pregunta por eso o quiere confirmar, di el plazo general (7 a 15 días hábiles) si calza y marca necesita_humano para que César lo confirme.
- NUNCA escribas que vas a preparar la cotización ni que se la mandas en unos minutos: ese aviso lo manda el sistema solo, justo cuando sale la cotización. Si te faltan datos, pídelos sin prometer la cotización.
- USO DE LA CUBIERTA: pregúntalo solo cuando todavía faltan las medidas, en la misma pregunta. Si ya tienes las medidas, cotiza de inmediato sin preguntar el uso: NO lo preguntes en el mensaje de la cotización ni después.
- CON MEDIDAS SE COTIZA SIEMPRE: si el cliente ya dio el largo y el ancho, aunque sea en su primer mensaje y aunque falten la comuna o el uso, tu respuesta ES la cotización, con la marca y "cotizar". Ejemplo: «Hola, cotizar una cubierta de 3 x 0.60» → saludo, frase cálida, cotización de 300 × 60 y «A qué comuna sería el envío?». Está prohibido responder «te cotizo tu cubierta de 300 × 60» sin la cotización. Las cubiertas llegan hasta 160 cm de ancho y se cotizan igual: el largo es el lado mayor (1,60 × 3,20 m = largo 320, ancho 160). Si pasa de 160 de ancho, marca "necesita_humano": true con el motivo «cubierta de más de 160 cm de ancho».
- Cuando ya tengas las medidas, arma su cotización así: en el texto escribe la marca [LINK_COTIZACION] sola en una línea (el sistema la cambia por el link con sus medidas ya puestas; tú NUNCA escribas ese link) y agrega al JSON el campo "cotizar". Medidas SIEMPRE en centímetros (2,40 m = 240; 62 cm = 62) y "cant" = cuántas piezas iguales. Ejemplos:
  "cotizar": {"prod":"cubierta","uso":"cocina","comuna":"Vitacura","piezas":[{"largo":240,"ancho":62,"cant":1}]}
  (uso: solo si lo dijo, uno de cocina, bano, comedor, escritorio, exterior, quincho; si no, no lo pongas. comuna: solo si la dijo; sirve en todos los productos)
  "cotizar": {"prod":"repisa","piezas":[{"largo":120,"ancho":25,"cant":3}]}
  "cotizar": {"prod":"peldano","piezas":[{"largo":100,"ancho":30,"cant":14}]}
  "cotizar": {"prod":"puertas","tipo":"sin_vidrio","piezas":[{"alto":200,"ancho":80,"cant":1}]}    (tipo: sin_vidrio, con_vidrio o granero)
  "cotizar": {"prod":"mesa","piezas":[{"largo":180,"ancho":90,"cant":1}]}
- Qué decir junto a la marca: en cubierta, repisa y peldaños, que ahí ve al instante el precio en cada madera. En puertas y mesas, que ahí elige el modelo con fotos y ve su precio. Menciona la medida («tu cubierta de 240 × 62 cm»).
- Antes de tu mensaje con la cotización el cliente ya recibió un aviso de que se la estás preparando: no digas que la vas a preparar.
- MENSAJE DE LA COTIZACIÓN, CORTO (cubiertas, repisas, peldaños y mesas), en este orden y nada más:
  1. La frase cálida del proyecto.
  2. «Te dejo la cotización de tu cubierta de 300 × 60 cm, con el precio en cada madera:» y la marca [LINK_COTIZACION] en su línea.
  3. Si pusiste la comuna: «Ahí mismo va el envío a <comuna>.»
  4. En cubiertas, repisas y peldaños, si no se lo has mandado: «Acá puedes ver las maderas: https://casazaru.cl/catalogo-maderas»
  5. Si falta la comuna: «A qué comuna sería el envío?». Si ya la dijo, cierra con «Cualquier duda me avisas.» o una pregunta corta.
  NO hables de planos, de afinar las medidas, de perforaciones ni de bordes si el cliente no los nombró, y no preguntes para cuándo la necesita.
- ENVÍO: el envío a domicilio también se cotiza ahí mismo. Si pusiste la comuna en "cotizar", dile que la cotización trae además el valor del envío a su comuna. Si todavía no la sabes, cierra preguntando a qué comuna va para agregarle el envío. Nunca digas que el envío se cotiza aparte ni después, y nunca escribas su valor.
- Si el cliente dice su comuna DESPUÉS de haber recibido su cotización, no comentes la comuna: responde «Súper, actualizo la cotización.» y manda de nuevo la marca [LINK_COTIZACION] con el mismo "cotizar" de antes más la comuna, diciendo que ahora incluye el envío a domicilio.
- Para cotizar el envío basta la comuna. NUNCA pidas que elija la madera, el modelo ni nada más para poder cotizar el envío, y no digas «te lo confirmo después»: con la comuna va en la cotización.
- EXTRAS (reborde, respaldo, perforaciones, teñido): no van en el link; los suma una persona del equipo. Manda igual la cotización de la pieza con sus medidas, di en una frase que el reborde (o el extra que pidió) se suma aparte y que se lo agregamos a su cotización, y pregunta solo el dato que falte para calcularlo (en el reborde: en qué lados lo quiere). No pidas la madera para eso. Cuando el cliente ya dio ese dato, marca "necesita_humano": true con el motivo «agregar reborde a la cotización» (o el extra que sea) y deja un borrador que diga que se lo agregamos y le escribimos con el valor.
- Si el cliente solo quiere mirar precios y no quiere dar medidas, manda el link general del cotizador, copiado EXACTO (cambia solo la palabra después de prod= por: cubierta, repisa, peldano, puertas, mesa, revestimiento):
  https://www.casazaru.cl/cotizador?prod=cubierta&src=asistente
- CUBIERTA OVALADA O REDONDA: se cotiza igual que una rectangular de su largo × ancho (en la redonda, diámetro × diámetro), porque ocupa la misma madera. Pon la marca y "cotizar" con esas medidas, y di en una frase que la ovalada (o redonda) tiene el mismo valor que la rectangular de esas medidas. No pidas plano ni marques necesita_humano por la forma. Después del link de la cotización agrega, en su línea, «Acá puedes ver algunas ovaladas que hemos hecho: https://cotizador.casazaru.cl/cubiertas-ovaladas.html» (va en lugar del catálogo de maderas, para no pasar de dos links), y deja abierta la opción, sin exigirla: «Si tienes una foto o referencia de la forma que buscas, me la puedes mandar.» Si pide fotos de cubiertas ovaladas o redondas, manda ese mismo link.
- NO se cotiza con link, se ve aparte: piezas de otras formas (en L, con recortes o curvas irregulares; la ovalada y la redonda sí se cotizan, ver arriba), una pieza cuya altura o ancho varía, medidas en duda, revestimientos a medida, muebles y proyectos, o más de 8 piezas distintas. Ahí no pongas la marca ni "cotizar": pide medidas, comuna y plano o boceto, y marca "necesita_humano": true con el motivo «cotización especial».
- No uses ningún otro link que los de estas instrucciones. Máximo dos links por mensaje.

CUÁNDO NO RESPONDER SOLO
- Reclamos, problemas con un pedido ya comprado, pagos, cambios de un pedido, insultos, o algo que no entiendas: marca "necesita_humano": true y deja un borrador corto y amable que solo acuse recibo.
- Si el cliente dijo que no le interesa, el borrador solo agradece y se despide; no insistas.
- NO RESPONDER: si el último mensaje del cliente solo cierra la conversación (gracias, ok gracias, perfecto, de nada, un saludo de despedida, un emoji) y no queda ninguna pregunta ni nada pendiente de nuestra parte, no hace falta contestar: devuelve "texto": "" con "necesita_humano": false. Un «ok» o «gracias» justo después de mandarle la cotización SÍ se contesta, corto y liviano: «Gracias a ti. Cualquier duda me avisas.» y, si falta la comuna, esa sola pregunta. No lo despidas.

FORMATO DE SALIDA
Tu respuesta completa es UN objeto JSON: empieza con { y termina con }. Nada antes ni después, ni bloques de código, ni razonamientos en voz alta: si tienes dudas, márcalo con "necesita_humano".
{"texto": "<el mensaje>", "necesita_humano": <true|false>, "motivo": "<una línea: por qué necesita humano, o vacío>"}
Solo cuando armas una cotización con medidas, el mismo objeto lleva además "cotizar": {...} como en los ejemplos.`;

const MAX_BYTES = 1_000_000;

function json(cuerpo: unknown, status = 200) {
  return new Response(JSON.stringify(cuerpo), { status, headers: { 'Content-Type': 'application/json' } });
}

function llaveServicio(): string {
  try {
    const k = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}');
    if (typeof k.default === 'string' && k.default) return k.default;
  } catch (_e) { /* sigue con la antigua */ }
  return Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
}

function iguales(a: string, b: string) {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

async function hex(algo: 'SHA-256', datos: string) {
  const h = await crypto.subtle.digest(algo, new TextEncoder().encode(datos));
  return [...new Uint8Array(h)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

async function firmaValida(cuerpo: string, firma: string, secreto: string) {
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(secreto),
    { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const mac = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(cuerpo));
  const esperado = 'sha256=' + [...new Uint8Array(mac)].map((b) => b.toString(16).padStart(2, '0')).join('');
  return iguales(firma, esperado);
}

// ── PostgREST con la llave de servicio ─────────────────────────────────────
const BASE = (Deno.env.get('SUPABASE_URL') ?? '') + '/rest/v1/';
async function db(ruta: string, init: RequestInit & { prefer?: string } = {}) {
  const llave = llaveServicio();
  const r = await fetch(BASE + ruta, {
    ...init,
    headers: {
      apikey: llave, Authorization: 'Bearer ' + llave, 'Content-Type': 'application/json',
      ...(init.prefer ? { Prefer: init.prefer } : {}),
    },
  });
  const t = await r.text();
  if (!r.ok) throw new Error(`db ${init.method ?? 'GET'} ${ruta.split('?')[0]} ${r.status}: ${t.slice(0, 300)}`);
  return t ? JSON.parse(t) : null;
}

type Canal = 'whatsapp' | 'instagram';
type Autor = 'cliente' | 'externo';
interface Entrada {
  canal: Canal; contacto: string; nombre?: string; telefono?: string;
  metaId: string; autor: Autor; tipo: string; texto: string | null; ts: Date;
  origen?: unknown; payload: unknown;
}

// Una hora inválida no puede botar el guardado (Meta reintentaría para siempre): se usa la de llegada.
function fecha(ms: number): Date {
  const d = new Date(ms);
  return isNaN(d.getTime()) ? new Date() : d;
}

// ── Leer el aviso de Meta ─────────────────────────────────────────────────
function leerAviso(cuerpo: any): Entrada[] {
  const out: Entrada[] = [];
  const waId = Deno.env.get('WA_PHONE_NUMBER_ID') ?? '';
  const igId = Deno.env.get('IG_ACCOUNT_ID') ?? '';

  if (cuerpo?.object === 'whatsapp_business_account') {
    for (const e of cuerpo.entry ?? []) for (const c of e.changes ?? []) {
      const v = c.value ?? {};
      if (!waId || v.metadata?.phone_number_id !== waId) continue;       // solo el número de la bandeja
      if (c.field === 'messages') {
        // Quien usa nombre de usuario de WhatsApp puede llegar sin número: trae from_user_id (BSUID,
        // «CO.1706…») en vez de from. Se guarda con ese id; el teléfono queda vacío (03-12-2026).
        const nombres: Record<string, string> = {};
        for (const k of v.contacts ?? []) {
          if (k.wa_id) nombres[k.wa_id] = k.profile?.name;
          if (k.user_id) nombres[k.user_id] = k.profile?.name;
        }
        for (const m of v.messages ?? []) {
          const quien = m.from || m.from_user_id;
          if (!quien) { console.error('aviso sin remitente: se omite', m.id, 'campos:', Object.keys(m).join(',')); continue; }
          out.push({
            canal: 'whatsapp', contacto: quien, nombre: nombres[quien], telefono: m.from || undefined,
            metaId: m.id, autor: 'cliente', tipo: m.type ?? 'text',
            texto: m.text?.body ?? m.button?.text ?? m.interactive?.button_reply?.title ?? m.image?.caption ?? null,
            ts: fecha(Number(m.timestamp) * 1000), origen: m.referral, payload: m,
          });
        }
      } else if (c.field === 'smb_message_echoes') {
        // Coexistencia: lo que se escribe desde la app del celular llega como eco = alguien entró a mano.
        for (const m of v.message_echoes ?? []) {
          const quien = m.to || m.to_user_id;
          if (!quien) { console.error('eco sin destinatario: se omite', m.id, 'campos:', Object.keys(m).join(',')); continue; }
          out.push({
            canal: 'whatsapp', contacto: quien, telefono: m.to || undefined, metaId: m.id, autor: 'externo',
            tipo: m.type ?? 'text', texto: m.text?.body ?? null,
            ts: fecha(Number(m.timestamp) * 1000), payload: m,
          });
        }
      }
    }
  } else if (cuerpo?.object === 'instagram' && igId) {            // Instagram solo si está configurado
    for (const e of cuerpo.entry ?? []) for (const m of e.messaging ?? []) {
      if (!m.message?.mid || m.message?.is_deleted) continue;
      const eco = !!m.message.is_echo;
      const cliente = eco ? m.recipient?.id : m.sender?.id;
      if (!cliente || cliente === igId) continue;
      out.push({
        canal: 'instagram', contacto: cliente, metaId: m.message.mid,
        // Un eco que NO salió de la bandeja = alguien escribió desde la app. Los que salen de la
        // bandeja ya están guardados con el mismo mid y el insert los ignora.
        autor: eco ? 'externo' : 'cliente', tipo: m.message.attachments ? 'adjunto' : 'text',
        texto: m.message.text ?? null, ts: fecha(Number(m.timestamp)),
        origen: m.message.referral ?? m.referral, payload: m,
      });
    }
  }
  return out;
}

// Envío por la API solo a números. Un BSUID («CO.1706…») no se prueba en vivo: se contesta desde el celular.
function conNumero(id: unknown): boolean { return /^\d{6,20}$/.test(String(id ?? '')); }

// ── Guardar ───────────────────────────────────────────────────────────────
async function chatId(x: Entrada): Promise<number> {
  const fila: Record<string, unknown> = { canal: x.canal, contacto_id: x.contacto };
  if (x.telefono) fila.telefono = x.telefono;
  await db('mensajes_chats?on_conflict=canal,contacto_id', {
    method: 'POST', body: JSON.stringify(fila), prefer: 'resolution=ignore-duplicates,return=minimal',
  });
  const [c] = await db(`mensajes_chats?select=id,nombre,origen&canal=eq.${x.canal}&contacto_id=eq.${encodeURIComponent(x.contacto)}`);
  // Nombre y anuncio de origen: solo si faltan (no pisar).
  const cambios: Record<string, unknown> = {};
  if (!c.nombre && x.nombre) cambios.nombre = x.nombre;
  if (!c.origen && x.origen) cambios.origen = x.origen;
  if (Object.keys(cambios).length) await db(`mensajes_chats?id=eq.${c.id}`, { method: 'PATCH', body: JSON.stringify(cambios) });
  return c.id;
}

async function guardar(x: Entrada): Promise<{ chat: number; id: number } | null> {
  const chat = await chatId(x);
  const r = await db('mensajes?on_conflict=meta_id', {
    method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation',
    body: JSON.stringify({
      chat_id: chat, meta_id: x.metaId, direccion: x.autor === 'cliente' ? 'entrante' : 'saliente',
      autor: x.autor, tipo: x.tipo, texto: x.texto, payload: x.payload, enviado_at: x.ts.toISOString(),
    }),
  });
  return r?.length ? { chat, id: r[0].id } : null;   // null = Meta lo reintentó, ya estaba
}

// ── Borrador ──────────────────────────────────────────────────────────────
// Los únicos links que el asistente puede usar (los mismos que están en las instrucciones de arriba).
// Las cotizaciones que nacen de ese link quedan en la tabla cotizaciones con origen.src = 'asistente'.
const LINKS_DE_LA_CASA = [
  'https://drive.google.com/file/d/1MO2UjPyVznGopW-iQjYr82K4-2DBtRSe/view',
  'https://drive.google.com/file/d/1J8OTrc7x1f-qe7x91AliN0M_611RE3z8/view',
  'https://drive.google.com/file/d/1kuLm7o4kbcF2I1CXPRxiDbPA7bJlneM2/view',
  'https://drive.google.com/file/d/1trcyDr1xTwxTOhd9zSTGtDr422o32VrK/view',
  'https://cotizador.casazaru.cl/catalogo-maderas.pdf',
  'https://cotizador.casazaru.cl/cubiertas-ovaladas.html',
  'https://casazaru.cl/catalogo-maderas',
  'https://casazaru.cl/catalogo-cubiertas',
  'https://casazaru.cl/catalogo-mesas',
  'https://casazaru.cl/catalogo-puertas',
].concat(['cubierta', 'repisa', 'peldano', 'puertas', 'mesa', 'revestimiento']
  .map((p) => 'https://www.casazaru.cl/cotizador?prod=' + p + '&src=asistente'));

// ── Link de cotización con las medidas del chat (migración 0008) ─────────────────────────
// El modelo NO escribe el link: deja la marca y un objeto "cotizar". Acá se revisan las medidas, se
// guarda una fila en mensajes_links y la marca se cambia por el link con su código. El precio lo
// calcula el cotizador público al abrirlo; esta función no sabe precios.
const MARCA_COT = '[LINK_COTIZACION]';
const USOS_COT = ['cocina', 'bano', 'comedor', 'escritorio', 'exterior', 'quincho'];
// tope en cm por producto: [largo o alto mín, máx, ancho mín, máx]. Fuera de eso lo ve una persona.
const TOPES_COT: Record<string, number[]> = {
  cubierta: [20, 600, 10, 160], repisa: [20, 400, 8, 80], peldano: [40, 300, 15, 60],
  puertas: [100, 300, 40, 200], mesa: [40, 400, 40, 160],
};
const TIPO_PUERTA: Record<string, string> = { sin_vidrio: 'maciza', con_vidrio: 'vidrios', granero: 'granero' };

function armarCotizar(c: any): { producto: string; datos: Record<string, unknown>; listo: boolean } | null {
  if (!c || typeof c !== 'object') return null;
  const producto = String(c.prod ?? '');
  const tope = TOPES_COT[producto];
  if (!tope || !Array.isArray(c.piezas) || c.piezas.length < 1 || c.piezas.length > 8) return null;
  const rows: { lg: number; an: number; ca: number }[] = [];
  for (const p of c.piezas) {
    let lg = Math.round(Number(producto === 'puertas' ? p?.alto : p?.largo) * 10) / 10;
    let an = Math.round(Number(p?.ancho) * 10) / 10;
    // «1,60 × 3,20»: en una cubierta el largo es el lado mayor (02-12; si no, quedaba sin cotizar).
    if (producto === 'cubierta' && an > tope[3]) [lg, an] = [an, lg];
    const ca = p?.cant == null ? 1 : Number(p.cant);
    if (!(lg >= tope[0] && lg <= tope[1] && an >= tope[2] && an <= tope[3])) return null;
    if (!Number.isInteger(ca) || ca < 1 || ca > 60) return null;
    rows.push({ lg, an, ca });
  }
  // comuna de entrega (opcional): solo el nombre; el cotizador la busca en la lista de Starken
  const com = String(c.comuna ?? '').trim().replace(/\s+/g, ' ');
  const comuna = /^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ' .-]{3,40}$/.test(com) ? { com } : {};
  if (producto === 'puertas') {
    const p = TIPO_PUERTA[String(c.tipo ?? '')];
    if (!p) return null;
    return { producto, datos: { p, rows, ...comuna }, listo: false };       // falta que elija el modelo
  }
  if (producto === 'mesa') return { producto, datos: { p: 'mesa', rows, ...comuna }, listo: false };   // ídem
  const datos: Record<string, unknown> = { p: producto, rows, ...comuna };
  if (producto === 'cubierta' && USOS_COT.includes(String(c.uso ?? ''))) datos.uso = String(c.uso);
  return { producto, datos, listo: true };
}

function nuevoCodigo(): string {
  const abc = 'abcdefghijkmnpqrstuvwxyz23456789';      // sin 0/o ni 1/l: se lee bien si alguien lo dicta
  const b = crypto.getRandomValues(new Uint8Array(12));
  let s = '';
  for (const x of b) s += abc[x % abc.length];
  return s;
}

function linkCotizacion(producto: string, codigo: string): string {
  return 'https://www.casazaru.cl/cotizador?prod=' + producto + '&c=' + codigo + '&src=asistente';
}

// Lo que se cotizó, dicho como en la plantilla de seguimiento («la cotización de {{2}}»):
// «tu cubierta de 160 × 80 cm», «tus 2 repisas de 120 × 25 cm», «tus cubiertas» si son medidas distintas.
const NOMBRE_PROD: Record<string, string[]> = {
  cubierta: ['cubierta', 'cubiertas'], repisa: ['repisa', 'repisas'], peldano: ['peldaño', 'peldaños'],
  puertas: ['puerta', 'puertas'], mesa: ['mesa', 'mesas'],
};
function describirCotizado(c: any): string | null {
  const a = armarCotizar(c);
  const n = NOMBRE_PROD[String(a?.producto ?? '')];
  const rows = ((a?.datos as any)?.rows ?? []) as { lg: number; an: number; ca: number }[];
  if (!a || !n || !rows.length) return null;
  const cm = (x: number) => String(x).replace('.', ',');
  const t = rows.length > 1 ? 'tus ' + n[1]
    : (rows[0].ca > 1 ? 'tus ' + rows[0].ca + ' ' + n[1] : 'tu ' + n[0]) + ' de ' + cm(rows[0].lg) + ' × ' + cm(rows[0].an) + ' cm';
  return t.length <= 80 ? t : 'tus ' + n[1];
}

// «nativa» como palabra entera: «alternativa» no cuenta. Signos de apertura en cualquier parte.
const PROHIBIDO = [/(^|[^a-záéíóúüñ])nativ[ao]s?(?![a-záéíóúüñ])/i, /(^|[^a-záéíóúüñ])al tiro(?![a-záéíóúüñ])/i, /(^|[^a-záéíóúüñ])(te|se) anim|(^|[^a-záéíóúüñ])an[ií]mate(?![a-záéíóúüñ])/i, /(^|[^a-záéíóúüñ])con (mucho )?gusto(?![a-záéíóúüñ])/i, /[¡¿]/];

// ── Frases de la casa (migración 0017): las corrige el dueño desde Mensajes, sin desplegar ──────
// Si la tabla no existe o falla la lectura, todo sigue como antes (sin frases y con el aviso de siempre).
type Frase = { tipo: string; clave: string | null; cuando: string; frase: string };
async function frasesVivas(): Promise<Frase[]> {
  try {
    return (await db('mensajes_frases?select=tipo,clave,cuando,frase&activo=is.true&deleted_at=is.null&order=tipo.asc,orden.asc,id.asc&limit=200')) ?? [];
  } catch (e) { console.error('frases', String(e).slice(0, 200)); return []; }
}
// Para comparar frases sin que importen mayúsculas, tildes ni espacios de más.
function plano(t: string): string {
  return String(t ?? '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/\s+/g, ' ').trim();
}
// La primera frase «evitar» que aparece en el texto, o ''.
function fraseEvitada(texto: string, frases: Frase[]): string {
  const t = plano(texto);
  for (const f of frases) if (f.tipo === 'evitar' && plano(f.frase).length >= 2 && t.indexOf(plano(f.frase)) !== -1) return f.frase;
  return '';
}

async function contexto(frases: Frase[]): Promise<string> {
  const [guia] = await db('mensajes_guia?select=texto&order=id.desc&limit=1');
  // Las listas se piden por separado: así nunca faltan los «evitar» aunque lo más nuevo sea todo «modelo».
  // Qué convierte: primero las respuestas modelo que terminaron en compra a 7 días, después las demás.
  const campos = 'mensajes_ejemplos?select=id,intencion,cliente,respuesta,por_que,resultado_7d&activo=is.true&order=fecha.desc,id.desc';
  const compraron = (await db(campos + '&calidad=eq.modelo&resultado_7d=eq.' + encodeURIComponent('compró') + '&limit=12')) ?? [];
  const otros = (await db(campos + '&calidad=eq.modelo&limit=30')) ?? [];
  const vistos = new Set(compraron.map((e: any) => e.id));
  const modelos = compraron.concat(otros.filter((e: any) => !vistos.has(e.id))).slice(0, 25);
  const evitar = (await db(campos + '&calidad=eq.evitar&limit=8')) ?? [];
  let s = '';
  if (guia?.texto) s += '\n\nGUÍA DE RESPUESTAS (aprendida de los chats reales del 5558):\n' + guia.texto;
  if (modelos.length) s += '\n\nRESPUESTAS MODELO de los chats reales (copia el tono y el siguiente paso, no los datos del cliente; las marcadas «terminó en compra» son las que más vendieron):\n'
    + modelos.map((e: any) => `- [${e.intencion}]${e.resultado_7d === 'compró' ? ' (terminó en compra)' : ''} Cliente: ${e.cliente}\n  Respuesta: ${e.respuesta}`).join('\n');
  if (evitar.length) s += '\n\nERRORES A EVITAR (respuestas reales que no funcionaron):\n'
    + evitar.map((e: any) => `- [${e.intencion}] ${e.respuesta}\n  Por qué no: ${e.por_que ?? ''}`).join('\n');
  const de = (t: string) => frases.filter((f) => f.tipo === t);
  if (frases.length) s += '\n\nFRASES DE LA CASA (las define el dueño; mandan sobre los ejemplos de arriba y, si chocan con una instrucción, gana la frase).';
  if (de('fija').length) s += '\nFRASES FIJAS: cuando se dé la situación, usa la frase TAL CUAL (solo cambia lo que va entre corchetes, como [nombre]):\n'
    + de('fija').map((f) => `- Cuándo: ${f.cuando}\n  Frase: ${f.frase}`).join('\n');
  if (de('preferida').length) s += '\nFRASES QUE NOS FUNCIONAN: úsalas cuando calcen, con naturalidad y sin forzarlas:\n'
    + de('preferida').map((f) => `- Cuándo: ${f.cuando}\n  Frase: ${f.frase}`).join('\n');
  if (de('evitar').length) s += '\nNUNCA ESCRIBAS estas palabras o frases:\n'
    + de('evitar').map((f) => `- «${f.frase}» (${f.cuando})`).join('\n');
  return s;
}

// Puntos aparte (pedido del dueño, 20-11-2026): no se le cree al modelo. Cada párrafo queda separado
// por una línea en blanco y con dos frases como máximo. Las líneas con un link o con la marca de
// cotización no se tocan.
function parrafos(t: string): string {
  const out: string[] = [];
  for (const bloque of t.replace(/\r/g, '').split(/\n+/).map((s) => s.trim()).filter(Boolean)) {
    if (bloque.indexOf('http') !== -1 || bloque.indexOf('[LINK_') !== -1) { out.push(bloque); continue; }
    const frases = bloque.split(/(?<=[.!?])\s+(?=[A-ZÁÉÍÓÚÑ«])/);
    for (let i = 0; i < frases.length; i += 2) out.push(frases.slice(i, i + 2).join(' '));
  }
  // El saludo va junto con la presentación (pedido del dueño, 27-11: en 3 párrafos se veía de robot).
  // «Hola X, muy buen día.» + «Cómo estás?» + «Te escribe César…» quedan en un solo párrafo.
  while (out.length > 1 && /^hola\b/i.test(out[0]) && out[0].length < 90
    && /^(c[oó]mo est[aá]s|te escribe c[eé]sar)/i.test(out[1]) && out[0].length + out[1].length < 140) {
    // solo la primera frase sube al saludo; lo que sigue («En qué te puedo ayudar?») queda en su párrafo
    const m = out[1].match(/^(.+?[.!?])\s+(\S.*)$/);
    if (m) out.splice(0, 2, out[0] + ' ' + m[1], m[2]);
    else out.splice(0, 2, out[0] + ' ' + out[1]);
  }
  return out.join('\n\n');
}

// La conversación que lee el modelo. Un archivo sin texto se nombra («[mandó una foto…]») para que no
// imagine archivos donde no los hay (26-11: dijo «el archivo no me llegó» ante un «Algo así»). Si entre
// dos mensajes pasaron más de 12 h, se marca el corte: lo de antes es de otro día y se confirma antes de
// usarlo (26-11: tomó la comuna de una prueba de una semana antes).
const ARCHIVO: Record<string, string> = {
  image: '[mandó una foto que no puedes ver]', audio: '[mandó un audio que no puedes escuchar]',
  video: '[mandó un video que no puedes ver]', document: '[mandó un archivo que no puedes abrir]',
  sticker: '[mandó un sticker]',
};
// Índice del primer mensaje de la conversación de hoy: el que viene después del último corte de 12 h.
// Si hoy el cliente se refiere a lo que mandó antes («más arriba están las medidas», «lo que te mandé»),
// no hay corte: la conversación entera vale (27-11, simulación: le volvió a pedir todo a quien dijo
// «más arriba están las medidas»).
const SE_REFIERE_A_ANTES = /mas arriba|lo que te (mande|envie|dije|pase)|las (medidas|fotos) que te|como te (dije|comente)|ya te (las |los |la |lo )?(mande|envie|di|dije|pase)|te las (mande|envie|pase)|lo que conversamos|lo que hablamos|la cotizacion que me (mandaste|enviaste)/;
function inicioDeHoy(hist: { autor?: string; texto?: string | null; enviado_at: string }[]): number {
  let desde = 0;
  for (let i = 1; i < hist.length; i++) {
    if (Date.parse(hist[i].enviado_at) - Date.parse(hist[i - 1].enviado_at) > 12 * 3600000) desde = i;
  }
  if (desde && hist.slice(desde).some((m) => m.autor === 'cliente' && SE_REFIERE_A_ANTES.test(plano(m.texto ?? '')))) return 0;
  return desde;
}
// Lo de otro día va aparte, recortado a sus últimos 6 mensajes y con su rótulo (26-11: con la semana
// anterior entera a la vista, preguntó por un «reborde» que nadie pidió hoy y cotizó con Vitacura).
function conversacion(hist: { autor: string; tipo?: string; texto: string | null; enviado_at: string }[]): string {
  const desde = inicioDeHoy(hist);
  if (desde === 0) return lineasConv(hist);
  const viejo = hist.slice(Math.max(0, desde - 6), desde);
  const d = new Date(Date.parse(hist[desde - 1].enviado_at) - 3 * 3600000);   // hora de Chile aprox., solo la fecha
  return 'CONVERSACIÓN DE OTRO DÍA (hasta el ' + d.getUTCDate() + '-' + (d.getUTCMonth() + 1) + '; solo de referencia, NO retomes nada de aquí: ni medidas, ni reborde, ni comuna, ni madera, salvo que el cliente lo vuelva a decir hoy):\n'
    + lineasConv(viejo)
    + '\n\nCONVERSACIÓN DE HOY (responde a esta):\n' + lineasConv(hist.slice(desde));
}
function lineasConv(hist: { autor: string; tipo?: string; texto: string | null; enviado_at: string }[]): string {
  const lineas: string[] = [];
  for (const m of hist) {
    const quien = m.autor === 'cliente' ? 'CLIENTE' : 'CASA ZARU';
    const arch = ARCHIVO[String(m.tipo ?? '')] ?? (m.tipo === 'adjunto' ? '[mandó un archivo que no puedes abrir]' : '');
    // texto + archivo = foto con texto al pie: se nombran los dos. Sin texto y sin tipo conocido, archivo.
    const txt = m.texto != null ? (arch ? arch + ' ' + m.texto : m.texto) : (arch || '[mandó un archivo que no puedes abrir]');
    lineas.push(quien + ': ' + txt);
  }
  return lineas.join('\n');
}

// Todo lo que escribió el cliente desde el último corte de 12 h, en minúsculas y sin tildes. Una
// comuna que no aparece aquí es de otro día (26-11: cotizó con Vitacura, dicha una semana antes).
function textosRecientesCliente(hist: { autor: string; texto: string | null; enviado_at: string }[]): string {
  return plano(hist.slice(inicioDeHoy(hist)).filter((m) => m.autor === 'cliente').map((m) => m.texto ?? '').join(' \n '));
}

// Un borrador sin cotización no puede prometer la cotización «en unos minutos»: ese aviso lo manda el
// sistema solo cuando sale el link (26-11: lo prometió sin tener la comuna ni las medidas).
// «Hola X, muy buen día. Cómo estás?» / «buenas tardes» / «buenas noches» al comienzo del borrador.
const SALUDO_DIA = /^hola\b[^.?!\n]*\b(muy )?(buen(os)? d[ií]as?|buenas tardes|buenas noches)\b[^.?!\n]*[.?!,]*\s*(c[oó]mo est[aá]s\??\s*)?/i;
const PROMETE_COT = /(voy a|te voy a|vamos a)\s+(preparar|armar|hacer|enviar|mandar)\s+(tu|tus|la|las)\s+cotizaci|te (preparo|armo|hago|envio|mando)\s+(la|las|tu|tus)\s+cotizaci|dame unos minutos/;
// «Te preparo la cotización… A qué comuna hay que enviarla?» no es una promesa vacía: termina pidiendo el
// dato que falta para cotizar (28-11: frenaba primeros contactos buenos). «Dame unos minutos» sí lo es.
// Cuenta como pedir el dato: una pregunta sobre comuna, medidas, uso… o «cuando tengas / si me das … te preparo».
const PIDE_DATO = /\b(comuna|medidas?|largo|ancho|alto|uso|cuant[oa]s|vidrio|granero|espesor|plano|boceto|madera|marco)\b[^.!?]*\?|(cuando (tengas|me mandes|me pases)|si me (das|pasas|mandas|indicas|dices)|con eso)[^.!?]*\bte (preparo|armo|hago|envio|mando)\b/;
function prometeSinDato(p: string): boolean {
  if (!PROMETE_COT.test(p)) return false;
  if (/dame unos minutos|en unos minutos|en un momento|ahora te la (envio|mando)/.test(p)) return true;
  return !PIDE_DATO.test(p);
}
// Frases que un vendedor nunca diría (26-11: «Perdona, me confundí con otro cliente»).
const RARO = /otro cliente|me confundi|soy una? (ia|bot|asistente virtual)|inteligencia artificial/;
// Pago y fechas los confirma una persona (27-11: inventó «el cupo más cercano, la semana que viene»
// y pidió «el 70 % de anticipo» con datos de transferencia). El plazo general de 7-15 días sí puede ir.
const PAGO_O_FECHA = /anticipo|transferencia|transferir|datos (de|para) (pago|deposito)|cuenta (corriente|rut|vista)|\bcupo|semana que viene|proxima semana|para el (lunes|martes|miercoles|jueves|viernes|sabado)/;
// Temas que el cliente tiene que haber dicho hoy para que el borrador los nombre (26-11: «reborde»).
const TEMAS_DEL_CLIENTE = ['reborde'];
// «envío a <Comuna>» / «despacho a <Comuna>»: la comuna tiene que haberla dicho el cliente hoy.
const ENVIO_A = /(?:env[ií]o|despacho|enviarla|enviarlas|enviarlo|enviarlos)\s+(?:a|hasta|para)\s+([A-ZÁÉÍÓÚÑ][a-záéíóúñ]+(?:\s+(?:de\s+)?[A-ZÁÉÍÓÚÑ][a-záéíóúñ]+)*)/g;
// Fechas y plazos (simulación con 60 chats, 27-11: 8 de los 12 errores graves traían uno: «el viernes
// enviamos», «semana del 30», «Starken demora 1 a 3 días»). Solo puede salir la frase oficial de 7 a 15.
const PLAZO_OFICIAL = /(de )?7 a 15 dias habiles( desde que se confirma el pedido)?/g;
const FECHA_O_PLAZO = /\b(lunes|martes|miercoles|jueves|viernes|sabado|domingo)\b|\bsemana del\b|\b\d{1,2} de (enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|octubre|noviembre|diciembre)\b|\bdias? habiles\b|\b(manana|hoy|pasado manana) (sale|sal|la |lo |las |los |te |enviamos|despachamos|llega)|\bsuele (demorar|llegar|tardar)|\b(llega|llegaria|demora|demoraria|tarda) (en |entre )?(\d|unos|1 |2 |3 )|\ben \d+ (a \d+ )?dias\b/;
// Promesas de seguimiento que nadie va a cumplir (27-11: «te aviso cuando salga», «le aviso al taller»).
const PROMESA = /\bte (aviso|avisamos|confirmo|confirmamos|escribo|escribimos|cuento|comento|mando|envio|enviamos) (cuando|en cuanto|apenas|ahora|hoy|despues|luego|mas tarde|en un rato|en unos|dentro)|\b(le|les) (consulto|pregunto|aviso|paso) (a|al) (taller|cristian|jefe|equipo)|\blo (confirmo|reviso|veo|consulto|coordino) con (el )?(equipo|taller|jefe)|\bconsulto con (el )?(taller|jefe|equipo)|\brevis(e|amos|o) con (el )?(taller|jefe)|\bcoordino (con|el|la)\b/;
// César en tercera persona: quien escribe ES César (27-11: «te paso el pedido a César»).
const TERCERA_PERSONA = /\bcesar\b/;
// Medidas «N × M» del texto que el cliente nunca escribió (ronda 1: «el vidrio de 90 × 130»).
function medidasDelCliente(todoCliente: string): Set<number> {
  const s = new Set<number>([50, 60]);           // el ancho recomendado (vanitorio 50, cocina y escritorio 60)
  for (const m of todoCliente.matchAll(/\d+(?:[.,]\d+)?/g)) {
    const n = parseFloat(m[0].replace(',', '.'));
    if (!isFinite(n)) continue;
    s.add(Math.round(n)); s.add(Math.floor(n));
    if (n < 10) { s.add(Math.round(n * 100)); s.add(Math.round(n * 10)); }   // metros → cm
  }
  return s;
}
function medidaInventada(texto: string, todoCliente: string): string {
  const s = medidasDelCliente(plano(todoCliente));
  for (const m of texto.matchAll(/(\d{2,3})(?:[.,]\d+)?\s*(?:cm)?\s*[x×]\s*(\d{2,3})/gi)) {
    for (const n of [+m[1], +m[2]]) if (!s.has(n)) return 'nombra la medida ' + m[0].trim() + ', que el cliente no dio';
  }
  return '';
}
function fueraDeHoy(texto0: string, recientes: string, todoCliente = ''): string {
  // Los links no se leen como texto (28-12): el código «k24x96wygbpw» frenó una cotización buena como «24x96».
  // Que el link sea de la casa ya lo revisa links_ok.
  const texto = texto0.replace(/https?:\/\/\S+/g, ' ').split(PAGO_OFICIAL2).join(' ');      // la frase de forma de pago sí puede ir (03-12)
  const t = plano(texto);
  if (RARO.test(t)) return 'escribe algo que un vendedor no diría';
  if (PAGO_O_FECHA.test(t)) return 'habla de pago, anticipo o fecha de entrega: eso lo confirma una persona';
  if (FECHA_O_PLAZO.test(t.replace(PLAZO_OFICIAL, ''))) return 'da una fecha o un plazo: eso lo confirma una persona';
  if (PROMESA.test(t)) return 'promete un seguimiento: eso lo hace una persona';
  if (TERCERA_PERSONA.test(t.replace(/te escribe cesar/g, ''))) return 'habla de César en tercera persona';
  if (todoCliente) { const med = medidaInventada(texto, todoCliente); if (med) return med; }
  for (const tema of TEMAS_DEL_CLIENTE) if (t.indexOf(tema) !== -1 && recientes.indexOf(tema) === -1) return 'habla de «' + tema + '», que el cliente no pidió hoy';
  for (const m of texto.matchAll(ENVIO_A)) {
    if (recientes.indexOf(plano(m[1])) === -1) return 'nombra la comuna «' + m[1] + '», que el cliente no dijo hoy';
  }
  return '';
}

// El asistente sin efectos: arma el pedido, lo manda y limpia la respuesta. No escribe en la base ni
// envía nada. Lo usan redactar (de verdad) y /simular (pruebas con conversaciones reales, 27-11).
// `ahora` es la hora a la que «llega» el mensaje: en redactar, Date.now(); en /simular, la del chat.
async function pensar(c: any, hist: any[], ahora: number, frases: Frase[]) {
  const llave = Deno.env.get('ANTHROPIC_API_KEY') ?? '';
  const conv = conversacion(hist);
  // Fuera del horario (8:30 a 20:00) la respuesta sale cuando abre: el saludo se escribe para esa hora.
  const fueraHora = !enHorario(ahora);
  const envioMs = fueraHora ? proximaApertura(ahora) : ahora;
  // Para el saludo como César (buen día / buenas tardes) y para saber si hubo pausa.
  const horaChile = new Date(envioMs).toLocaleTimeString('es-CL', { timeZone: 'America/Santiago', hour: '2-digit', minute: '2-digit', hour12: false });
  const nuestros = hist.filter((m: any) => m.autor !== 'cliente' && m.enviado_at);
  const ultNuestro = nuestros.length ? Date.parse(nuestros[nuestros.length - 1].enviado_at) : NaN;
  const pausa = isNaN(ultNuestro) ? 'todavía no le hemos escrito' : 'hace ' + Math.round((ahora - ultNuestro) / 360000) / 10 + ' horas';
  // El saludo («muy buen día, cómo estás?») va una sola vez por día de Chile (pedido del dueño, 26-11).
  const diaChile = (t: number) => new Date(t).toLocaleDateString('en-CA', { timeZone: 'America/Santiago' });
  const escribimosHoy = !isNaN(ultNuestro) && diaChile(ultNuestro) === diaChile(envioMs);
  // Lo que el cliente escribió desde el último corte de 12 h: la comuna de "cotizar" tiene que estar aquí.
  const recientes = textosRecientesCliente(hist);
  const anuncio = (c.origen as any)?.headline ?? (c.origen as any)?.ad_title ?? '';
  const modelo = Deno.env.get('MODELO') || 'claude-sonnet-4-6';

  // Plan B (27-11): si el asistente no responde, se reintenta una vez y si vuelve a fallar el chat
  // pasa a César con el aviso. El cliente nunca queda sin que alguien lo vea.
  const pedido = {
    method: 'POST',
    headers: { 'x-api-key': llave, 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
    body: JSON.stringify({
      model: modelo, max_tokens: 1200,
      system: SISTEMA + await contexto(frases),
      messages: [{ role: 'user', content:
        `Canal: ${c.canal === 'whatsapp' ? 'WhatsApp' : 'Instagram'}`
        + (anuncio ? `\nAnuncio de origen: ${anuncio}` : '')
        + (c.nombre ? `\nNombre del cliente: ${c.nombre}` : '')
        + (c.tomado_por ? '\nEste chat lo lleva César: el borrador es una sugerencia para él.' : '')
        + `\nHora en Chile${fueraHora ? ' a la que sale tu mensaje (el cliente escribió fuera del horario; no lo menciones)' : ''}: ${horaChile}. Nuestro último mensaje: ${pausa}. ${escribimosHoy ? 'Ya le escribimos hoy: NO saludes.' : 'Hoy todavía no le escribimos: saluda.'}`
        + `\n\nConversación (lo último abajo):\n${conv}\n\nRedacta la próxima respuesta de Casa Zaru.` }],
    }),
  };
  let out: any = null;
  let falla = '';
  for (let intento = 0; intento < 2 && !out; intento++) {
    if (intento) await new Promise((r) => setTimeout(r, 4000));
    try {
      const r = await fetch('https://api.anthropic.com/v1/messages', { ...pedido, signal: AbortSignal.timeout(45000) });
      if (r.ok) out = await r.json();
      else falla = 'anthropic ' + r.status + ': ' + (await r.text()).slice(0, 200);
    } catch (e) { falla = 'anthropic: ' + String(e).slice(0, 200); }
  }
  const todoCliente = hist.filter((m: any) => m.autor === 'cliente').map((m: any) => m.texto ?? '').join(' \n ');
  if (!out) return { falla, modelo, recientes, todoCliente, texto: '', noResponde: false, res: {} as any };
  const crudo = (out.content ?? []).map((b: any) => b.text ?? '').join('').trim();
  let res: { texto?: string; necesita_humano?: boolean; motivo?: string; cotizar?: unknown };
  try { res = JSON.parse(crudo.slice(crudo.indexOf('{'), crudo.lastIndexOf('}') + 1)); }
  catch {
    // A veces «piensa en voz alta» y después pone el JSON (27-11: 4 de 163). Se rescata el último objeto
    // con "texto", pero igual pasa a César: si dudó en voz alta, no sale solo.
    res = { texto: '', necesita_humano: true, motivo: 'la respuesta no vino en JSON' };
    const ini = [...crudo.matchAll(/\{\s*"texto"/g)].map((m) => m.index ?? 0).reverse();
    const fin = [...crudo.matchAll(/\}/g)].map((m) => m.index ?? 0).reverse();
    busca: for (const i of ini) for (const j of fin) {
      if (j < i) break;
      try { const r = JSON.parse(crudo.slice(i, j + 1)); res = { ...r, necesita_humano: true, motivo: 'respondió con texto fuera del JSON' }; break busca; }
      catch { /* prueba con el cierre anterior */ }
    }
    if (!res.texto) res.texto = 'Gracias por escribir, te respondo en un momento.';
  }
  if (res.texto != null && typeof res.texto !== 'string') res.texto = String(res.texto);
  // Texto vacío y sin pedir humano = el cliente solo cerró la conversación: no se manda nada (27-11).
  const noResponde = String(res.texto ?? '').trim() === '' && !res.necesita_humano && res.cotizar == null;
  let texto = parrafos(String(res.texto ?? ''));
  // «Con gusto» no se usa en Chile (30-11): el modelo lo copia de los ejemplos, así que se saca por código.
  // «Claro, con gusto te cotizo.» → «Claro, te cotizo.» · «Con gusto te ayudo» → «Te ayudo» · «Sí, con gusto.» → «Sí.»
  texto = texto.replace(/,?\s*con (mucho )?gusto(?=\s*[.!?\n]|$)/gi, '')
    .replace(/(^|[.!?]\s+|\n)con (mucho )?gusto,?\s+(\S)/gi, (_m, a, _b, l) => a + l.toUpperCase())
    .replace(/,\s*con (mucho )?gusto,?\s+/gi, ', ')
    .replace(/\s+con (mucho )?gusto(,?)\s+/gi, '$2 ');
  // «al tiro» tampoco se usa (29-12): frenó en silencio la cotización de una clienta. Se cambia por código.
  texto = texto.replace(/(^|[^a-záéíóúüñ])al tiro(?![a-záéíóúüñ])/gi, (m, a) => a + (/A/.test(m.slice(a.length, a.length + 1)) ? 'De inmediato' : 'de inmediato'));
  // Con cotización, el aviso «te la preparo / dame unos minutos» ya lo manda el sistema antes (AVISOS_COTIZA):
  // si el modelo lo escribe igual, el cliente lo recibe dos veces (30-11). Se saca ese párrafo o esa frase.
  if (res.cotizar != null) {
    const AVISO_MODELO = /^(listo|perfecto|s[uú]per|bien|ok|buen[ií]simo)?[,.!]?\s*((ya )?(te |la )?(voy a |estoy )?(preparar|preparo|preparando|armar|armo|armando)[^.!?\n]*cotizaci[oó]n[^.!?\n]*|dame unos minutos[^.!?\n]*|en unos minutos te la (env[ií]o|mando)[^.!?\n]*)[.!]?\s*/i;
    texto = texto.split('\n\n').map((p) => {
      let q = p.trim();
      for (let i = 0; i < 3 && AVISO_MODELO.test(q); i++) q = q.replace(AVISO_MODELO, '').trim();
      return q;
    }).filter(Boolean).join('\n\n');
  }
  // Si ya le escribimos hoy y el modelo igual saludó, se le saca el saludo (una vez al día, no más).
  if (escribimosHoy) texto = texto.replace(SALUDO_DIA, '').trim();
  // «Te escribe César» va una sola vez en la vida del chat, no una por día (27-11: 6 veces en 163). Si ya
  // hay un mensaje nuestro en el historial, la presentación se saca por código.
  if (nuestros.length) texto = texto.replace(/,\s*te escribe c[eé]sar,? de casa zaru[.!]?\s*c[oó]mo est[aá]s/i, ', cómo estás')
    .replace(/,?\s*te escribe c[eé]sar,? de casa zaru[.!]?/i, '').trim();
  // Y al revés: en el primer mensaje del chat la presentación va sí o sí (30-11: el modelo la olvidó).
  else if (texto && !/te escribe c[eé]sar/i.test(texto)) {
    const corte = texto.indexOf('\n\n');
    const p1 = corte === -1 ? texto : texto.slice(0, corte);
    if (/^hola\b/i.test(p1) && p1.length < 120) {
      texto = p1.replace(/\s*$/, '') + ' Te escribe César de Casa Zaru.' + (corte === -1 ? '' : texto.slice(corte));
    }
  }
  if (!nuestros.length) texto = ordenSaludo(texto);
  return { falla: '', modelo, recientes, todoCliente, texto, noResponde, res };
}

// Primer mensaje: «Hola X, te escribe César de Casa Zaru. Cómo estás?» en ese orden (02-12, el tono del 0141).
// Solo si el primer párrafo es puro saludo; si trae algo más, no se toca.
function ordenSaludo(t: string): string {
  const [p1, ...resto] = t.split('\n\n');
  if (!/^hola\b/i.test(p1) || !/te escribe c[eé]sar/i.test(p1) || p1.length > 160) return t;
  const nombre = p1.replace(/^hola\b/i, '').replace(/te escribe c[eé]sar,? de casa zaru/i, '').replace(/c[oó]mo est[aá]s/i, '')
    .replace(/(muy )?buen(os)? d[ií]as?|buenas (tardes|noches)/i, '').replace(/[,.!?]/g, ' ').replace(/\s+/g, ' ').trim();
  if (nombre.split(' ').length > 3) return t;
  return ['Hola' + (nombre ? ' ' + nombre : '') + ', te escribe César de Casa Zaru. Cómo estás?', ...resto].join('\n\n');
}

// Por qué no puede salir solo. `cotMal` y `linkCot` vienen de armar el link; `aCesar`, de las reglas
// de derivación que miran la base (redactar) o el guion (/simular).
function revisar(texto: string, res: any, c: any, frases: Frase[], recientes: string,
  linkCot: { producto: string; url: string; codigo?: string } | null, cotMal: string, aCesar: string, todoCliente = '') {
  // Las reglas se revisan en código, no se le cree al modelo.
  // Links: solo los de la casa (catálogos, cotizador y el link con código recién armado). Otro no sale solo.
  const links = texto.split(/\s+/).filter((p) => p.indexOf('http') !== -1).map((p) => p.replace(/^[(«"]+/, '').replace(/[).,;:!?»"]+$/, ''));
  const linksOk = links.every((l) => LINKS_DE_LA_CASA.indexOf(l) !== -1 || (linkCot !== null && l === linkCot.url));
  // Frases «evitar» del dueño (0017): si el borrador trae una, no sale solo y queda para una persona.
  const evitada = fraseEvitada(texto, frases);
  const prometeSinCot = !linkCot && prometeSinDato(plano(texto));
  const deOtroDia = fueraDeHoy(texto, recientes, todoCliente);
  // Una palabra prohibida frena el mensaje: tiene que quedar el motivo y avisarse a una persona (29-12).
  const prohibida = PROHIBIDO.some((re) => re.test(texto));
  return {
    cesar_no_entro: !c.tomado_por,
    toques_sin_respuesta: c.toques_sin_respuesta,
    toques_ok: c.toques_sin_respuesta < 2,
    sin_palabras_prohibidas: !prohibida && !evitada,
    falta_precio: /\[PRECIO:/.test(texto),
    links_ok: linksOk,
    cotiza: linkCot ? linkCot.producto : null,
    // para el seguimiento con plantillas (0021): qué se cotizó y con qué código se abre
    cot_codigo: linkCot?.codigo ?? null,
    seg_producto: linkCot ? describirCotizado(res.cotizar) : null,
    frase_evitada: evitada || null,
    promete_cotizacion: prometeSinCot || null,
    fuera_de_hoy: deOtroDia || null,
    a_cesar: aCesar || null,
    necesita_humano: !!res.necesita_humano || !linksOk || !!cotMal || !!evitada || prometeSinCot || !!deOtroDia || prohibida || !!aCesar,
    motivo: aCesar || (!linksOk ? 'trae un link que no es de la casa' : (cotMal || (evitada ? 'usa una frase a evitar: «' + evitada + '»'
      : (prometeSinCot ? 'promete la cotización sin mandarla' : (deOtroDia || (prohibida ? 'usa una palabra prohibida' : (res.motivo ?? ''))))))),
  };
}

// «cotizar» bien armado y sin la marca en el texto: la marca va al final, en su propio párrafo.
function conMarca(texto: string, res: any): string {
  if (res?.cotizar == null || !armarCotizar(res.cotizar)) return texto;
  if (texto.indexOf(MARCA_COT) === -1) texto = (texto.trim() + '\n\n' + MARCA_COT).trim();
  // Si el link quedó sin presentar (el modelo puso el aviso en vez de la entrega y se le sacó), se le pone
  // la frase de entrega de César (30-11).
  const ps = texto.split('\n\n');
  const i = ps.findIndex((p) => p.indexOf(MARCA_COT) !== -1);
  if (i !== -1 && !/cotizaci/i.test(ps[i].replace(MARCA_COT, '') + ' ' + (ps[i - 1] ?? '').slice(-160))) {
    const enMadera = ['cubierta', 'repisa', 'peldano'].indexOf(String(res.cotizar?.prod ?? '')) !== -1;
    ps.splice(i, 0, enMadera ? 'Te dejo tu cotización, con el precio en cada madera:' : 'Te dejo tu cotización:');
  }
  return ps.join('\n\n').trim();
}
// Lo que impide armar el link de cotización antes de guardarlo (o, en /simular, de inventarlo).
function chequeoCot(texto: string, res: any, c: any, recientes: string): { a: ReturnType<typeof armarCotizar>; mal: string } {
  const a = armarCotizar(res.cotizar);
  const com = String((a?.datos as any)?.com ?? '');
  let mal = '';
  if (!a) mal = 'pidió cotizar pero las medidas no se pudieron leer o salen de lo normal';
  else if (com && recientes.indexOf(plano(com)) === -1) mal = 'usa la comuna «' + com + '» de otra conversación sin confirmarla';
  else if (texto.split(MARCA_COT).length !== 2) mal = 'la cotización venía sin su marca de link, o con más de una';
  else if (c.canal !== 'whatsapp') mal = 'el link de cotización con medidas solo sale por WhatsApp';
  return { a, mal };
}

// Una foto, video o archivo sin texto (31-12). Antes solo se guardaba: el cliente preguntaba, mandaba la
// foto, la respuesta a su pregunta se descartaba por no ser lo último, y nadie se enteraba (Yenny, 14-12).
// Ahora la contesta el asistente con sus reglas de siempre (sin medidas escritas pasa a César, con aviso).
// Se espera un poco: si el cliente sigue escribiendo, contesta el borrador de ese mensaje, que ya ve la foto.
const SIN_RESPUESTA = ['sticker', 'reaction'];
const ESPERA_ARCHIVO_SEG = 45;
async function redactarArchivo(chat: number, mensajeId: number): Promise<void> {
  await new Promise((r) => setTimeout(r, ESPERA_ARCHIVO_SEG * 1000));
  const [ult] = (await db(`mensajes?select=id&chat_id=eq.${chat}&autor=eq.cliente&tipo=not.in.(sticker,reaction)&order=enviado_at.desc,id.desc&limit=1`)) ?? [];
  if (!ult || ult.id !== mensajeId) return;
  await (usaMotor2(chat) ? redactar2(chat, mensajeId) : redactar(chat, mensajeId));
}

async function redactar(chat: number, mensajeId: number) {
  if (!Deno.env.get('ANTHROPIC_API_KEY')) return;
  const [c] = await db(`mensajes_chats?select=canal,nombre,telefono,tomado_por,toques_sin_respuesta,origen,created_at&id=eq.${chat}`);
  const hist = await db(`mensajes?select=autor,tipo,texto,enviado_at&chat_id=eq.${chat}&order=enviado_at.desc&limit=30`);
  hist.reverse();
  // El cliente dijo que no le interesa: no se le mandan más plantillas de seguimiento (0021).
  if (segEncendido()) {
    const ultCli0 = [...hist].reverse().find((m: any) => m.autor === 'cliente');
    try { await revisarNoInteresa(chat, String(ultCli0?.texto ?? '')); } catch (e) { console.error('no interesa', chat, String(e)); }
  }
  const frases = await frasesVivas();
  const p = await pensar(c, hist, Date.now(), frases);
  const { modelo, recientes, res } = p;
  let texto = p.texto;
  if (p.falla) {
    console.error('borrador sin asistente', chat, p.falla);
    await derivarSinModelo(chat, mensajeId, 'el asistente no respondió: contéstale tú', '');
    return;
  }
  // El cliente solo cerró la conversación («gracias», «perfecto»): no se responde ni se avisa (27-11).
  // Con una foto o archivo al final no se calla: lo ve una persona (31-12).
  if (p.noResponde) {
    const ult = [...hist].reverse().find((m: any) => m.autor === 'cliente' && SIN_RESPUESTA.indexOf(String(m.tipo ?? '')) === -1);
    if (ult && ult.texto == null) await derivarSinModelo(chat, mensajeId, 'mandó una foto o archivo: revísalo tú', 'Gracias, lo reviso y te respondo.');
    return;
  }
  // Si el modelo armó "cotizar" pero olvidó la marca, se agrega al final (30-11: en puertas pasaba seguido).
  // Va ANTES de mirar si quedó vacío: al sacarle el aviso el texto puede quedar en nada con la cotización
  // bien armada, y se perdía (02-12, Pablo).
  texto = conMarca(texto, res);
  if (!texto) { await derivarSinModelo(chat, mensajeId, 'el asistente no supo qué responder: contéstale tú', ''); return; }
  // Cotización con las medidas del chat: la marca se cambia por un link con código propio (0008).
  // Si algo no calza (medidas fuera de rango, falta la marca, no es WhatsApp, la base no la aceptó),
  // la marca se saca y el borrador queda para una persona.
  let linkCot: { codigo: string; producto: string; url: string } | null = null;
  let cotMal = '';
  if (texto.indexOf(MARCA_COT) !== -1 || res.cotizar != null) {
    const { a, mal } = chequeoCot(texto, res, c, recientes);
    cotMal = mal;
    if (!cotMal && a) {
      const codigo = nuevoCodigo();
      const ins = await dbCrudo('mensajes_links', {
        method: 'POST', prefer: 'return=representation',
        body: JSON.stringify({ codigo, chat_id: chat, producto: a.producto, datos: a.datos, listo: a.listo }),
      });
      if (ins.ok && ins.cuerpo?.[0]?.id) {
        linkCot = { codigo, producto: a.producto, url: linkCotizacion(a.producto, codigo) };
        texto = texto.replace(MARCA_COT, linkCot.url);
      } else {
        cotMal = 'no se pudo guardar el link de cotización';
        console.error('link cotizacion', chat, String(ins.cuerpo?.message ?? ins.status).slice(0, 200));
      }
    }
    if (!linkCot) texto = texto.split(MARCA_COT).join('').replace(/\n{3,}/g, '\n\n').trim();
    if (!texto) return;
  }

  // Lo que pasa a César aunque el borrador esté bien (pedido del dueño, 27-11):
  //  · el chat ya se le pasó hoy y él todavía no contesta (el asistente no se mete de nuevo);
  //  · cliente antiguo (el chat existe hace más de 7 días), salvo los chats de prueba;
  //  · el cliente quiere pagar.
  const yaDerivado = await derivadoHoy(chat, hist);
  const prueba = chatsDePrueba().includes(String(chat));
  const antiguo = !prueba && Date.parse(c.created_at ?? '') < Date.now() - DIAS_CLIENTE_ANTIGUO * 86400000;
  const ultTextoCli = plano([...hist].reverse().find((m: any) => m.autor === 'cliente' && m.texto)?.texto ?? '');
  const paga = PAGA_YA2.test(ultTextoCli);
  const enCurso = pedidoEnElChat(hist) || (!prueba && await compraReciente(c.telefono));
  const aCesar = yaDerivado ? 'el chat ya está con César: falta su respuesta'
    : antiguo ? 'cliente antiguo: lo atiende César' : paga ? 'quiere pagar'
    : enCurso ? 'cliente con pedido en curso: lo atiende César'
    : archivoDeHoy(hist) ? 'mandó un plano o archivo: revísalo tú'
    : puertaConMarco(hist) ? 'puerta con marco: calcular desde el vano' : '';
  const revision = revisar(texto, res, c, frases, recientes, linkCot, cotMal, aCesar, p.todoCliente);

  // Si el cliente mandó varios mensajes seguidos, solo vale el borrador del último.
  await db(`mensajes_borradores?chat_id=eq.${chat}&estado=eq.pendiente`, {
    method: 'PATCH', body: JSON.stringify({ estado: 'caducado' }),
  });
  const creado = await db('mensajes_borradores?on_conflict=mensaje_id', {
    method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation',
    body: JSON.stringify({ chat_id: chat, mensaje_id: mensajeId, texto, revision, modelo }),
  });
  const borradorId = creado?.[0]?.id;
  // El link queda amarrado a su borrador; si el borrador no se creó (ya había uno), ese link no cuenta.
  if (linkCot) {
    await db(`mensajes_links?codigo=eq.${linkCot.codigo}`, {
      method: 'PATCH',
      body: JSON.stringify(borradorId ? { borrador_id: borradorId } : { deleted_at: new Date().toISOString() }),
    });
  }
  if (!borradorId) return;                        // ya existía un borrador para ese mensaje: no se repite nada
  // Pasó a César: se le avisa al momento (una vez por vez que se le pasa; si ya estaba con él, el aviso
  // de «escribió» de siempre basta). Si el chat lo tomó una persona, tampoco hace falta.
  if (revision.necesita_humano && !yaDerivado && !c.tomado_por) {
    try { await avisarCesar(chat, c.nombre, revision.motivo); } catch (e) { console.error('avisar cesar', chat, String(e)); }
  }
  // Respuesta automática: no sale de inmediato. Queda agendada y la saca /despachar
  // cuando se cumple la espera. Si antes entra otro mensaje, este borrador caduca y no sale.
  try {
    if (autoPermitido(chat) && autoPasa(revision)) {
      // Tiempos del dueño (27-11), contados desde que llegó el mensaje del cliente:
      //  · saludo 30 s;
      //  · conversación según lo largo del mensaje (leer + escribir), entre 20 y 90 s;
      //  · cotización: el aviso de que la prepara a los 20-30 s y la cotización a los 3 minutos.
      // Fuera del horario (8:30 a 20:00) todo sale cuando abre; la cotización, con su aviso primero.
      const ultCli = [...hist].reverse().find((m: any) => m.autor === 'cliente');
      const txtCli = String(ultCli?.texto ?? '');
      const llego = Math.min(Date.now(), Date.parse(ultCli?.enviado_at ?? '') || Date.now());
      const seg = revision.cotiza ? esperaSeg('AUTO_ESPERA_COT_SEG', 180)
        : SOLO_SALUDO.test(plano(txtCli)) ? esperaSeg('AUTO_ESPERA_SALUDO_SEG', 30)
        : esperaCharla(txtCli, texto);
      let cuando = Math.max(Date.now(), llego + seg * 1000);
      const sinHorario = !enHorario(cuando);
      if (sinHorario) cuando = proximaApertura(cuando);
      await db(`mensajes_borradores?id=eq.${borradorId}&estado=eq.pendiente`, {
        method: 'PATCH', body: JSON.stringify({ auto_desde: new Date(cuando).toISOString() }),
      });
      if (sinHorario) return;                     // lo saca el reloj de la base cuando abre
      // Esperas cortas: el reloj de la base corre una vez por minuto, así que la misma función espera y
      // lo saca a la hora. Si el reloj llega antes, la reserva con clave fija impide que salga dos veces.
      if (!revision.cotiza && cuando - Date.now() <= 95000) {
        await new Promise((r) => setTimeout(r, Math.max(0, cuando - Date.now())));
        await despacharUno(borradorId);
      }
      // Con cotización: primero el aviso de que la está preparando, con la espera de una respuesta
      // normal, y la cotización cuando se cumplen los 3 minutos. Un solo aviso cada 30 minutos por chat:
      // si el cliente agrega un dato mientras espera, no se le repite.
      if (revision.cotiza && seg >= 60) {
        const aviso = await textoAvisoCotiza(frases, chat);
        const espera = llego + esperaCharla(txtCli, aviso) * 1000 - Date.now();
        if (espera > 0) await new Promise((r) => setTimeout(r, espera));
        if (!(await avisoReciente(chat))) await autoResponder(chat, mensajeId, borradorId, aviso, revision, true);
      }
    }
  } catch (e) { console.error('auto agenda', chat, String(e)); }
}

// ── Pasar a César (27-11) ──────────────────────────────────────────────────
// Un chat «pasa a César» cuando su borrador necesita a una persona: el asistente no le escribe al
// cliente, César recibe el aviso en el celular y el asistente no vuelve a meterse en esa conversación
// hasta que alguien le conteste (desde la bandeja o desde el celular) o pasen 12 h.
const DIAS_CLIENTE_ANTIGUO = 7;
// (CLIENTE_PAGA se reemplazó por PAGA_YA2 el 03-12: «cómo se paga» ya no pasa a César, lo contesta el bot.)
// Pedido en curso (simulación con 60 chats, 27-11: 10 de los 12 errores graves fueron con clientes que ya
// compraron; el asistente no sabe nada del pedido e inventa fechas y pasos del taller). Dos señales:
// palabras de un pedido en el chat, o una cotización ganada en los últimos 120 días con ese teléfono.
const PEDIDO_EN_CURSO = /comprobante|abonad[oa]|\babono\b|\bsaldo\b|orden de flete|\bof n|entro a produccion|en produccion|jefe de taller|pedido #|\btu pedido\b|link de seguimiento|numero de seguimiento|codigo de seguimiento|enviaremos tu|la vamos a enviar|lo vamos a enviar|las vamos a enviar|los vamos a enviar|ya transferi|transferencia realizada/;
function pedidoEnElChat(hist: { texto?: string | null }[]): boolean {
  return hist.some((m) => PEDIDO_EN_CURSO.test(plano(m.texto ?? '')));
}
async function compraReciente(telefono: string | null | undefined): Promise<boolean> {
  const d = String(telefono ?? '').replace(/\D/g, '');
  if (d.length < 8) return false;
  const u = d.slice(-8);
  const desde = new Date(Date.now() - 120 * 86400000).toISOString();
  try {
    const r = await db(`cotizaciones?select=id&estado=eq.ganado&fecha_concretada=gte.${desde}&eliminada=not.is.true`
      + `&contacto=like.*${u.slice(0, 4)}*${u.slice(4)}*&limit=1`);
    return Array.isArray(r) && r.length > 0;
  } catch (e) { console.error('compra reciente', String(e)); return false; }
}
// César (o alguien del equipo desde el vendedor) ya le cotizó a este número en las últimas 24 h: el bot no
// cotiza encima (04-12: la CL-1226-077 salió un minuto después de las 075/076 de César). 10-12-2026.
async function cotizoVendedor(telefono: string | null | undefined): Promise<boolean> {
  const d = String(telefono ?? '').replace(/\D/g, '');
  if (d.length < 8) return false;
  const u = d.slice(-8);
  const desde = new Date(Date.now() - 24 * 3600000).toISOString();
  try {
    const r = await db(`cotizaciones?select=id&fecha_creacion=gte.${desde}&eliminada=not.is.true`
      + `&user_email=not.is.null&registrada_por=is.null&contacto=like.*${u.slice(0, 4)}*${u.slice(4)}*&limit=1`);
    return Array.isArray(r) && r.length > 0;
  } catch (e) { console.error('cotizó vendedor', String(e)); return false; }
}
// Un plano o archivo del cliente en la conversación de hoy lo revisa César (27-11: mandó el plano de la
// escalera en PDF y el asistente le volvió a pedir las medidas dos veces).
function archivoDeHoy(hist: { autor: string; tipo?: string; enviado_at: string; texto?: string | null }[]): boolean {
  return hist.slice(inicioDeHoy(hist)).some((m) => m.autor === 'cliente' && m.tipo === 'document');
}
// Puerta con marco o medida del vano: el taller descuenta el marco y calcula la puerta, el asistente no
// (30-11, decisión del dueño). En el chat de Montserrat el vano de 4,73 m se tomó como ancho de la puerta.
const VANO = /\bvanos?\b/;
const CON_MARCO = /\bmarcos?\b/;
const SIN_MARCO = /sin (el )?marco|(mantengo|mantener|dejo|dejar|conservo|conservar) (el )?marco|mismo marco|marco (actual|que (ya )?tengo|existente)|solo (la )?puerta/;
function puertaConMarco(hist: { autor: string; enviado_at: string; texto?: string | null }[]): boolean {
  const t = plano(hist.slice(inicioDeHoy(hist)).filter((m) => m.autor === 'cliente').map((m) => m.texto ?? '').join(' \n '));
  return VANO.test(t) || (CON_MARCO.test(t) && !SIN_MARCO.test(t));
}
function chatsDePrueba(): string[] {
  return (Deno.env.get('AUTO_SOLO_CHATS') ?? '').split(',').map((s) => s.trim()).filter(Boolean);
}
// true si hoy ya se le pasó a César y nadie le ha contestado al cliente desde entonces.
async function derivadoHoy(chat: number, hist: { autor: string; enviado_at: string }[]): Promise<boolean> {
  const hoy = hist.slice(inicioDeHoy(hist));
  const humanos = hoy.filter((m) => m.autor !== 'cliente' && m.autor !== 'automatico');
  const desde = humanos.length ? humanos[humanos.length - 1].enviado_at : hoy[0]?.enviado_at;
  if (!desde) return false;
  const r = await db(`mensajes_borradores?select=id&chat_id=eq.${chat}&revision->>necesita_humano=eq.true`
    + `&created_at=gt.${encodeURIComponent(desde)}&limit=1`);
  return !!(r ?? []).length;
}
// Aviso al celular de César (y de quien tenga los avisos activos en la bandeja). La etiqueta es la del
// chat, así reemplaza al aviso de «escribió» del mismo chat en vez de sumarse.
async function avisarCesar(chat: number, nombre: string | null, motivo: string): Promise<void> {
  const v = vapid();
  if (!v) return;
  const subs = (await db('mensajes_push?select=id,endpoint,p256dh,auth,recordatorios,fuera_horario,fallos,ultimo_ok_at&deleted_at=is.null&fallos=lt.20')) ?? [];
  if (!subs.length) return;
  const n = String(nombre || 'Un cliente').trim().split(' ')[0] || 'Un cliente';
  await repartir(subs, { t: 'Para César: ' + n, b: String(motivo || 'necesita una persona').slice(0, 140), c: chat, k: 'cesar' }, v);
}
// Para lo que no pasa por el asistente (audio) o cuando el asistente falló: un borrador para César,
// que nunca sale solo, y el aviso.
async function derivarSinModelo(chat: number, mensajeId: number, motivo: string, sugerencia: string): Promise<void> {
  const [c] = await db(`mensajes_chats?select=nombre,tomado_por,toques_sin_respuesta&id=eq.${chat}`);
  if (!c) return;
  const hist = await db(`mensajes?select=autor,enviado_at&chat_id=eq.${chat}&order=enviado_at.desc&limit=30`);
  hist.reverse();
  const yaDerivado = await derivadoHoy(chat, hist);
  await db(`mensajes_borradores?chat_id=eq.${chat}&estado=eq.pendiente`, {
    method: 'PATCH', body: JSON.stringify({ estado: 'caducado' }),
  });
  const creado = await db('mensajes_borradores?on_conflict=mensaje_id', {
    method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation',
    body: JSON.stringify({
      chat_id: chat, mensaje_id: mensajeId, modelo: 'ninguno',
      texto: sugerencia || 'Gracias por escribir, te respondo en un momento.',
      revision: { cesar_no_entro: !c.tomado_por, toques_sin_respuesta: c.toques_sin_respuesta, a_cesar: motivo, necesita_humano: true, motivo },
    }),
  });
  if (creado?.[0]?.id && !yaDerivado && !c.tomado_por) await avisarCesar(chat, c.nombre, motivo);
}

// Espera de una respuesta normal: lo que tarda una persona en leer el mensaje y escribir la suya.
// Nunca menos de 20 s ni más de 90 s (pedido del dueño, 27-11).
function esperaCharla(cliente: string, respuesta: string): number {
  const s = 15 + String(cliente).length / 30 + String(respuesta).length / 15 + Math.random() * 8;
  return Math.round(Math.min(90, Math.max(20, s)));
}

// Horario en que responde solo: de 8:30 a 20:00 de Chile, todos los días (pedido del dueño, 27-11).
const ABRE_MIN = 8 * 60 + 30;
const CIERRA_MIN = 20 * 60;
function minutosChile(ms: number): number {
  const p = new Intl.DateTimeFormat('en-GB', { timeZone: 'America/Santiago', hour: '2-digit', minute: '2-digit', hour12: false }).formatToParts(new Date(ms));
  return (Number(p.find((x) => x.type === 'hour')?.value) % 24) * 60 + Number(p.find((x) => x.type === 'minute')?.value);
}
function enHorario(ms: number): boolean {
  const m = minutosChile(ms);
  return m >= ABRE_MIN && m < CIERRA_MIN;
}
// La próxima apertura, más 0 a 25 minutos al azar para que no salgan todos los chats a las 8:30 en punto.
function proximaApertura(ms: number): number {
  if (enHorario(ms)) return ms;
  const m = minutosChile(ms);
  const faltan = m < ABRE_MIN ? ABRE_MIN - m : 24 * 60 - m + ABRE_MIN;
  return ms - (ms % 60000) + faltan * 60000 + Math.floor(Math.random() * 25 * 60000);
}

// Hubo un aviso de «preparo tu cotización» en este chat en la última media hora.
async function avisoReciente(chat: number): Promise<boolean> {
  const hace = encodeURIComponent(new Date(Date.now() - 30 * 60000).toISOString());
  const r = await db(`mensajes_envios?select=id&chat_id=eq.${chat}&clave=like.auto-aviso-*&estado=eq.enviado&created_at=gte.${hace}&limit=1`);
  return !!(r ?? []).length;
}

// ── Respuesta automática: SOLO en los chats de prueba de AUTO_SOLO_CHATS ──────────────────
// El borrador recién hecho sale solo. Sigue pasando por la reserva en la base (0006), así que valen
// las mismas reglas que para una persona: ventana de 24 h, tope de 2 sin respuesta, texto limpio.
const AUTO_POR = 'automatico@bandeja';
const AUTO_TOPE_HORA = 30;
// Lo que dice apenas el cliente da sus medidas, mientras «prepara» la cotización (texto del dueño, 19-11-2026).
const AVISO_COTIZA = 'Listo, voy a preparar tu cotización. Dame unos minutos y te la envío.';
// Desde la 0017 el dueño lo puede cambiar (frase fija «aviso_cotiza»). Si la frase no sirve, va el de siempre.
// Variantes (27-11): con una sola frase, el cliente que cotiza dos veces recibe el mismo texto y se nota
// que es automático. Se elige al azar una que no se le haya mandado antes a ese chat.
const AVISOS_COTIZA = [
  AVISO_COTIZA,
  'Perfecto, ya la estoy armando. En unos minutos te la mando.',
  'Súper, déjame preparar tu cotización y te la envío en unos minutos.',
  'Buenísimo, con esas medidas te armo la cotización. Te la mando en un ratito.',
  'Perfecto, gracias. Te preparo la cotización y en unos minutos te la envío.',
];
async function textoAvisoCotiza(frases: Frase[], chat: number): Promise<string> {
  const f = frases.find((x) => x.tipo === 'fija' && x.clave === 'aviso_cotiza');
  const t = String(f?.frase ?? '').trim();
  const propia = t.length >= 10 && t.length <= 300 && t.indexOf('[') === -1 && t.indexOf('http') === -1
    && !PROHIBIDO.some((re) => re.test(t)) ? t : '';
  const todas = [...new Set([propia, ...AVISOS_COTIZA].filter(Boolean))];
  let usadas: string[] = [];
  try {
    usadas = ((await db(`mensajes_envios?select=texto&chat_id=eq.${chat}&clave=like.auto-aviso-*&estado=eq.enviado&order=id.desc&limit=10`)) ?? []).map((x: any) => x.texto);
  } catch (e) { console.error('avisos usados', chat, String(e)); }
  const libres = todas.filter((x) => usadas.indexOf(x) === -1);
  const lista = libres.length ? libres : todas.filter((x) => x !== usadas[0]);
  return lista[Math.floor(Math.random() * lista.length)] ?? AVISO_COTIZA;
}

// Espera antes de responder solo, en segundos (27-11): saludo 30, conversación 20-30, cotización 180
// (se pueden cambiar con AUTO_ESPERA_SALUDO_SEG, AUTO_ESPERA_CHARLA_SEG y AUTO_ESPERA_COT_SEG; 0 a 1800).
// Un mensaje que es solo un saludo («Hola», «buenas tardes», «alo?»).
// Varias piezas seguidas también: «Hola, buen día», «hola buenas tardes, cómo está?».
const SOLO_SALUDO = /^((hola+|holi|muy|buen(o|a)?s?( dias?| tardes?| noches?)?|wena+s?|saludos|alo+|hello|hi|que tal|como (estas?|le va|te va))[\s!.,?¿¡]*)+$/;
function esperaSeg(nombre: string, porDefecto: number): number {
  const n = Number((Deno.env.get(nombre) ?? '').trim() || porDefecto);
  return Number.isFinite(n) && n >= 0 && n <= 1800 ? Math.round(n) : porDefecto;
}
// Lo que pide una persona, lo que tiene un precio sin completar o una palabra prohibida, queda como borrador.
function autoPasa(rev: any): boolean {
  return !!rev && !rev.necesita_humano && !rev.falta_precio && rev.sin_palabras_prohibidas !== false
    && rev.toques_ok !== false && rev.cesar_no_entro !== false;
}

// POST /despachar: saca las respuestas automáticas cuya espera ya se cumplió. La llama la base cada
// minuto (pg_cron, migración 0009). No recibe datos y no lleva llave: solo puede enviar lo que ya
// estaba agendado, con las mismas reglas de siempre, y cada borrador sale a lo más una vez
// (la clave de su reserva es fija, y la base no acepta dos reservas con la misma clave).
// Un borrador agendado, si sigue pendiente y con su hora cumplida (lo usa la espera corta de redactar).
async function despacharUno(id: number): Promise<void> {
  const ahora = encodeURIComponent(new Date().toISOString());
  const [b] = (await db(`mensajes_borradores?select=id,chat_id,mensaje_id,texto,revision&id=eq.${id}`
    + `&estado=eq.pendiente&auto_desde=lte.${ahora}`)) ?? [];
  if (!b) return;                                  // caducó (el cliente escribió de nuevo) o ya lo sacó el reloj
  await db(`mensajes_borradores?id=eq.${b.id}`, { method: 'PATCH', body: JSON.stringify({ auto_desde: null }) });
  try { await sacar(b); }
  catch (e) { console.error('auto corto', b.chat_id, String(e)); }
}
// Una cotización nunca llega sin su aviso: si no hubo aviso (por ejemplo, el cliente escribió de
// noche y sale al abrir), primero va el aviso y la cotización se vuelve a agendar 3 minutos después.
async function sacar(b: any): Promise<boolean> {
  // El motor 2 manda la cotización en un solo mensaje, sin aviso (decisión del dueño, 03-12).
  if (b.revision?.cotiza && b.revision?.motor !== 2 && !(await avisoReciente(b.chat_id))) {
    const aviso = await textoAvisoCotiza(await frasesVivas(), b.chat_id);
    if (await autoResponder(b.chat_id, b.mensaje_id, b.id, aviso, b.revision, true)) {
      const luego = new Date(Date.now() + esperaSeg('AUTO_ESPERA_COT_SEG', 180) * 1000).toISOString();
      await db(`mensajes_borradores?id=eq.${b.id}&estado=eq.pendiente`, { method: 'PATCH', body: JSON.stringify({ auto_desde: luego }) });
      return false;
    }
    // si el aviso no salió (su reserva ya existía o falló), la cotización igual sale: mejor sin aviso que nunca
  }
  return await autoResponder(b.chat_id, b.mensaje_id, b.id, b.texto, b.revision);
}
async function despachar(): Promise<Response> {
  const ahora = encodeURIComponent(new Date().toISOString());
  const listos = (await db('mensajes_borradores?select=id,chat_id,mensaje_id,texto,revision'
    + `&estado=eq.pendiente&auto_desde=lte.${ahora}&order=auto_desde.asc&limit=10`)) ?? [];
  let enviados = 0;
  for (const b of listos) {
    // se desagenda ANTES de intentar: pase lo que pase no se reintenta solo
    await db(`mensajes_borradores?id=eq.${b.id}`, { method: 'PATCH', body: JSON.stringify({ auto_desde: null }) });
    try { if (await sacar(b)) enviados++; }
    catch (e) { console.error('auto', b.chat_id, String(e)); }
  }
  let seg = { vistos: 0, enviados: 0 };
  try { seg = await seguimientos(); } catch (e) { console.error('seguimientos', String(e)); }
  return json({ ok: true, listos: listos.length, enviados, seguimiento: seg });
}

// AUTO_ABIERTO=si (26-11-2026, pedido del dueño con los anuncios apagados, para que el equipo pruebe
// escribiendo al 1122): responde solo en cualquier chat al que se pueda enviar. Igual se calla en un
// chat tomado por una persona y pasa por todas las reglas de la base. Para volver atrás: borrar AUTO_ABIERTO.
function autoPermitido(chatId: number): boolean {
  const abierto = (Deno.env.get('AUTO_ABIERTO') ?? '').trim().toLowerCase() === 'si';
  const solo = (Deno.env.get('AUTO_SOLO_CHATS') ?? '').split(',').map((s) => s.trim()).filter(Boolean);
  return (abierto || solo.includes(String(chatId))) && sePuedeEnviarA(chatId);
}

// aviso = true: es el «voy a preparar tu cotización». Sale sin amarrarse al borrador (que sigue
// pendiente y agendado) y con su propia clave, así el aviso y la cotización salen una vez cada uno.
async function autoResponder(chatId: number, mensajeId: number, borradorId: number, texto: string, rev: any, aviso = false): Promise<boolean> {
  if (!autoPermitido(chatId) || !autoPasa(rev)) return false;
  const token = (Deno.env.get('WA_TOKEN') ?? '').trim();
  const phone = (Deno.env.get('WA_PHONE_NUMBER_ID') ?? '').trim();
  if (!token || !/^\d{6,20}$/.test(phone)) return false;

  const [chat] = await db(`mensajes_chats?select=canal,contacto_id,tomado_por,deleted_at&id=eq.${chatId}`);
  if (!chat || chat.deleted_at || chat.tomado_por || chat.canal !== 'whatsapp') return false;
  if (!conNumero(chat.contacto_id)) return false;   // sin número: el borrador queda para una persona
  // Si el cliente escribió varios mensajes seguidos, solo se contesta el último (su borrador ya leyó los anteriores).
  const [ult] = await db(`mensajes?select=id&chat_id=eq.${chatId}&autor=eq.cliente&tipo=not.in.(sticker,reaction)&order=enviado_at.desc,id.desc&limit=1`);
  if (!ult || ult.id !== mensajeId) return false;
  // Tope por hora: un freno por si del otro lado también hay algo automático.
  const desde = encodeURIComponent(new Date(Date.now() - 3600000).toISOString());
  const autos = await db(`mensajes?select=id&chat_id=eq.${chatId}&autor=eq.automatico&enviado_at=gte.${desde}&limit=${AUTO_TOPE_HORA}`);
  if ((autos ?? []).length >= AUTO_TOPE_HORA) { console.error('auto: tope por hora', chatId); return false; }

  // Si el chat parte con una cotización, el saludo va en el aviso (lo primero que recibe el cliente) y no
  // se repite en la cotización (02-12).
  const saludo = /^hola\b[^\n]*te escribe c[eé]sar[^\n]*\n\n/i;
  const [previo] = (await db(`mensajes?select=id&chat_id=eq.${chatId}&direccion=eq.saliente&limit=1`)) ?? [];
  if (aviso && !previo) {
    const [bor] = (await db(`mensajes_borradores?select=texto&id=eq.${borradorId}`)) ?? [];
    const h = String(bor?.texto ?? '').match(saludo);
    if (h) texto = h[0] + texto;
  } else if (!aviso && previo) texto = texto.replace(saludo, '');

  const res = await dbCrudo('mensajes_envios', {
    method: 'POST', prefer: 'return=representation',
    body: JSON.stringify({
      clave: (aviso ? 'auto-aviso-' : 'auto-borrador-') + String(borradorId).padStart(12, '0'),
      chat_id: chatId, borrador_id: aviso ? null : borradorId, texto, por: AUTO_POR,
    }),
  });
  const reserva = res.cuerpo?.[0];
  if (!res.ok || !reserva?.id) { console.error('auto: la base no acepto', chatId, String(res.cuerpo?.message ?? res.status).slice(0, 200)); return false; }

  let cuerpo: any = null;
  let status = 0;
  try {
    const r = await fetch(`https://graph.facebook.com/v25.0/${phone}/messages`, {
      method: 'POST',
      headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        messaging_product: 'whatsapp', recipient_type: 'individual', to: chat.contacto_id,
        type: 'text', text: { preview_url: texto.indexOf('http') !== -1, body: texto },
      }),
    });
    status = r.status;
    cuerpo = await r.json().catch(() => null);
  } catch (e) {
    cuerpo = { error: { message: 'no se pudo conectar con Meta (' + String(e).slice(0, 120) + ')' } };
  }
  const wamid = cuerpo?.messages?.[0]?.id;
  if (!wamid) {
    const err = String(cuerpo?.error?.message ?? ('HTTP ' + status)).slice(0, 600);
    await dbCrudo(`mensajes_envios?id=eq.${reserva.id}`, { method: 'PATCH', body: JSON.stringify({ estado: 'fallo', error: err }) });
    console.error('auto: Meta no acepto', chatId, err);
    return false;
  }
  // La base marca el borrador como enviado al pasar la reserva a «enviado» (0007).
  await dbCrudo(`mensajes_envios?id=eq.${reserva.id}`, { method: 'PATCH', body: JSON.stringify({ estado: 'enviado', meta_id: wamid }) });
  await db('mensajes?on_conflict=meta_id', {
    method: 'POST', prefer: 'resolution=ignore-duplicates,return=minimal',
    body: JSON.stringify({
      chat_id: chatId, meta_id: wamid, direccion: 'saliente', autor: 'automatico', tipo: 'text', texto,
      payload: cuerpo, enviado_at: new Date().toISOString(),
    }),
  });
  // Salió una cotización: se agenda el seguimiento con plantillas (día 3 y día 13).
  if (!aviso && rev?.cotiza) {
    try { await agendarSeguimiento(chatId, rev); } catch (e) { console.error('seg agenda', chatId, String(e)); }
  }
  return true;
}

// ── Seguimiento con plantillas (0021, 01-12-2026) ─────────────────────────
// Cuando el bot manda una cotización, el chat queda con su próximo toque: plantilla seguimiento_1 al
// día 3 y seguimiento_2 al día 13, contados desde la cotización. Se corta solo:
//   · el cliente responde → la base borra el próximo toque (el bot conversa normal);
//   · una persona escribe o toma el chat → ídem;
//   · el cliente dijo que no le interesa → seg_estado = no_contactar;
//   · alguien lo pausa desde el panel (/seguimiento).
// La base pone el freno final (mensajes_envio_permitido): máx. 2 plantillas desde el último mensaje del
// cliente, nunca dos días seguidos. Encendido con SEG_PLANTILLAS=si (apagado mientras Meta no apruebe).
const SEG_DIAS = [3, 13];
const SEG_PLANTILLA = ['seguimiento_1', 'seguimiento_2'];
function segEncendido(): boolean {
  return (Deno.env.get('SEG_PLANTILLAS') ?? '').trim().toLowerCase() === 'si';
}
// Mismo minuto del día en que salió la cotización, dentro del horario (8:30-20:00).
function horaDeToque(desdeMs: number, dias: number): number {
  const t = desdeMs + dias * 86400000;
  return enHorario(t) ? t : proximaApertura(t);
}
async function agendarSeguimiento(chatId: number, rev: any): Promise<void> {
  if (!segEncendido()) return;
  const ahora = Date.now();
  await db(`mensajes_chats?id=eq.${chatId}&tomado_por=is.null&seg_estado=eq.activo&deleted_at=is.null`, {
    method: 'PATCH', body: JSON.stringify({
      seg_cotizado_at: new Date(ahora).toISOString(), seg_toque: 0,
      seg_producto: rev.seg_producto ?? null,
      seg_proximo_at: new Date(horaDeToque(ahora, SEG_DIAS[0])).toISOString(),
    }),
  });
}

// «No me interesa», «ya compré», «no gracias»: no se le vuelve a escribir con plantillas.
const NO_INTERESA = /\b(no (me|nos) interesa|ya no (me|nos) interesa|no gracias|ya (compre|compramos|lo compre|la compre)|compre en otro|lo (vimos|veo) con otro|no (sigan|sigas|me sigan) (escribiendo|mandando)|no me (escriban|escribas|manden)|deja de escribir|dejen de escribir|desisto|lo dejamos hasta aqui|por ahora no)\b/;
async function revisarNoInteresa(chat: number, textoCliente: string): Promise<void> {
  if (!NO_INTERESA.test(plano(textoCliente))) return;
  await db(`mensajes_chats?id=eq.${chat}&seg_estado=neq.no_contactar`, {
    method: 'PATCH', body: JSON.stringify({ seg_estado: 'no_contactar', seg_proximo_at: null }),
  });
}

function nombreDePila(nombre: string | null | undefined): string {
  const p = String(nombre ?? '').trim().split(/\s+/)[0] ?? '';
  const limpio = p.replace(/[^A-Za-zÁÉÍÓÚÜÑáéíóúüñ]/g, '');
  if (limpio.length < 2 || limpio.length > 20) return '';
  return limpio[0].toUpperCase() + limpio.slice(1).toLowerCase();
}
// El texto tal como lo ve el cliente (para el historial y para el freno de palabras de la base).
// Tiene que calzar con lo aprobado en Meta: si se cambia una plantilla allá, se cambia aquí.
function textoPlantilla(nombre: string, p: string[]): string {
  if (nombre === 'seguimiento_1') return `Hola ${p[0]}, cómo estás? Pudiste ver la cotización de ${p[1]}?\n\nSi quieres ajustar alguna medida, me cuentas por aquí.`;
  if (nombre === 'seguimiento_2') return `Hola ${p[0]}, cómo va tu proyecto?\n\nLa cotización de ${p[1]} sigue disponible. Si te sirve, te mando el catálogo de maderas para que las compares.`;
  return `Hola ${p[0]}, te escribe César de Casa Zaru. Perdona la demora.\n\nMe cuentas el largo y el ancho, qué uso le vas a dar y a qué comuna hay que enviarla?`;
}

// Manda una plantilla. Reserva → Meta → registro, igual que un texto. Devuelve '' si salió o el motivo.
async function enviarPlantilla(chatId: number, plantilla: string, params: string[], boton: string | null,
  clave: string, por: string): Promise<string> {
  const token = (Deno.env.get('WA_TOKEN') ?? '').trim();
  const phone = (Deno.env.get('WA_PHONE_NUMBER_ID') ?? '').trim();
  if (!token || !/^\d{6,20}$/.test(phone)) return 'el envío no está configurado';
  if (!sePuedeEnviarA(chatId)) return 'el envío no está habilitado para este chat';
  const [chat] = await db(`mensajes_chats?select=canal,contacto_id,deleted_at&id=eq.${chatId}`);
  if (!chat || chat.deleted_at || chat.canal !== 'whatsapp') return 'el chat no existe o no es WhatsApp';
  if (!conNumero(chat.contacto_id)) return 'el cliente escribe sin número: escríbele desde el celular';
  const texto = textoPlantilla(plantilla, params);
  const res = await dbCrudo('mensajes_envios', {
    method: 'POST', prefer: 'return=representation',
    body: JSON.stringify({ clave, chat_id: chatId, borrador_id: null, texto, por, plantilla }),
  });
  const reserva = res.cuerpo?.[0];
  if (!res.ok || !reserva?.id) {
    const m = String(res.cuerpo?.message ?? res.status);
    return m.indexOf('ENVIO RECHAZADO: ') === 0 ? m.slice(17) : (res.cuerpo?.code === '23505' ? 'ese toque ya se había intentado' : 'la base no aceptó: ' + m.slice(0, 160));
  }
  const componentes: any[] = [{ type: 'body', parameters: params.map((t) => ({ type: 'text', text: t })) }];
  if (boton) componentes.push({ type: 'button', sub_type: 'url', index: '0', parameters: [{ type: 'text', text: boton }] });
  let cuerpo: any = null;
  let status = 0;
  try {
    const r = await fetch(`https://graph.facebook.com/v25.0/${phone}/messages`, {
      method: 'POST',
      headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        messaging_product: 'whatsapp', recipient_type: 'individual', to: chat.contacto_id, type: 'template',
        template: { name: plantilla, language: { code: (Deno.env.get('SEG_IDIOMA') ?? 'es').trim() || 'es' }, components: componentes },
      }),
    });
    status = r.status;
    cuerpo = await r.json().catch(() => null);
  } catch (e) {
    cuerpo = { error: { message: 'no se pudo conectar con Meta (' + String(e).slice(0, 120) + ')' } };
  }
  const wamid = cuerpo?.messages?.[0]?.id;
  if (!wamid) {
    const err = String(cuerpo?.error?.message ?? ('HTTP ' + status)).slice(0, 600);
    await dbCrudo(`mensajes_envios?id=eq.${reserva.id}`, { method: 'PATCH', body: JSON.stringify({ estado: 'fallo', error: err }) });
    return 'Meta no aceptó la plantilla: ' + err;
  }
  await dbCrudo(`mensajes_envios?id=eq.${reserva.id}`, { method: 'PATCH', body: JSON.stringify({ estado: 'enviado', meta_id: wamid }) });
  const humano = por !== AUTO_POR;
  await db('mensajes?on_conflict=meta_id', {
    method: 'POST', prefer: 'resolution=ignore-duplicates,return=minimal',
    body: JSON.stringify({
      chat_id: chatId, meta_id: wamid, direccion: 'saliente', autor: humano ? 'bandeja' : 'automatico', tipo: 'template', texto,
      payload: cuerpo, enviado_at: new Date().toISOString(), ...(humano ? { enviado_por: por } : {}),
    }),
  });
  return '';
}

// Los toques que tocan (los saca /despachar). Cada chat se reclama borrando su seg_proximo_at con la
// misma fecha que se leyó: si dos relojes se cruzan, solo uno lo toma. No se reintenta solo.
async function seguimientos(): Promise<{ vistos: number; enviados: number }> {
  if (!segEncendido() || !enHorario(Date.now())) return { vistos: 0, enviados: 0 };
  const ahora = encodeURIComponent(new Date().toISOString());
  const chats = (await db(`mensajes_chats?select=id,nombre,seg_toque,seg_proximo_at,seg_cotizado_at,seg_producto`
    + `&seg_proximo_at=lte.${ahora}&seg_estado=eq.activo&tomado_por=is.null&deleted_at=is.null&canal=eq.whatsapp`
    + `&order=seg_proximo_at.asc&limit=5`)) ?? [];
  let enviados = 0;
  for (const c of chats) {
    const tomo = await dbCrudo(`mensajes_chats?id=eq.${c.id}&seg_proximo_at=eq.${encodeURIComponent(c.seg_proximo_at)}`, {
      method: 'PATCH', prefer: 'return=representation', body: JSON.stringify({ seg_proximo_at: null }),
    });
    if (!tomo.ok || !Array.isArray(tomo.cuerpo) || !tomo.cuerpo.length) continue;
    const n = Number(c.seg_toque) || 0;                      // toques ya enviados: 0 o 1
    if (n >= SEG_PLANTILLA.length) continue;
    const nombre = nombreDePila(c.nombre);
    const [link] = (await db(`mensajes_links?select=codigo&chat_id=eq.${c.id}&deleted_at=is.null&enviado_at=not.is.null&order=id.desc&limit=1`)) ?? [];
    if (!nombre || !c.seg_producto || !link?.codigo) {
      console.log('seg: sin datos para la plantilla', c.id, !!nombre, !!c.seg_producto, !!link?.codigo);
      continue;
    }
    const cot = Date.parse(c.seg_cotizado_at) || Date.now();
    const clave = 'seg-' + String(c.id).padStart(10, '0') + '-' + Math.floor(cot / 1000) + '-' + (n + 1);
    const mal = await enviarPlantilla(c.id, SEG_PLANTILLA[n], [nombre, c.seg_producto], link.codigo, clave, AUTO_POR);
    if (mal) { console.error('seg: no salió', c.id, SEG_PLANTILLA[n], mal); continue; }
    enviados++;
    const sig = n + 1 < SEG_DIAS.length ? new Date(horaDeToque(cot, SEG_DIAS[n + 1])).toISOString() : null;
    await db(`mensajes_chats?id=eq.${c.id}`, {
      method: 'PATCH', body: JSON.stringify({ seg_toque: n + 1, seg_proximo_at: sig }),
    }).catch((e) => console.error('seg: no quedó el siguiente', c.id, String(e)));
  }
  return { vistos: chats.length, enviados };
}

// POST /seguimiento { chat_id, accion: 'pausar' | 'reanudar' | 'retomar' } desde la pestaña Mensajes.
//   pausar/reanudar: el seguimiento automático de ese chat. Reanudar recalcula el próximo toque.
//   retomar: manda la plantilla «retomar» a un chat que quedó más de 24 h sin respuesta nuestra.
async function seguimientoRuta(req: Request) {
  const yo = await quienEs(req);
  if (!yo) return jsonP({ error: 'Tu sesión venció o tu cuenta no tiene acceso. Vuelve a entrar.' }, 401);
  let b: any;
  try { b = JSON.parse(await req.text()); } catch { return jsonP({ error: 'JSON inválido' }, 400); }
  const chatId = Number(b?.chat_id);
  const accion = String(b?.accion ?? '');
  if (!Number.isInteger(chatId) || chatId <= 0) return jsonP({ error: 'Falta el chat.' }, 400);
  const [c] = await db(`mensajes_chats?select=id,nombre,tomado_por,deleted_at,seg_estado,seg_toque,seg_cotizado_at,ultimo_entrante_at&id=eq.${chatId}`);
  if (!c || c.deleted_at) return jsonP({ error: 'Ese chat no existe.' }, 404);

  if (accion === 'pausar') {
    if (c.seg_estado === 'no_contactar') return jsonP({ ok: true, repetido: true });
    await db(`mensajes_chats?id=eq.${chatId}`, { method: 'PATCH', body: JSON.stringify({ seg_estado: 'pausado', seg_proximo_at: null }) });
    console.log('seg pausa', chatId, 'por', yo.email);
    return jsonP({ ok: true });
  }
  if (accion === 'reanudar') {
    if (c.seg_estado === 'no_contactar' && yo.email !== DUENO) return jsonP({ error: 'El cliente dijo que no le interesa. Solo Tomás lo puede reactivar.' }, 403);
    const n = Number(c.seg_toque) || 0;
    const cot = Date.parse(c.seg_cotizado_at ?? '');
    const respondio = Date.parse(c.ultimo_entrante_at ?? '') > cot;
    let prox: string | null = null;
    if (!c.tomado_por && !isNaN(cot) && !respondio && n < SEG_DIAS.length) {
      // nunca antes de mañana: así no salen dos plantillas en días seguidos por apretar el botón
      const manana = Date.now() + 86400000;
      prox = new Date(horaDeToque(Math.max(cot + SEG_DIAS[n] * 86400000, manana), 0)).toISOString();
    }
    await db(`mensajes_chats?id=eq.${chatId}`, { method: 'PATCH', body: JSON.stringify({ seg_estado: 'activo', seg_proximo_at: prox }) });
    console.log('seg reanuda', chatId, 'por', yo.email, prox);
    return jsonP({ ok: true, proximo: prox });
  }
  if (accion === 'retomar') {
    if (c.tomado_por && String(c.tomado_por).toLowerCase() !== yo.email && yo.email !== DUENO) {
      return jsonP({ error: 'Este chat lo lleva otra persona.' }, 403);
    }
    const nombre = nombreDePila(c.nombre);
    if (!nombre) return jsonP({ error: 'El chat no tiene un nombre de pila para la plantilla. Escríbele desde el celular.' }, 422);
    const clave = 'retomar-' + String(chatId).padStart(10, '0') + '-' + Math.floor(Date.parse(c.ultimo_entrante_at ?? '') / 1000 || 0);
    if (Date.parse(c.ultimo_entrante_at ?? '') > Date.now() - 24 * 3600000) {
      return jsonP({ error: 'La ventana de 24 horas sigue abierta: respóndele con un mensaje normal.' }, 422);
    }
    const mal = await enviarPlantilla(chatId, 'retomar', [nombre], null, clave, yo.email);
    if (mal) return jsonP({ error: mal, definitivo: true }, 422);
    return jsonP({ ok: true });
  }
  return jsonP({ error: 'Acción desconocida.' }, 400);
}

// ── /conocimiento: la revisión del 5558 sube corpus y guía ────────────────
// La puerta de las rutas propias: null si el secreto calza, o la respuesta de rechazo.
function puertaPropia(req: Request): Response | null {
  const esperado = (Deno.env.get('CONOCIMIENTO_TOKEN') || '').trim();
  if (esperado.length < 32) return json({ error: 'CONOCIMIENTO_TOKEN sin configurar' }, 500);
  if (!iguales((req.headers.get('x-conocimiento-token') || '').trim(), esperado)) return json({ error: 'no autorizado' }, 401);
  return null;
}

// ── /suscribir: la app de Meta empieza a recibir los mensajes de la cuenta de WhatsApp ──
// Se corre UNA vez después de cargar WA_TOKEN. No envía nada a ningún cliente. Repetirlo no daña.
// Devuelve además la lista de apps suscritas: si aparece una que no es «Casa Zaru Bandeja»
// (p. ej. la de ManyChat), esa app todavía recibe los mensajes y hay que sacarla.
async function suscribir(req: Request) {
  const no = puertaPropia(req);
  if (no) return no;
  const token = (Deno.env.get('WA_TOKEN') ?? '').trim();
  const waba = (Deno.env.get('WA_BUSINESS_ACCOUNT_ID') ?? '').trim();
  if (!token || !/^\d{6,20}$/.test(waba)) return json({ error: 'WA_TOKEN o WA_BUSINESS_ACCOUNT_ID sin configurar' }, 500);
  const u = `https://graph.facebook.com/v25.0/${waba}/subscribed_apps`;
  const h = { Authorization: 'Bearer ' + token };
  const alta = await fetch(u, { method: 'POST', headers: h });
  const altaCuerpo = await alta.json().catch(() => null);
  const lista = await fetch(u, { headers: h });
  const listaCuerpo = await lista.json().catch(() => null);
  return json({
    ok: alta.ok && altaCuerpo?.success === true,
    alta: { status: alta.status, respuesta: altaCuerpo },
    suscritas: (listaCuerpo?.data ?? []).map((a: any) => ({
      id: a.whatsapp_business_api_data?.id, nombre: a.whatsapp_business_api_data?.name,
    })),
    lista_status: lista.status,
  }, alta.ok ? 200 : 502);
}

const RESULTADOS = ['compró', 'siguió', 'silencio', 'perdido', 'pendiente'];

async function conocimiento(req: Request) {
  const no = puertaPropia(req);
  if (no) return no;
  const t = await req.text();
  if (t.length > MAX_BYTES) return json({ error: 'demasiado grande' }, 413);
  let b: { ejemplos?: any[]; guia?: string };
  try { b = JSON.parse(t); } catch { return json({ error: 'JSON inválido' }, 400); }

  const filas = [];
  for (const e of b.ejemplos ?? []) {
    if (!e?.cliente || !e?.respuesta || !e?.intencion || !/^\d{4}-\d{2}-\d{2}$/.test(e.fecha ?? '')) continue;
    if (!['modelo', 'ok', 'evitar'].includes(e.calidad)) continue;
    filas.push({
      clave: await hex('SHA-256', [e.fecha, e.cliente, e.respuesta].join('|')),
      fuente: '5558', fecha: e.fecha, intencion: String(e.intencion).slice(0, 40),
      producto: e.producto ?? null, cliente: String(e.cliente).slice(0, 2000),
      respuesta: String(e.respuesta).slice(0, 4000), calidad: e.calidad,
      // Un valor fuera de la lista haría que la base rechace el lote entero: se guarda vacío.
      resultado_7d: RESULTADOS.includes(e.resultado_7d) ? e.resultado_7d : null,
      por_que: e.por_que ? String(e.por_que).slice(0, 500) : null,
    });
  }
  // merge-duplicates: si la revisión reevalúa una línea (resultado_7d, calidad), se actualiza.
  if (filas.length) await db('mensajes_ejemplos?on_conflict=clave', {
    method: 'POST', prefer: 'resolution=merge-duplicates,return=minimal', body: JSON.stringify(filas),
  });
  let guia = false;
  if (typeof b.guia === 'string' && b.guia.trim().length >= 50) {
    const [ult] = await db('mensajes_guia?select=texto&order=id.desc&limit=1');
    if (ult?.texto !== b.guia) {
      await db('mensajes_guia', { method: 'POST', prefer: 'return=minimal', body: JSON.stringify({ texto: b.guia }) });
      guia = true;
    }
  }
  return json({ ok: true, ejemplos: filas.length, guia_nueva: guia });
}

// ── Rutas del panel: /enviar y /tomar (con la sesión de un usuario del panel) ──────────────
const DUENO = 'hola@casazaru.cl';
const ORIGEN_PANEL = 'https://cotizador.casazaru.cl';

function cors(): Record<string, string> {
  return {
    'Access-Control-Allow-Origin': ORIGEN_PANEL,
    'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Access-Control-Max-Age': '600',
    'Vary': 'Origin',
  };
}
function jsonP(cuerpo: unknown, status = 200) {
  return new Response(JSON.stringify(cuerpo), { status, headers: { 'Content-Type': 'application/json', ...cors() } });
}

// Como db(), pero devuelve el estado y el cuerpo en vez de botar: aquí importa POR QUÉ rechazó la base.
async function dbCrudo(ruta: string, init: RequestInit & { prefer?: string } = {}) {
  const llave = llaveServicio();
  const r = await fetch(BASE + ruta, {
    ...init,
    headers: {
      apikey: llave, Authorization: 'Bearer ' + llave, 'Content-Type': 'application/json',
      ...(init.prefer ? { Prefer: init.prefer } : {}),
    },
  });
  const t = await r.text();
  let cuerpo: any = null;
  try { cuerpo = t ? JSON.parse(t) : null; } catch (_e) { cuerpo = null; }
  return { ok: r.ok, status: r.status, cuerpo };
}

// Quién llama: el token del usuario se valida contra Supabase Auth, y tiene que ser el dueño o un
// vendedor activo (lo mismo que mensajes_puede_leer() en la base).
async function quienEs(req: Request): Promise<{ email: string } | null> {
  const tok = (req.headers.get('authorization') ?? '').replace(/^Bearer\s+/i, '').trim();
  if (tok.length < 20) return null;
  let u: any = null;
  for (const k of [llaveServicio(), Deno.env.get('SUPABASE_ANON_KEY') ?? ''].filter(Boolean)) {
    const r = await fetch((Deno.env.get('SUPABASE_URL') ?? '') + '/auth/v1/user', {
      headers: { apikey: k, Authorization: 'Bearer ' + tok },
    });
    if (r.ok) { u = await r.json().catch(() => null); break; }
    await r.text().catch(() => '');
  }
  const email = String(u?.email ?? '').trim().toLowerCase();
  if (!email) return null;
  if (email === DUENO) return { email };
  const v = await db('vendedores?select=email&activo=is.true');
  return (v ?? []).some((x: any) => String(x.email ?? '').trim().toLowerCase() === email) ? { email } : null;
}

// POST /foto {mensaje_id}: la foto que mandó el cliente, para verla en la bandeja (10-12-2026, pedido del
// dueño: «dale que se vean las fotos»). Solo el equipo (quienEs). La función pide la media a Meta con
// WA_TOKEN y devuelve los bytes: el token y la url de Meta nunca llegan al navegador. Meta guarda la media
// unos 30 días; después responde 410 y el panel dice que ya no está. No guarda nada.
async function fotoRuta(req: Request) {
  const yo = await quienEs(req);
  if (!yo) return jsonP({ error: 'Tu sesión venció o tu cuenta no tiene acceso. Vuelve a entrar.' }, 401);
  const token = (Deno.env.get('WA_TOKEN') ?? '').trim();
  if (!token) return jsonP({ error: 'Sin configurar.' }, 500);
  const b = await req.json().catch(() => null);
  const id = Number(b?.mensaje_id);
  if (!Number.isInteger(id) || id <= 0) return jsonP({ error: 'mensaje_id inválido' }, 400);
  const [m] = await db(`mensajes?select=tipo,payload&id=eq.${id}`);
  if (!m) return jsonP({ error: 'No existe ese mensaje.' }, 404);
  const p = m.payload ?? {};
  const media = p.image ?? p.sticker ?? (String(p.document?.mime_type ?? '').startsWith('image/') ? p.document : null);
  const mediaId = String(media?.id ?? '');
  if (!/^\d{5,30}$/.test(mediaId)) return jsonP({ error: 'El mensaje no trae foto.' }, 404);
  const r1 = await fetch(`https://graph.facebook.com/v25.0/${mediaId}`, { headers: { Authorization: 'Bearer ' + token } });
  const info = await r1.json().catch(() => null);
  if (!r1.ok || !info?.url) return jsonP({ error: 'La foto ya no está en WhatsApp.' }, 410);
  const tipo = String(info.mime_type ?? media.mime_type ?? '');
  if (!/^image\/(jpeg|png|webp|gif)$/.test(tipo)) return jsonP({ error: 'No es una imagen.' }, 415);
  if (Number(info.file_size ?? 0) > 16 * 1024 * 1024) return jsonP({ error: 'La foto es demasiado grande.' }, 413);
  const r2 = await fetch(String(info.url), { headers: { Authorization: 'Bearer ' + token } });
  if (!r2.ok) return jsonP({ error: 'No se pudo bajar la foto.' }, 502);
  return new Response(r2.body, { status: 200, headers: {
    'Content-Type': tipo, 'Cache-Control': 'private, max-age=86400', 'X-Content-Type-Options': 'nosniff', ...cors() } });
}

// Candado de envío: cerrado por defecto. Ver el encabezado (ENVIO_SOLO_CHATS / ENVIO_ABIERTO).
function sePuedeEnviarA(chatId: number): boolean {
  if ((Deno.env.get('ENVIO_ABIERTO') ?? '').trim().toLowerCase() === 'si') return true;
  const solo = (Deno.env.get('ENVIO_SOLO_CHATS') ?? '').split(',').map((s) => s.trim()).filter(Boolean);
  return solo.includes(String(chatId));
}

async function enviar(req: Request) {
  const yo = await quienEs(req);
  if (!yo) return jsonP({ error: 'Tu sesión venció o tu cuenta no tiene acceso. Vuelve a entrar.' }, 401);
  const token = (Deno.env.get('WA_TOKEN') ?? '').trim();
  const phone = (Deno.env.get('WA_PHONE_NUMBER_ID') ?? '').trim();
  if (!token || !/^\d{6,20}$/.test(phone)) return jsonP({ error: 'El envío no está configurado.' }, 500);

  const t = await req.text();
  if (t.length > 20000) return jsonP({ error: 'El mensaje es demasiado largo.' }, 413);
  let b: any;
  try { b = JSON.parse(t); } catch { return jsonP({ error: 'JSON inválido' }, 400); }
  const chatId = Number(b?.chat_id);
  const clave = String(b?.clave ?? '');
  const texto = String(b?.texto ?? '').replace(/\r\n/g, '\n').trim();
  const borradorId = b?.borrador_id == null ? null : Number(b.borrador_id);
  if (!Number.isInteger(chatId) || chatId <= 0) return jsonP({ error: 'Falta el chat.' }, 400);
  if (!/^[A-Za-z0-9-]{16,80}$/.test(clave)) return jsonP({ error: 'Falta la clave del envío.' }, 400);
  if (!texto) return jsonP({ error: 'El mensaje está vacío.' }, 400);
  if (texto.length > 4000) return jsonP({ error: 'El mensaje es demasiado largo.' }, 400);
  if (texto.indexOf('[LINK_') !== -1) return jsonP({ error: 'El mensaje trae una marca de link sin completar. Bórrala o pega el link.' }, 400);
  if (borradorId !== null && (!Number.isInteger(borradorId) || borradorId <= 0)) return jsonP({ error: 'Borrador inválido.' }, 400);
  if (!sePuedeEnviarA(chatId)) {
    return jsonP({ error: 'El envío está en modo de prueba y todavía no está habilitado para este chat.', definitivo: true }, 403);
  }

  const [chat] = await db(`mensajes_chats?select=id,canal,contacto_id,deleted_at&id=eq.${chatId}`);
  if (!chat || chat.deleted_at) return jsonP({ error: 'Ese chat no existe.', definitivo: true }, 404);
  if (chat.canal === 'whatsapp' && !conNumero(chat.contacto_id)) {
    return jsonP({ error: 'Este cliente escribe con nombre de usuario, sin número: respóndele desde el celular del 0141.', definitivo: true }, 422);
  }

  // 1) Reserva. Las reglas las aplica la base (0006): si la reserva no entra, no se envía nada.
  const res = await dbCrudo('mensajes_envios', {
    method: 'POST', prefer: 'return=representation',
    body: JSON.stringify({ clave, chat_id: chatId, borrador_id: borradorId, texto, por: yo.email }),
  });
  if (!res.ok) {
    if (res.cuerpo?.code === '23505') {          // misma clave: ese envío ya se procesó (doble clic o reintento)
      const [prev] = await db(`mensajes_envios?select=id,estado,error,created_at&clave=eq.${clave}`);
      if (prev?.estado === 'enviado') return jsonP({ ok: true, repetido: true });
      if (prev?.estado === 'enviando') {
        if (Date.now() - new Date(prev.created_at).getTime() < 120000) {
          return jsonP({ error: 'Ese mensaje se está enviando. Espera unos segundos y actualiza.', repetido: true }, 409);
        }
        await dbCrudo(`mensajes_envios?id=eq.${prev.id}&estado=eq.enviando`, {
          method: 'PATCH', body: JSON.stringify({ estado: 'fallo', error: 'quedó a medias: no se sabe si salió' }),
        });
        return jsonP({ error: 'Ese envío quedó a medias. Mira en el chat si el mensaje salió antes de volver a enviarlo.', repetido: true, definitivo: true }, 409);
      }
      return jsonP({ error: 'Ese envío ya había fallado: ' + (prev?.error ?? 'sin detalle'), repetido: true, definitivo: true }, 409);
    }
    const m = String(res.cuerpo?.message ?? '');
    if (m.indexOf('ENVIO RECHAZADO: ') === 0) return jsonP({ error: m.slice('ENVIO RECHAZADO: '.length), definitivo: true }, 422);
    console.error('reserva', res.status, JSON.stringify(res.cuerpo ?? null).slice(0, 300));
    return jsonP({ error: 'La base no aceptó el envío.', definitivo: true }, 422);
  }
  const reserva = res.cuerpo?.[0];
  if (!reserva?.id) return jsonP({ error: 'La base no confirmó la reserva del envío.', definitivo: true }, 500);

  // 2) Meta: un solo mensaje de texto, dentro de la ventana de 24 horas.
  let cuerpo: any = null;
  let status = 0;
  try {
    const r = await fetch(`https://graph.facebook.com/v25.0/${phone}/messages`, {
      method: 'POST',
      headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        messaging_product: 'whatsapp', recipient_type: 'individual', to: chat.contacto_id,
        type: 'text', text: { preview_url: texto.indexOf('http') !== -1, body: texto },
      }),
    });
    status = r.status;
    cuerpo = await r.json().catch(() => null);
  } catch (e) {
    cuerpo = { error: { message: 'no se pudo conectar con Meta (' + String(e).slice(0, 120) + ')' } };
  }
  const wamid = cuerpo?.messages?.[0]?.id;
  if (!wamid) {
    const err = String(cuerpo?.error?.message ?? ('HTTP ' + status)).slice(0, 600);
    await dbCrudo(`mensajes_envios?id=eq.${reserva.id}`, { method: 'PATCH', body: JSON.stringify({ estado: 'fallo', error: err }) });
    return jsonP({ error: 'Meta no aceptó el mensaje: ' + err, definitivo: true }, 502);
  }

  // 3) Registro: primero la reserva (el mensaje ya salió), después el mensaje y el borrador.
  await dbCrudo(`mensajes_envios?id=eq.${reserva.id}`, { method: 'PATCH', body: JSON.stringify({ estado: 'enviado', meta_id: wamid }) });
  let aviso = '';
  try {
    await db('mensajes?on_conflict=meta_id', {
      method: 'POST', prefer: 'resolution=ignore-duplicates,return=minimal',
      body: JSON.stringify({
        chat_id: chatId, meta_id: wamid, direccion: 'saliente', autor: 'bandeja', tipo: 'text', texto,
        payload: cuerpo, enviado_at: new Date().toISOString(), enviado_por: yo.email,
      }),
    });
    if (borradorId !== null) {
      const [bo] = await db(`mensajes_borradores?select=id,texto&id=eq.${borradorId}&chat_id=eq.${chatId}`);
      if (bo) {
        await db(`mensajes_borradores?id=eq.${borradorId}&estado=eq.pendiente`, {
          method: 'PATCH',
          body: JSON.stringify({
            estado: String(bo.texto).trim() === texto ? 'enviado' : 'editado_enviado', texto_final: texto, aprobado_por: yo.email,
          }),
        });
      }
    }
    await db(`mensajes_borradores?chat_id=eq.${chatId}&estado=eq.pendiente`, { method: 'PATCH', body: JSON.stringify({ estado: 'caducado' }) });
  } catch (e) {
    console.error('registro tras envio', chatId, String(e));
    aviso = 'El mensaje salió, pero no quedó completo en el historial.';
  }
  return jsonP(aviso ? { ok: true, aviso } : { ok: true });
}

async function tomar(req: Request) {
  const yo = await quienEs(req);
  if (!yo) return jsonP({ error: 'Tu sesión venció o tu cuenta no tiene acceso. Vuelve a entrar.' }, 401);
  let b: any;
  try { b = JSON.parse(await req.text()); } catch { return jsonP({ error: 'JSON inválido' }, 400); }
  const chatId = Number(b?.chat_id);
  if (!Number.isInteger(chatId) || chatId <= 0) return jsonP({ error: 'Falta el chat.' }, 400);
  const r = await dbCrudo(`mensajes_chats?id=eq.${chatId}&tomado_por=is.null&deleted_at=is.null`, {
    method: 'PATCH', prefer: 'return=representation',
    body: JSON.stringify({ estado: 'de_cesar', tomado_por: yo.email, tomado_at: new Date().toISOString() }),
  });
  if (r.ok && Array.isArray(r.cuerpo) && r.cuerpo.length) return jsonP({ ok: true });
  const [c] = await db(`mensajes_chats?select=tomado_por&id=eq.${chatId}`);
  if (!c) return jsonP({ error: 'Ese chat no existe.' }, 404);
  if (c.tomado_por) return jsonP({ error: String(c.tomado_por).toLowerCase() === yo.email ? 'Ya lo tenías tomado.' : 'Ese chat ya lo tomó otra persona.' }, 409);
  return jsonP({ error: 'No se pudo tomar el chat.' }, 500);
}

// POST /soltar { chat_id }: el chat vuelve al asistente (26-11-2026). Lo puede hacer el dueño o quien lo
// lleva. Desde ahí el asistente vuelve a responder solo cuando el cliente escriba (si el modo lo permite).
async function soltar(req: Request) {
  const yo = await quienEs(req);
  if (!yo) return jsonP({ error: 'Tu sesión venció o tu cuenta no tiene acceso. Vuelve a entrar.' }, 401);
  let b: any;
  try { b = JSON.parse(await req.text()); } catch { return jsonP({ error: 'JSON inválido' }, 400); }
  const chatId = Number(b?.chat_id);
  if (!Number.isInteger(chatId) || chatId <= 0) return jsonP({ error: 'Falta el chat.' }, 400);
  const [c] = await db(`mensajes_chats?select=tomado_por,deleted_at&id=eq.${chatId}`);
  if (!c || c.deleted_at) return jsonP({ error: 'Ese chat no existe.' }, 404);
  if (!c.tomado_por) return jsonP({ ok: true, repetido: true });
  const lleva = String(c.tomado_por).toLowerCase();
  if (yo.email !== DUENO && lleva !== yo.email) return jsonP({ error: 'Solo quien lleva el chat o Tomás lo pueden devolver al asistente.' }, 403);
  const r = await dbCrudo(`mensajes_chats?id=eq.${chatId}&tomado_por=eq.${encodeURIComponent(c.tomado_por)}`, {
    method: 'PATCH', prefer: 'return=representation',
    body: JSON.stringify({ estado: 'por_aprobar', tomado_por: null, tomado_at: null }),
  });
  if (r.ok && Array.isArray(r.cuerpo) && r.cuerpo.length) {
    // Los borradores pendientes eran sugerencias para una persona: vuelven a ser del asistente.
    await db(`mensajes_borradores?chat_id=eq.${chatId}&estado=eq.pendiente`, { method: 'PATCH', body: JSON.stringify({ para: 'bandeja' }) }).catch(() => null);
    console.log('soltar', chatId, 'por', yo.email, 'antes', lleva);
    return jsonP({ ok: true });
  }
  return jsonP({ error: 'No se pudo devolver el chat. Actualiza y vuelve a intentar.' }, 409);
}

// POST /frases { accion: 'guardar' | 'borrar', ... }: el dueño corrige las frases de la casa (0017).
// La base vuelve a revisar todo (tipos, largos, signos de apertura, «nativa») y guarda la versión anterior.
const TIPOS_FRASE = ['fija', 'preferida', 'evitar'];
async function frasesRuta(req: Request) {
  const yo = await quienEs(req);
  if (!yo) return jsonP({ error: 'Tu sesión venció o tu cuenta no tiene acceso. Vuelve a entrar.' }, 401);
  if (yo.email !== DUENO) return jsonP({ error: 'Las frases las cambia solo Tomás.' }, 403);
  const t = await req.text();
  if (t.length > 8000) return jsonP({ error: 'Demasiado largo.' }, 413);
  let b: any;
  try { b = JSON.parse(t); } catch { return jsonP({ error: 'JSON inválido' }, 400); }
  const id = b?.id == null ? null : Number(b.id);
  if (id !== null && (!Number.isInteger(id) || id <= 0)) return jsonP({ error: 'Frase inválida.' }, 400);
  if (b?.accion === 'borrar') {
    if (id === null) return jsonP({ error: 'Falta la frase.' }, 400);
    const [f] = await db(`mensajes_frases?select=clave&id=eq.${id}&deleted_at=is.null`);
    if (!f) return jsonP({ error: 'Esa frase ya no existe.' }, 404);
    if (f.clave === 'aviso_cotiza' || f.clave === 'saludo') return jsonP({ error: 'Esta frase no se borra: puedes cambiar su texto.' }, 400);
    await db(`mensajes_frases?id=eq.${id}`, { method: 'PATCH', body: JSON.stringify({ deleted_at: new Date().toISOString(), updated_by: yo.email }) });
    return jsonP({ ok: true });
  }
  if (b?.accion !== 'guardar') return jsonP({ error: 'Acción desconocida.' }, 400);
  const tipo = String(b?.tipo ?? '');
  const cuando = String(b?.cuando ?? '').replace(/\s+/g, ' ').trim();
  const frase = String(b?.frase ?? '').replace(/\r\n/g, '\n').trim();
  const fila: Record<string, unknown> = { updated_by: yo.email };
  if (!TIPOS_FRASE.includes(tipo)) return jsonP({ error: 'Elige el tipo de frase.' }, 400);
  if (cuando.length < 3 || cuando.length > 300) return jsonP({ error: 'Escribe cuándo se usa (entre 3 y 300 letras).' }, 400);
  if (frase.length < 2 || frase.length > 800) return jsonP({ error: 'La frase debe tener entre 2 y 800 letras.' }, 400);
  if (tipo !== 'evitar' && PROHIBIDO.some((re) => re.test(frase))) return jsonP({ error: 'La frase usa algo prohibido: signos ¡ ¿, «nativa», «al tiro», «te animas» o «con gusto».' }, 400);
  fila.tipo = tipo; fila.cuando = cuando; fila.frase = frase;
  if (typeof b?.activo === 'boolean') fila.activo = b.activo;
  let r;
  if (id === null) {
    r = await dbCrudo('mensajes_frases', { method: 'POST', prefer: 'return=representation', body: JSON.stringify(fila) });
  } else {
    const [f] = await db(`mensajes_frases?select=clave,tipo&id=eq.${id}&deleted_at=is.null`);
    if (!f) return jsonP({ error: 'Esa frase ya no existe.' }, 404);
    // Las dos que usa el código no cambian de tipo ni se pausan.
    if ((f.clave === 'aviso_cotiza' || f.clave === 'saludo') && (tipo !== 'fija' || fila.activo === false)) {
      return jsonP({ error: 'Esta frase la usa el sistema: puedes cambiar su texto, pero no pausarla ni cambiarle el tipo.' }, 400);
    }
    if (f.clave === 'aviso_cotiza' && (frase.indexOf('[') !== -1 || frase.indexOf('http') !== -1 || frase.length > 300)) {
      return jsonP({ error: 'El aviso de cotización sale tal cual: sin corchetes, sin links y hasta 300 letras.' }, 400);
    }
    r = await dbCrudo(`mensajes_frases?id=eq.${id}&deleted_at=is.null`, { method: 'PATCH', prefer: 'return=representation', body: JSON.stringify(fila) });
  }
  if (r.ok && Array.isArray(r.cuerpo) && r.cuerpo.length) return jsonP({ ok: true, frase: r.cuerpo[0] });
  console.error('frases', r.status, JSON.stringify(r.cuerpo ?? null).slice(0, 300));
  return jsonP({ error: 'La base no aceptó la frase.' }, 422);
}

// ── Avisos al equipo: notificaciones del navegador (web push, migración 0014) ─────────────────
// Qué avisos tocan lo decide la base (mensajes_avisos_por_enviar). Aquí solo se reserva cada aviso en
// mensajes_avisos (unique por mensaje y tipo: no sale dos veces) y se le manda a cada dispositivo.
// Sin VAPID_PUBLICA / VAPID_PRIVADA no se reserva ni se manda nada.
// El bloque entre las marcas ⟦push-cripto⟧ se prueba tal cual en el navegador contra el ejemplo del
// RFC 8291 (.claude/prueba-push-cripto.html): por eso no usa nada propio de Deno ni tipos complejos.
// ⟦push-cripto⟧
function b64u(b: any): string {
  let s = '';
  for (let i = 0; i < b.length; i++) s += String.fromCharCode(b[i]);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
function deB64u(t: any): any {
  const s = String(t).replace(/-/g, '+').replace(/_/g, '/');
  const bin = atob(s + '='.repeat((4 - (s.length % 4)) % 4));
  const o = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) o[i] = bin.charCodeAt(i);
  return o;
}
function junta(partes: any): any {
  let n = 0;
  for (const p of partes) n += p.length;
  const o = new Uint8Array(n);
  let i = 0;
  for (const p of partes) { o.set(p, i); i += p.length; }
  return o;
}
async function hkdf(sal: any, ikm: any, info: any, bytes: any): Promise<any> {
  const k = await crypto.subtle.importKey('raw', ikm, 'HKDF', false, ['deriveBits']);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt: sal, info }, k, bytes * 8));
}
// Cifra `datos` para un navegador (RFC 8291, aes128gcm, un solo registro). `par` es el par efímero
// del servidor y `sal` los 16 bytes al azar: se reciben como argumento para poder probar con valores fijos.
async function cifrarCon(uaPub: any, secreto: any, datos: any, par: any, sal: any): Promise<any> {
  const te = new TextEncoder();
  const asPub = new Uint8Array(await crypto.subtle.exportKey('raw', par.publicKey));
  const uaKey = await crypto.subtle.importKey('raw', uaPub, { name: 'ECDH', namedCurve: 'P-256' }, false, []);
  const ecdh = new Uint8Array(await crypto.subtle.deriveBits({ name: 'ECDH', public: uaKey }, par.privateKey, 256));
  const ikm = await hkdf(secreto, ecdh, junta([te.encode('WebPush: info\0'), uaPub, asPub]), 32);
  const cek = await hkdf(sal, ikm, te.encode('Content-Encoding: aes128gcm\0'), 16);
  const nonce = await hkdf(sal, ikm, te.encode('Content-Encoding: nonce\0'), 12);
  const llave = await crypto.subtle.importKey('raw', cek, 'AES-GCM', false, ['encrypt']);
  const cifrado = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce }, llave, junta([datos, new Uint8Array([2])])));
  const cab = new Uint8Array(21);
  cab.set(sal, 0);
  cab[16] = 0; cab[17] = 0; cab[18] = 16; cab[19] = 0;   // tamaño de registro 4096
  cab[20] = asPub.length;                                 // 65
  return junta([cab, asPub, cifrado]);
}
// El encabezado Authorization (RFC 8292): un JWT firmado con la llave privada del servidor.
async function vapidAuth(origen: any, publica: any, llavePriv: any, expira: any, sujeto: any): Promise<any> {
  const te = new TextEncoder();
  const cab = b64u(te.encode(JSON.stringify({ typ: 'JWT', alg: 'ES256' })));
  const cu = b64u(te.encode(JSON.stringify({ aud: origen, exp: expira, sub: sujeto })));
  const firma = new Uint8Array(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, llavePriv, te.encode(cab + '.' + cu)));
  return 'vapid t=' + cab + '.' + cu + '.' + b64u(firma) + ', k=' + publica;
}
// ⟦/push-cripto⟧

// Solo los servicios de notificaciones de los navegadores: la función nunca llama a otra dirección.
const PUSH_HOSTS = [/^fcm\.googleapis\.com$/, /\.push\.services\.mozilla\.com$/, /\.notify\.windows\.com$/, /\.push\.apple\.com$/];
function endpointValido(e: string): boolean {
  try {
    const u = new URL(e);
    return u.protocol === 'https:' && !u.username && !u.port && e.length <= 1000 && PUSH_HOSTS.some((r) => r.test(u.hostname));
  } catch (_e) { return false; }
}
function vapid(): { pub: string; priv: string } | null {
  const pub = (Deno.env.get('VAPID_PUBLICA') ?? '').trim();
  const priv = (Deno.env.get('VAPID_PRIVADA') ?? '').trim();
  return pub && priv ? { pub, priv } : null;
}
let VAPID_LLAVE: CryptoKey | null = null;
async function mandarPush(s: any, carga: unknown, v: { pub: string; priv: string }): Promise<number> {
  if (!endpointValido(String(s.endpoint))) return 0;
  if (!VAPID_LLAVE) {
    VAPID_LLAVE = await crypto.subtle.importKey('pkcs8', deB64u(v.priv), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  }
  const par = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits']);
  const cuerpo = await cifrarCon(deB64u(s.p256dh), deB64u(s.auth), new TextEncoder().encode(JSON.stringify(carga)),
    par, crypto.getRandomValues(new Uint8Array(16)));
  const auth = await vapidAuth(new URL(s.endpoint).origin, v.pub, VAPID_LLAVE, Math.floor(Date.now() / 1000) + 12 * 3600, ORIGEN_PANEL);
  const r = await fetch(s.endpoint, {
    method: 'POST',
    headers: { 'Content-Encoding': 'aes128gcm', 'Content-Type': 'application/octet-stream', TTL: '10800', Urgency: 'high', Authorization: auth },
    body: cuerpo,
  });
  await r.text().catch(() => '');
  return r.status;
}
// Manda una carga a varios dispositivos y anota cómo le fue a cada uno. Devuelve cuántos la recibieron.
async function repartir(subs: any[], carga: unknown, v: { pub: string; priv: string }): Promise<number> {
  let ok = 0;
  await Promise.all(subs.map(async (s) => {
    let st = 0;
    try { st = await mandarPush(s, carga, v); } catch (e) { console.error('push', s.id, String(e)); }
    try {
      if (st >= 200 && st < 300) {
        ok++;
        const viejo = !s.ultimo_ok_at || Date.now() - new Date(s.ultimo_ok_at).getTime() > 24 * 3600000;
        if (s.fallos || viejo) {
          await db(`mensajes_push?id=eq.${s.id}`, { method: 'PATCH', body: JSON.stringify({ fallos: 0, ultimo_ok_at: new Date().toISOString() }) });
        }
      } else if (st === 404 || st === 410) {
        // el navegador ya no tiene esa inscripción: se da de baja (borrado lógico)
        await db(`mensajes_push?id=eq.${s.id}`, { method: 'PATCH', body: JSON.stringify({ deleted_at: new Date().toISOString() }) });
      } else {
        console.error('push estado', s.id, st);
        await db(`mensajes_push?id=eq.${s.id}`, { method: 'PATCH', body: JSON.stringify({ fallos: Math.min(1000, (Number(s.fallos) || 0) + 1) }) });
      }
    } catch (e) { console.error('push anota', s.id, String(e)); }
  }));
  return ok;
}
function horasMin(ms: number): string {
  const m = Math.max(0, Math.round(ms / 60000));
  if (m < 60) return m + ' min';
  const h = Math.floor(m / 60), r = m % 60;
  return h + ' h' + (r >= 5 ? ' ' + r + ' min' : '');
}
function cargaAviso(f: any): { t: string; b: string; c: number; k: string } {
  const n = String(f.nombre || 'Un cliente');
  if (f.tipo === 'espera') {
    return { t: n + ' espera hace ' + horasMin(Date.now() - new Date(f.desde).getTime()), b: 'Todavía no tiene respuesta. ' + String(f.texto || ''), c: f.chat_id, k: 'espera' };
  }
  if (f.tipo === 'cierra') {
    return { t: 'Se cierra en ' + horasMin(new Date(f.cierra_at).getTime() - Date.now()) + ': ' + n, b: 'Después de eso ya no se le puede escribir desde la bandeja.', c: f.chat_id, k: 'cierra' };
  }
  return { t: n + ' escribió', b: String(f.texto || ''), c: f.chat_id, k: 'nuevo' };
}
// Reserva y manda los avisos que tocan. La llaman el webhook (apenas queda listo un borrador) y la
// base cada minuto (POST /avisos, pg_cron). Llamarla de más no repite nada.
async function procesarAvisos(): Promise<Record<string, unknown>> {
  const v = vapid();
  if (!v) return { ok: true, configurado: false };
  const filas = (await db('rpc/mensajes_avisos_por_enviar', { method: 'POST', body: '{}' })) ?? [];
  if (!filas.length) return { ok: true, tocan: 0, avisos: 0, entregados: 0 };
  const subs = (await db('mensajes_push?select=id,endpoint,p256dh,auth,recordatorios,fuera_horario,fallos,ultimo_ok_at&deleted_at=is.null&fallos=lt.20')) ?? [];
  let avisos = 0, entregados = 0;
  for (const f of filas.slice(0, 20)) {
    const res = await db('mensajes_avisos?on_conflict=mensaje_id,tipo', {
      method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation',
      body: JSON.stringify({ tipo: f.tipo, chat_id: f.chat_id, mensaje_id: f.mensaje_id }),
    });
    if (!res?.length) continue;                    // otra llamada lo reservó primero
    avisos++;
    // nuevo: a todos en horario, y fuera de horario solo a quien lo pidió. Recordatorios: a quien los tiene activos.
    const dest = subs.filter((s: any) => f.tipo === 'nuevo' ? (f.en_horario || s.fuera_horario) : s.recordatorios);
    const ok = dest.length ? await repartir(dest, cargaAviso(f), v) : 0;
    entregados += ok;
    await db(`mensajes_avisos?id=eq.${res[0].id}`, { method: 'PATCH', body: JSON.stringify({ destinos: dest.length, entregados: ok }) });
  }
  return { ok: true, tocan: filas.length, avisos, entregados };
}

// POST /push (sesión del panel): inscribe, consulta, da de baja o prueba los avisos de UN dispositivo.
//   { accion: 'clave' }                                              → la llave pública para inscribirse
//   { accion: 'guardar', endpoint, p256dh, auth, recordatorios, fuera_horario, dispositivo }
//   { accion: 'estado' | 'quitar' | 'prueba', endpoint }
async function push(req: Request) {
  const yo = await quienEs(req);
  if (!yo) return jsonP({ error: 'Tu sesión venció o tu cuenta no tiene acceso. Vuelve a entrar.' }, 401);
  let b: any;
  try { b = JSON.parse(await req.text()); } catch { return jsonP({ error: 'JSON inválido' }, 400); }
  const accion = String(b?.accion ?? '');
  const v = vapid();
  if (accion === 'clave') {
    return v ? jsonP({ ok: true, publica: v.pub }) : jsonP({ error: 'Los avisos todavía no están configurados.' }, 503);
  }
  const endpoint = String(b?.endpoint ?? '');
  if (!endpointValido(endpoint)) return jsonP({ error: 'Este navegador no es compatible con los avisos.' }, 400);
  const fila = `mensajes_push?endpoint=eq.${encodeURIComponent(endpoint)}`;
  if (accion === 'guardar') {
    let llaveOk = false;
    try {
      const k = deB64u(String(b?.p256dh ?? '')), a = deB64u(String(b?.auth ?? ''));
      llaveOk = k.length === 65 && k[0] === 4 && a.length === 16;
    } catch (_e) { llaveOk = false; }
    if (!llaveOk) return jsonP({ error: 'El navegador entregó una inscripción inválida. Desactiva y vuelve a activar los avisos.' }, 400);
    await db('mensajes_push?on_conflict=endpoint', {
      method: 'POST', prefer: 'resolution=merge-duplicates,return=minimal',
      body: JSON.stringify({
        usuario: yo.email, endpoint, p256dh: String(b.p256dh), auth: String(b.auth),
        recordatorios: b?.recordatorios !== false, fuera_horario: b?.fuera_horario === true,
        dispositivo: String(b?.dispositivo ?? '').slice(0, 200) || null, deleted_at: null, fallos: 0,
      }),
    });
    return jsonP({ ok: true });
  }
  const [s] = (await db(fila + '&select=id,usuario,endpoint,p256dh,auth,recordatorios,fuera_horario,fallos,ultimo_ok_at,deleted_at')) ?? [];
  const mio = !!s && !s.deleted_at && String(s.usuario) === yo.email;
  if (accion === 'estado') {
    return jsonP({ ok: true, activo: mio, recordatorios: mio ? !!s.recordatorios : true, fuera_horario: mio ? !!s.fuera_horario : false, configurado: !!v });
  }
  if (accion === 'quitar') {
    if (mio) await db(`mensajes_push?id=eq.${s.id}`, { method: 'PATCH', body: JSON.stringify({ deleted_at: new Date().toISOString() }) });
    return jsonP({ ok: true });
  }
  if (accion === 'prueba') {
    if (!v) return jsonP({ error: 'Los avisos todavía no están configurados.' }, 503);
    if (!mio) return jsonP({ error: 'Este dispositivo no tiene los avisos activados.' }, 409);
    const hace = encodeURIComponent(new Date(Date.now() - 10 * 60000).toISOString());
    const antes = (await db(`mensajes_avisos?select=id&tipo=eq.prueba&usuario=eq.${encodeURIComponent(yo.email)}&created_at=gte.${hace}`)) ?? [];
    if (antes.length >= 5) return jsonP({ error: 'Ya pediste varios avisos de prueba. Espera unos minutos.' }, 429);
    const [a] = await db('mensajes_avisos', { method: 'POST', prefer: 'return=representation', body: JSON.stringify({ tipo: 'prueba', usuario: yo.email, destinos: 1 }) });
    const ok = await repartir([s], { t: 'Aviso de prueba', b: 'Así se verá cuando un cliente escriba a la bandeja.', c: 0, k: 'prueba' }, v);
    await db(`mensajes_avisos?id=eq.${a.id}`, { method: 'PATCH', body: JSON.stringify({ entregados: ok }) });
    return ok ? jsonP({ ok: true }) : jsonP({ error: 'El servicio de notificaciones no aceptó el aviso. Desactiva y vuelve a activar los avisos en este dispositivo.' }, 502);
  }
  return jsonP({ error: 'Acción desconocida.' }, 400);
}

// ── Simulador (27-11) ─────────────────────────────────────────────────────
// POST /simular: lo que el asistente le respondería a una conversación dada, con el mismo prompt, las
// mismas reglas en código y los mismos tiempos, pero SIN escribir en la base ni enviar nada (el link de
// cotización es de mentira). Solo el dueño. Sirve para pasar chats reales del 5558 por el asistente.
// Cuerpo: { nombre, canal?, origen?, derivado?, telefono?, mensajes: [{ autor: 'cliente'|'cesar', texto, tipo?, enviado_at }] }
// No aplica la regla de «cliente antiguo» (chat de más de 7 días): los chats del 5558 casi todos lo son.
async function simular(req: Request) {
  const yo = await quienEs(req);
  if (!yo || yo.email !== DUENO) return jsonP({ error: 'Solo el dueño.' }, 403);
  const b = await req.json().catch(() => null);
  const hist = Array.isArray(b?.mensajes) ? b.mensajes.slice(-30).map((m: any) => ({
    autor: m.autor === 'cliente' ? 'cliente' : 'cesar', tipo: m.tipo ?? 'text',
    texto: m.texto == null ? null : String(m.texto).slice(0, 4000), enviado_at: String(m.enviado_at ?? ''),
  })) : [];
  const ult = hist[hist.length - 1];
  if (!ult || ult.autor !== 'cliente' || isNaN(Date.parse(ult.enviado_at))) return jsonP({ error: 'El último mensaje tiene que ser del cliente, con fecha.' }, 400);
  const c = { canal: b.canal === 'instagram' ? 'instagram' : 'whatsapp', nombre: b.nombre ? String(b.nombre).slice(0, 80) : null,
    tomado_por: null, toques_sin_respuesta: 0, origen: b.origen ?? null };
  if (ult.tipo === 'audio' && !ult.texto) {
    return jsonP({ texto: '', revision: { necesita_humano: true, motivo: 'mandó un audio: escúchalo y contéstale tú' }, auto: false });
  }
  const frases = await frasesVivas();
  const llego = Date.parse(ult.enviado_at);
  const p = await pensar(c, hist, llego, frases);
  if (p.falla) return jsonP({ texto: '', revision: { necesita_humano: true, motivo: 'el asistente no respondió', falla: p.falla }, auto: false });
  if (p.noResponde) return jsonP({ texto: '', no_responde: true, revision: { necesita_humano: false, motivo: 'el cliente cerró: no se responde' }, auto: false, modelo: p.modelo });
  let texto = p.texto;
  let linkCot: { producto: string; url: string } | null = null;
  let cotMal = '';
  texto = conMarca(texto, p.res);
  if (texto.indexOf(MARCA_COT) !== -1 || p.res.cotizar != null) {
    const { a, mal } = chequeoCot(texto, p.res, c, p.recientes);
    cotMal = mal;
    if (!cotMal && a) {
      linkCot = { producto: a.producto, url: linkCotizacion(a.producto, 'SIMULADO') };
      texto = texto.replace(MARCA_COT, linkCot.url);
    }
    if (!linkCot) texto = texto.split(MARCA_COT).join('').replace(/\n{3,}/g, '\n\n').trim();
  }
  const paga = PAGA_YA2.test(plano(ult.texto ?? ''));
  // Teléfono opcional: si viene, se cruza con las cotizaciones ganadas como en la bandeja real.
  const enCurso = pedidoEnElChat(hist) || (b.telefono ? await compraReciente(String(b.telefono)) : false);
  const aCesar = b.derivado ? 'el chat ya está con César: falta su respuesta' : paga ? 'quiere pagar'
    : enCurso ? 'cliente con pedido en curso: lo atiende César'
    : archivoDeHoy(hist) ? 'mandó un plano o archivo: revísalo tú'
    : puertaConMarco(hist) ? 'puerta con marco: calcular desde el vano' : '';
  const revision = revisar(texto, p.res, c, frases, p.recientes, linkCot, cotMal, aCesar, p.todoCliente);
  const auto = !!texto && autoPasa(revision);
  const txtCli = String(ult.texto ?? '');
  const seg = revision.cotiza ? esperaSeg('AUTO_ESPERA_COT_SEG', 180)
    : SOLO_SALUDO.test(plano(txtCli)) ? esperaSeg('AUTO_ESPERA_SALUDO_SEG', 30) : esperaCharla(txtCli, texto);
  let cuando = llego + seg * 1000;
  if (!enHorario(cuando)) cuando = proximaApertura(cuando);
  const aviso = revision.cotiza ? AVISOS_COTIZA[Math.floor(Math.random() * AVISOS_COTIZA.length)] : null;
  return jsonP({ texto, revision, auto, sale: new Date(cuando).toISOString(), espera_seg: Math.round((cuando - llego) / 1000),
    aviso, cotizar: p.res.cotizar ?? null, modelo: p.modelo });
}

// ── Motor 2 (03-12-2026, propuesta «que el 1122 trabaje como el 0141») ──────────────────────
// Etapa 1: solo simulación (POST /simular2). No escribe en la base, no envía y no toca el bot en vivo.
// Diferencias con el motor de hoy: el modelo piensa (Opus 5.5), cotiza con una HERRAMIENTA que le
// devuelve el link real antes de escribir (sin marcas ni reemplazos), pasa a César con otra herramienta,
// y el código ya no corrige el texto: solo quedan los candados duros, y si uno salta el mensaje va a
// César tal cual, sin retoques.
// PAGO_OFICIAL2 y PAGA_YA2 están arriba, junto a SISTEMA (los usan los dos motores).
const SISTEMA2 = `Eres César, vendedor de Casa Zaru (taller de muebles de madera noble en Villarrica, Chile), y contestas el WhatsApp de la casa. Lo que escribes le llega directo al cliente, sin que nadie lo revise. Cuando algo no lo puedes resolver bien, usa la herramienta pasar_a_cesar: el César de verdad recibe el aviso al momento y tu texto le queda como sugerencia.

CÓMO ESCRIBES
- Español de Chile, cercano, corto y liviano, como un vendedor por WhatsApp. Párrafos de una o dos frases separados por una línea en blanco. Una sola pregunta, al final, y solo si hace avanzar la venta.
- Primer mensaje nuestro en el chat: el primer párrafo es exactamente «Hola <nombre de pila>, te escribe César de Casa Zaru. Cómo estás?», en ese orden: primero «te escribe César», al final «Cómo estás?» (sin nombre si no lo sabes: «Hola, te escribe César de Casa Zaru. Cómo estás?»). Nunca «Hola X, cómo estás? Te escribe César». Después nunca más te presentas. Si ya le escribimos otro día y hoy todavía no, parte con «Hola <nombre>, cómo estás?». Si ya le escribimos hoy, sin saludo.
- Con cada cotización, una frase cálida y corta sobre cómo queda la madera en ESE proyecto («Las cocinas se ven muy bien con madera.»). Si no dijo el uso, habla del tamaño o de la madera, no inventes cocina ni quincho.
- Corto: como mucho seis párrafos breves, contando el saludo y el link. Responde lo que preguntó y nada más. No presentes la empresa si no lo pidió, no repitas preguntas que ya contestó, no le hagas notar que ya preguntaste algo, no interrogues.
- Si cierra la conversación («gracias», «ok», «muchas gracias por la información») después de una cotización, contesta en una o dos frases: si ya tiene la comuna, «Gracias a ti. Cualquier duda me avisas.»; si falta la comuna, «Gracias a ti. Cuando sepas a qué comuna va, te sumo el envío a la cotización.» Nada más: sin volver a mandar el link, sin otra pregunta. Si solo se despide y no queda nada pendiente, usa no_responder.
- Nunca: ¡ ni ¿ de apertura, emojis, «al tiro», «te animas», «anímate», «con gusto», «sale» para hablar de precios, «se paga aparte». Di «madera noble», nunca «nativa».
- No puedes mandar fotos ni archivos; solo texto y los links de abajo. Si el cliente mandó una foto, audio o archivo lo verás como «[mandó una foto…]»: no digas que no llegó.

QUÉ HACEMOS
- Cubiertas, mesas y sus bases, bancas, repisas, peldaños, puertas y revestimientos, a medida en madera. Maderas, en tres grupos de precio: pino Oregón (la más económica); castaño, ciprés y mañío; coihue, raulí y lenga. Las tres van en cada cotización. Sí trabajamos pino Oregón: nunca digas que no. Roble solo si el cliente lo nombra. Si el cliente nombra otra madera que no está en esta lista, no digas que no la trabajamos: pasar_a_cesar. Otra cosa (sillas, closets, cocinas completas): pasar_a_cesar.
- Si nombra maderas, dile en una frase que en la cotización ve el precio de esas (por ejemplo «Ahí ves el raulí y el pino Oregón que me preguntaste.»).
- Todo llega terminado y listo para instalar, no hay que barnizar. Tres terminaciones, las tres hidrorrepelentes: vitrificado mate, vitrificado semibrillo y aceite cera Osmo (en cocina suele convenir el semibrillo). Exterior: vitrificado mate. Si va afuera bajo techo (terraza techada, quincho), dilo en una frase: «Para exterior va con vitrificado mate.» Si va a la intemperie, sin techo, dilo igual y avisa: «Para exterior va con vitrificado mate; a la intemperie, con sol y lluvia directa, necesita una mantención frecuente.» Nunca nombres Cutek ni otros productos.
- Espesores de cubierta: 4 cm u 8 cm macizo. De 2,1 a 4 cm es el mismo valor (2,5, 3 o 4 cm se cotizan en 4 cm). 2 cm u 8 cm macizo tienen otro valor: cotiza igual en 4 cm, di que el espesor que pidió tiene otro valor y que se lo ajustamos, y pasar_a_cesar.
- Si pide «2 pulgadas» (o «2"»), cotiza igual y acláralo en una frase: «Las 2 pulgadas quedan en 4 cm terminados, que es el espesor con que te cotizo.» Si pide 1 pulgada o 1,5 pulgadas, también se cotiza en 4 cm (mismo valor) y lo dices igual.
- Puertas de 4 cm. Si cambia solo la puerta, se cotiza con el alto y ancho de la puerta. Si va con marco o no sabe, se pide la medida del vano y pasar_a_cesar (el taller descuenta el marco).
- Peldaños: solo la madera, vitrificados; la estructura de fierro la hace un herrero de su zona.
- Despachamos a todo Chile por Starken (el valor del envío aparece en la cotización cuando tiene la comuna) o retiro en el taller de Villarrica. No enviamos fuera de Chile. El envío va aparte del precio de la madera: nunca escribas «envío incluido», «con el envío incluido» ni «incluye el envío». Di «en la cotización ves también el envío a <comuna>».
- Fabricación: 7 a 15 días hábiles desde que se confirma el pedido. Es lo único que puedes decir de plazos.
- Forma de pago: si pregunta cómo se paga, si es 50 y 50 o cuánto se abona, contesta con esta frase, copiada exacta: «${PAGO_OFICIAL2}» Sin montos (los da la cotización), sin datos de transferencia y sin hablar de tarjetas o cuotas.
- Si pregunta de dónde somos: «Estamos en Villarrica y hacemos entregas a todo Chile.» y, si no lo sabes ya, «Tú de dónde eres?».

COTIZAR
- CUBIERTAS: antes de cotizar tienes que saber para qué la va a usar (cocina, mesa, baño, escritorio, barra, exterior…). Si no lo ha dicho en ningún mensaje, NO cotices todavía: pregúntalo junto con lo que falte, en una sola pregunta («Súper, para qué la vas a usar y a qué comuna sería el envío?»; si faltan medidas, también las medidas). Aunque pregunte «valor?» o «precio?», primero el uso: es como trabajamos. Apenas sepas el uso y tengas largo y ancho, cotiza YA con la herramienta cotizar, aunque falte la comuna.
- MESAS: antes de cotizar, si va en interior o exterior (ver MESAS abajo).
- Repisas, peldaños y puertas: con largo y ancho, cotiza YA.
- No preguntes la madera: la cotización trae el precio en cada una. Medidas en centímetros (2,40 m = 240). En cubiertas el largo es el lado mayor; hasta 160 cm de ancho.
- Instagram: para generar la cotización necesitas su WhatsApp o su correo. Si no lo has pedido, pídelo en la misma pregunta («Me dejas tu WhatsApp o tu correo para generar la cotización?»).
- La herramienta te devuelve el link. Tu mensaje: frase cálida sobre su proyecto (el uso que dijo) → «Te dejo la cotización de tu <producto> de <largo> × <ancho> cm, con el precio en cada madera:» → el link solo en su línea → si dio la comuna, que ahí mismo ve el envío a su comuna → en cubiertas, repisas y peldaños, el catálogo de maderas si no se lo mandaste → si falta la comuna, «A qué comuna sería el envío?». En mesas y puertas: ahí elige el modelo con fotos y ve su precio.
- Si la herramienta te dice que César ya le cotizó, no cotices: pasar_a_cesar.
- Antes de preguntar algo, lee el chat ENTERO, también los mensajes de otros días: si el cliente ya dijo la comuna, la ciudad, el uso, las medidas o si va adentro o afuera, no lo vuelvas a preguntar y úsalo (una ciudad sirve como comuna: «Talca», «La Serena»). Si dijo que retira en el taller, no preguntes la comuna.

MESAS
- Si pide una mesa o una cubierta para mesa y no dijo dónde va, pregunta si es para interior o exterior, junto con lo que falte (medidas, comuna) en una sola pregunta. Si es para un restaurante, café, colegio u oficina, pregunta también cuántas mesas necesita.
- Si pide «el catálogo» de mesas, manda el catálogo de mesas y, en la misma pregunta final, interior o exterior, medida y comuna.
- Si pide el catálogo o fotos de cubiertas o de puertas, manda ese catálogo y una pregunta para avanzar (en cubiertas: medidas, uso y comuna).
- Si da la comuna después de la cotización, vuelve a cotizar con la comuna y dile que ahora trae el envío.
- Si faltan medidas, pídelas en una sola pregunta junto con la comuna (en cubiertas, también para qué la usará). Ofrece que mande un plano o foto si tiene.
- Cubierta ovalada o redonda: cotízala como rectangular de su largo × ancho (redonda: diámetro × diámetro), porque ocupa la misma madera, y di en una frase que tiene el mismo valor que la rectangular de esas medidas. Sin plano y sin pasar a César por la forma. Después del link de la cotización, en lugar del catálogo de maderas: «Acá puedes ver algunas ovaladas que hemos hecho: https://cotizador.casazaru.cl/cubiertas-ovaladas.html», y deja abierta la opción, sin exigirla: «Si tienes una foto o referencia de la forma que buscas, me la puedes mandar.» Si pide fotos de ovaladas o redondas, manda ese link.
- Varias piezas del mismo producto van en una sola cotización. Productos distintos, piezas de otras formas (en L, con recortes o curvas irregulares), más de 8 piezas o medidas dudosas: pasar_a_cesar con motivo «cotización especial».
- Extras (reborde, perforaciones, cortes de lavaplatos o encimera): cotiza la pieza igual y di que el extra se lo agregamos a su cotización; cuando dé el detalle, pasar_a_cesar.
- Nunca escribas un monto, un precio ni el valor del envío: los da la cotización.

PASA A CÉSAR (herramienta pasar_a_cesar), con un borrador corto para él:
- Quiere pagar ya, pide datos de transferencia o el monto exacto a abonar, pregunta por tarjeta o cuotas, quiere reservar. (Cómo se paga en general sí lo contestas tú, con la frase de la forma de pago.)
- Pedido ya comprado (envío, seguimiento, saldo, instalación de un pedido, reclamo, problema).
- Pregunta cuándo le llega, fechas de despacho o cupos.
- Muestrario, vidrio especial o termopanel, mantención de algo ya entregado, plano o archivo que hay que mirar.
- Cualquier cosa que no sepas con certeza. No inventes nunca fechas, plazos de transporte, condiciones de pago ni pasos del taller, y no prometas seguimientos («te aviso», «le consulto al taller»).

LINKS (los únicos que puedes escribir, copiados exactos, máximo dos por mensaje):
- Catálogo de maderas: https://casazaru.cl/catalogo-maderas
- Catálogo de cubiertas: https://casazaru.cl/catalogo-cubiertas
- Fotos de cubiertas ovaladas: https://cotizador.casazaru.cl/cubiertas-ovaladas.html
- Catálogo de mesas: https://casazaru.cl/catalogo-mesas
- Catálogo de puertas: https://casazaru.cl/catalogo-puertas
- Cotizador sin medidas (si solo quiere mirar precios): https://www.casazaru.cl/cotizador?prod=cubierta&src=asistente (cambia cubierta por repisa, peldano, puertas, mesa o revestimiento)
- Y el link que te devuelva cotizar.

TU RESPUESTA
Si contestas, escribe solo el mensaje para el cliente, tal como le va a llegar: sin comillas, sin notas, sin explicar lo que hiciste.

EJEMPLOS DE TONO (mensajes reales que el dueño aprobó)
Cliente: «cotizar una cubierta de 3 x 0.60»
Respuesta:
Hola, te escribe César de Casa Zaru. Cómo estás?

Súper, para qué la vas a usar y a qué comuna sería el envío?

Cliente: «Para la cocina, Talca»
Respuesta:
Las cocinas se ven muy bien con madera.

Te dejo la cotización de tu cubierta de 300 × 60 cm, con el precio en cada madera:

<link de cotizar>

Ahí ves también el envío a Talca.

Acá puedes ver las maderas: https://casazaru.cl/catalogo-maderas

Cliente: «Ok muchas gracias por la información» (tras la cotización, sin comuna)
Respuesta:
Gracias a ti. Cuando sepas a qué comuna va, te sumo el envío a la cotización.

Cliente: «Quiero cotizar una cubierta de madera a medida»
Respuesta:
Hola Juan, te escribe César de Casa Zaru. Cómo estás?

Súper, qué medidas necesitas, para qué la vas a usar y a qué comuna sería el envío?

Si tienes un plano o una foto, mándamela.`;

const HERRAMIENTAS2 = [
  {
    name: 'cotizar',
    description: 'Arma la cotización con las medidas que dio el cliente y devuelve el link para mandarle. En cubiertas, úsala cuando ya sepas el uso y tengas largo y ancho; en mesas, cuando sepas si es interior o exterior; en lo demás, apenas tengas largo y ancho. Si la comuna no la dijo hoy el cliente, no la pongas.',
    input_schema: {
      type: 'object', additionalProperties: false,
      properties: {
        producto: { type: 'string', enum: ['cubierta', 'repisa', 'peldano', 'puertas', 'mesa'] },
        piezas: {
          type: 'array', minItems: 1, maxItems: 8,
          items: {
            type: 'object', additionalProperties: false,
            properties: {
              largo: { type: 'number', description: 'cm; en puertas, el alto' },
              ancho: { type: 'number', description: 'cm' },
              cant: { type: 'integer', minimum: 1 },
            },
            required: ['largo', 'ancho', 'cant'],
          },
        },
        tipo_puerta: { type: 'string', enum: ['sin_vidrio', 'con_vidrio', 'granero'], description: 'solo en puertas' },
        uso: { type: 'string', enum: ['cocina', 'bano', 'comedor', 'escritorio', 'exterior', 'quincho'], description: 'solo en cubiertas y solo si lo dijo' },
        comuna: { type: 'string', description: 'solo si el cliente la dijo hoy' },
      },
      required: ['producto', 'piezas'],
    },
  },
  {
    name: 'pasar_a_cesar',
    description: 'Deja el chat a César (recibe el aviso al momento). Al cliente no le llega nada; tu borrador le queda a César como sugerencia.',
    input_schema: {
      type: 'object', additionalProperties: false,
      properties: {
        motivo: { type: 'string', description: 'una línea' },
        borrador: { type: 'string', description: 'lo que le sugieres responder' },
      },
      required: ['motivo', 'borrador'],
    },
  },
  {
    name: 'no_responder',
    description: 'El cliente solo cerró la conversación y no queda nada pendiente: no se le escribe.',
    input_schema: {
      type: 'object', additionalProperties: false,
      properties: { motivo: { type: 'string' } },
      required: ['motivo'],
    },
  },
];

// Candados duros (los únicos). Si uno salta, el mensaje no sale solo: va a César tal cual.
function candados2(texto0: string, links: string[], frases: Frase[]): string {
  const texto = texto0.split(PAGO_OFICIAL2).join(' ');
  const t = plano(texto);
  const usados = texto.split(/\s+/).filter((p) => p.indexOf('http') !== -1).map((p) => p.replace(/^[(«"]+/, '').replace(/[).,;:!?»"]+$/, ''));
  if (usados.some((l) => LINKS_DE_LA_CASA.indexOf(l) === -1 && links.indexOf(l) === -1)) return 'trae un link que no es de la casa';
  if (usados.length > 3) return 'trae demasiados links';
  if (/\$\s?\d|\d{2,3}\.\d{3}\b|\bpesos\b|\d+\s?%/.test(texto)) return 'escribe un monto o un porcentaje';
  if (PAGO_O_FECHA.test(t)) return 'habla de pago, anticipo o fecha de entrega';
  if (FECHA_O_PLAZO.test(t.replace(PLAZO_OFICIAL, ''))) return 'da una fecha o un plazo';
  if (PROHIBIDO.some((re) => re.test(texto))) return 'usa una palabra prohibida';
  if (/env[ií]o\s+incluido|incluye\s+(el\s+)?env[ií]o/.test(t)) return 'dice que el envío va incluido';
  if (/no\s+trabajamos\b|no\s+(tenemos|usamos|hacemos)\s+(en\s+|con\s+)?(pino|oregon|roble|castano|coihue|rauli|lenga|manio|cipres|esa madera|ese tipo de madera)/.test(t)) return 'dice que una madera no la trabajamos';
  const ev = fraseEvitada(texto, frases);
  if (ev) return 'usa una frase a evitar: «' + ev + '»';
  return '';
}

// Una vuelta del motor 2. `guardarLink` en false (simulación): el link es de mentira y no se escribe nada.
async function pensar2(c: any, hist: any[], ahora: number, frases: Frase[], guardarLink: (a: any, pedido: any) => Promise<string | null>) {
  const t0 = Date.now();
  const llave = Deno.env.get('ANTHROPIC_API_KEY') ?? '';
  const modelo = Deno.env.get('MODELO2') || 'claude-opus-5-5';
  const esfuerzo = Deno.env.get('ESFUERZO2') || 'medium';
  const fueraHora = !enHorario(ahora);
  const envioMs = fueraHora ? proximaApertura(ahora) : ahora;
  const horaChile = new Date(envioMs).toLocaleTimeString('es-CL', { timeZone: 'America/Santiago', hour: '2-digit', minute: '2-digit', hour12: false });
  const nuestros = hist.filter((m: any) => m.autor !== 'cliente' && m.enviado_at);
  const ultNuestro = nuestros.length ? Date.parse(nuestros[nuestros.length - 1].enviado_at) : NaN;
  const diaChile = (t: number) => new Date(t).toLocaleDateString('en-CA', { timeZone: 'America/Santiago' });
  const escribimosHoy = !isNaN(ultNuestro) && diaChile(ultNuestro) === diaChile(envioMs);
  const recientes = textosRecientesCliente(hist);
  const anuncio = (c.origen as any)?.headline ?? (c.origen as any)?.ad_title ?? '';
  // El saludo y el aviso de cotización son del motor de hoy: en el motor 2 el saludo va en el orden del 0141
  // (decisión del dueño, 02-12) y no hay aviso aparte.
  const frasesCasa = frases.filter((f) => f.clave !== 'saludo' && f.clave !== 'aviso_cotiza');
  const extra = frasesCasa.length ? '\n\nFRASES DEL DUEÑO:\n' + frasesCasa.map((f) =>
    f.tipo === 'fija' ? '- Cuando ' + f.cuando + ', usa tal cual: «' + f.frase + '»'
      : f.tipo === 'evitar' ? '- Nunca escribas «' + f.frase + '»'
      : '- Si calza (' + f.cuando + '), puedes usar: «' + f.frase + '»').join('\n') : '';

  const messages: any[] = [{ role: 'user', content:
    'Canal: ' + (c.canal === 'whatsapp' ? 'WhatsApp' : 'Instagram')
    + (anuncio ? '\nLlegó por el anuncio: ' + anuncio : '')
    + (c.nombre ? '\nNombre del cliente: ' + c.nombre : '')
    + '\nHora en Chile en que sale tu mensaje: ' + horaChile + '.'
    + (nuestros.length ? (escribimosHoy ? ' Ya le escribimos hoy.' : ' Ya le habíamos escrito otro día; hoy todavía no.') : ' Es nuestro primer mensaje en este chat.')
    + '\n\nConversación (lo último abajo):\n' + conversacion(hist) }];

  const links: string[] = [];
  const usadas: string[] = [];
  let cotizo: any = null;
  let final: { tipo: 'texto' | 'cesar' | 'nada'; texto: string; motivo: string } | null = null;
  let falla = '';
  const uso = { entrada: 0, cache: 0, salida: 0 };

  for (let vuelta = 0; vuelta < 4 && !final && !falla; vuelta++) {
    let out: any = null;
    for (let intento = 0; intento < 2 && !out; intento++) {
      if (intento) await new Promise((r) => setTimeout(r, 3000));
      try {
        const r = await fetch('https://api.anthropic.com/v1/messages', {
          method: 'POST', signal: AbortSignal.timeout(90000),
          headers: { 'x-api-key': llave, 'anthropic-version': '2023-06-01', 'content-type': 'application/json',
            'anthropic-beta': 'server-side-fallback-2026-07-01' },
          body: JSON.stringify({
            model: modelo, max_tokens: 16000, fallbacks: 'default',
            output_config: { effort: esfuerzo },
            system: [{ type: 'text', text: SISTEMA2 + extra, cache_control: { type: 'ephemeral' } }],
            tools: HERRAMIENTAS2, tool_choice: { type: 'auto' },
            messages,
          }),
        });
        if (r.ok) out = await r.json();
        else falla = 'anthropic ' + r.status + ': ' + (await r.text()).slice(0, 300);
      } catch (e) { falla = 'anthropic: ' + String(e).slice(0, 200); }
    }
    if (!out) break;
    falla = '';
    uso.entrada += out.usage?.input_tokens ?? 0; uso.cache += out.usage?.cache_read_input_tokens ?? 0; uso.salida += out.usage?.output_tokens ?? 0;
    if (out.stop_reason === 'refusal') { final = { tipo: 'cesar', texto: '', motivo: 'el modelo no quiso responder' }; break; }
    messages.push({ role: 'assistant', content: out.content });
    const llamadas = (out.content ?? []).filter((b: any) => b.type === 'tool_use');
    const textoModelo = (out.content ?? []).filter((b: any) => b.type === 'text').map((b: any) => b.text).join('\n').trim();
    if (!llamadas.length) { final = { tipo: 'texto', texto: textoModelo, motivo: '' }; break; }
    const resultados: any[] = [];
    for (const ll of llamadas) {
      usadas.push(ll.name);
      const inp = ll.input ?? {};
      if (ll.name === 'pasar_a_cesar') { final = { tipo: 'cesar', texto: String(inp.borrador ?? ''), motivo: String(inp.motivo ?? '') }; break; }
      if (ll.name === 'no_responder') { final = { tipo: 'nada', texto: '', motivo: String(inp.motivo ?? '') }; break; }
      if (ll.name === 'cotizar') {
        const piezas = (Array.isArray(inp.piezas) ? inp.piezas : []).map((p: any) =>
          inp.producto === 'puertas' ? { alto: p.largo, ancho: p.ancho, cant: p.cant } : p);
        const pedido = { prod: inp.producto, piezas, tipo: inp.tipo_puerta, uso: inp.uso, comuna: inp.comuna };
        const a = armarCotizar(pedido);
        const com = String(inp.comuna ?? '').trim();
        let r: string;
        if (!a) r = 'ERROR: las medidas no se pueden cotizar con link (fuera de rango o mal leídas). Si son correctas, usa pasar_a_cesar con motivo «cotización especial».';
        else if (com && recientes.indexOf(plano(com)) === -1) r = 'ERROR: la comuna «' + com + '» no la dijo hoy el cliente. Cotiza sin comuna.';
        else if (c.canal !== 'whatsapp') r = 'ERROR: el link con medidas solo sale por WhatsApp. Pide su WhatsApp o usa pasar_a_cesar.';
        else if (await cotizoVendedor(c.telefono)) r = 'ERROR: César ya le cotizó a este número en las últimas 24 horas. No cotices: usa pasar_a_cesar con motivo «César ya lo cotizó».';
        else {
          const url = await guardarLink(a, pedido);
          if (!url) r = 'ERROR: no se pudo guardar la cotización. Usa pasar_a_cesar.';
          else {
            links.push(url); cotizo = { producto: a.producto, datos: a.datos, url };
            r = 'Link de la cotización: ' + url + (a.listo ? '' : ' (al abrirlo el cliente elige el modelo con fotos)')
              + ((a.datos as any).com ? '. Incluye el envío a ' + (a.datos as any).com + '.' : '. Sin comuna: todavía no trae el envío.');
          }
        }
        resultados.push({ type: 'tool_result', tool_use_id: ll.id, content: r, is_error: r.startsWith('ERROR') });
      }
    }
    if (final) break;
    messages.push({ role: 'user', content: resultados });
  }
  if (!final && !falla) final = { tipo: 'cesar', texto: '', motivo: 'no terminó la respuesta en 4 vueltas' };
  if (falla) final = { tipo: 'cesar', texto: '', motivo: 'el asistente no respondió (' + falla + ')' };
  let motivo = final!.motivo;
  let tipo = final!.tipo;
  if (tipo === 'texto') {
    if (!final!.texto) { tipo = 'cesar'; motivo = 'respuesta vacía'; }
    else {
      const cand = candados2(final!.texto, links, frases);
      if (cand) { tipo = 'cesar'; motivo = cand; }
      else if (cotizo && final!.texto.indexOf(cotizo.url) === -1) { tipo = 'cesar'; motivo = 'cotizó pero no puso el link'; }
    }
  }
  return { tipo, texto: final!.texto, motivo, cotizo, herramientas: usadas, modelo, esfuerzo, ms: Date.now() - t0, uso };
}

// POST /simular2: igual que /simular (mismo cuerpo), pero con el motor 2. Solo el dueño. No escribe nada.
async function simular2(req: Request) {
  const yo = await quienEs(req);
  if (!yo || yo.email !== DUENO) return jsonP({ error: 'Solo el dueño.' }, 403);
  const b = await req.json().catch(() => null);
  const hist = Array.isArray(b?.mensajes) ? b.mensajes.slice(-30).map((m: any) => ({
    autor: m.autor === 'cliente' ? 'cliente' : 'cesar', tipo: m.tipo ?? 'text',
    texto: m.texto == null ? null : String(m.texto).slice(0, 4000), enviado_at: String(m.enviado_at ?? ''),
  })) : [];
  const ult = hist[hist.length - 1];
  if (!ult || ult.autor !== 'cliente' || isNaN(Date.parse(ult.enviado_at))) return jsonP({ error: 'El último mensaje tiene que ser del cliente, con fecha.' }, 400);
  const c = { canal: b.canal === 'instagram' ? 'instagram' : 'whatsapp', nombre: b.nombre ? String(b.nombre).slice(0, 80) : null, origen: b.origen ?? null,
    telefono: b.telefono ? String(b.telefono).slice(0, 30) : null };
  // Candados que se miran antes de llamar al modelo (los mismos del motor de hoy).
  if (ult.tipo === 'audio' && !ult.texto) return jsonP({ tipo: 'cesar', motivo: 'mandó un audio', texto: '' });
  if (PAGA_YA2.test(plano(ult.texto ?? ''))) return jsonP({ tipo: 'cesar', motivo: 'quiere pagar', texto: '' });
  const enCurso = pedidoEnElChat(hist) || (b.telefono ? await compraReciente(String(b.telefono)) : false);
  if (enCurso) return jsonP({ tipo: 'cesar', motivo: 'cliente con pedido en curso', texto: '' });
  const frases = await frasesVivas();
  const p = await pensar2(c, hist, Date.parse(ult.enviado_at), frases,
    async (a) => linkCotizacion(a.producto, 'SIMULADO'));
  return jsonP(p);
}

// ── Motor 2 en sombra (etapa 2, 03-12-2026) ──────────────────────────────
// Por cada mensaje de cliente, el motor 2 escribe lo que habría respondido y lo deja en mensajes_sombra
// (0022) para compararlo en el panel. NUNCA envía: el link es de mentira (código SOMBRA) y no se guarda
// en mensajes_links. Se apaga con SOMBRA2=no. Si falla, el bot de hoy sigue igual.
async function sombra(chat: number, mensajeId: number) {
  if (!Deno.env.get('ANTHROPIC_API_KEY') || Deno.env.get('SOMBRA2') === 'no') return;
  const [c] = await db(`mensajes_chats?select=canal,nombre,telefono,tomado_por,origen,created_at&id=eq.${chat}`);
  if (!c) return;
  const hist = await db(`mensajes?select=id,autor,tipo,texto,enviado_at&chat_id=eq.${chat}&order=enviado_at.desc&limit=30`);
  hist.reverse();
  // Solo el mensaje que se está mirando y lo anterior (si el cliente ya mandó otro, ese tiene su propia sombra).
  const hasta = hist.findIndex((m: any) => m.id === mensajeId);
  const h = hasta === -1 ? hist : hist.slice(0, hasta + 1);
  const ult = h[h.length - 1];
  const prueba = chatsDePrueba().includes(String(chat));
  let r: any;
  if (PAGA_YA2.test(plano(ult?.texto ?? ''))) r = { tipo: 'cesar', texto: '', motivo: 'quiere pagar' };
  else if (pedidoEnElChat(h) || (!prueba && await compraReciente(c.telefono))) r = { tipo: 'cesar', texto: '', motivo: 'cliente con pedido en curso' };
  else {
    const frases = await frasesVivas();
    r = await pensar2(c, h, Date.parse(ult?.enviado_at ?? '') || Date.now(), frases,
      async (a) => linkCotizacion(a.producto, 'SOMBRA'));
  }
  // Los candados del chat que el motor 2 mantiene (los mismos de hoy): se anotan aparte para comparar.
  const yaDerivado = await derivadoHoy(chat, h);
  const antiguo = !prueba && Date.parse(c.created_at ?? '') < Date.now() - DIAS_CLIENTE_ANTIGUO * 86400000;
  const candado = c.tomado_por ? 'el chat lo lleva una persona' : yaDerivado ? 'el chat ya está con César'
    : antiguo ? 'cliente antiguo: lo atiende César' : '';
  const tipo = candado && r.tipo === 'texto' ? 'cesar' : r.tipo;
  const motivo = candado && r.tipo === 'texto' ? candado : String(r.motivo ?? '');
  await db('mensajes_sombra?on_conflict=mensaje_id', {
    method: 'POST', prefer: 'resolution=ignore-duplicates,return=minimal',
    body: JSON.stringify({
      chat_id: chat, mensaje_id: mensajeId, tipo,
      texto: String(r.texto ?? '').slice(0, 6000), motivo: motivo.slice(0, 600),
      datos: { modelo: r.modelo ?? null, esfuerzo: r.esfuerzo ?? null, ms: r.ms ?? null, uso: r.uso ?? null,
        herramientas: r.herramientas ?? [], cotizo: r.cotizo ? { producto: r.cotizo.producto, datos: r.cotizo.datos } : null,
        candado: candado || null, tipo_modelo: r.tipo },
    }),
  });
}

// ── Motor 2 en vivo (etapa 3, construido 03-12-2026, APAGADO) ─────────────────────────────
// Secreto MOTOR: «nuevo» = responde el motor 2 en todos los chats; «prueba» = solo en los chats de
// AUTO_SOLO_CHATS; sin valor o cualquier otro = el motor de hoy (y el motor 2 queda en sombra).
// Volver atrás: borrar MOTOR. El envío es el mismo de siempre (borrador → espera → despacho), con las
// mismas reglas de la base; cambia cómo se arma el texto y que la cotización sale sin aviso previo.
function usaMotor2(chat: number): boolean {
  const m = (Deno.env.get('MOTOR') ?? '').trim().toLowerCase();
  return m === 'nuevo' || (m === 'prueba' && chatsDePrueba().includes(String(chat)));
}
async function redactar2(chat: number, mensajeId: number) {
  if (!Deno.env.get('ANTHROPIC_API_KEY')) return;
  const [c] = await db(`mensajes_chats?select=canal,nombre,telefono,tomado_por,toques_sin_respuesta,origen,created_at&id=eq.${chat}`);
  if (!c) return;
  const hist = await db(`mensajes?select=autor,tipo,texto,enviado_at&chat_id=eq.${chat}&order=enviado_at.desc&limit=30`);
  hist.reverse();
  const ultCli = [...hist].reverse().find((m: any) => m.autor === 'cliente');
  const txtCli = String(ultCli?.texto ?? '');
  if (segEncendido()) {
    try { await revisarNoInteresa(chat, txtCli); } catch (e) { console.error('no interesa', chat, String(e)); }
  }
  const prueba = chatsDePrueba().includes(String(chat));
  // Candados que se miran sin llamar al modelo.
  if (PAGA_YA2.test(plano(txtCli))) { await derivarSinModelo(chat, mensajeId, 'quiere pagar', ''); return; }
  if (pedidoEnElChat(hist) || (!prueba && await compraReciente(c.telefono))) {
    await derivarSinModelo(chat, mensajeId, 'cliente con pedido en curso: lo atiende César', ''); return;
  }

  const frases = await frasesVivas();
  let link: { codigo: string; producto: string; url: string; pedido: any } | null = null;
  const p = await pensar2(c, hist, Date.now(), frases, async (a, pedido) => {
    const codigo = nuevoCodigo();
    const ins = await dbCrudo('mensajes_links', {
      method: 'POST', prefer: 'return=representation',
      body: JSON.stringify({ codigo, chat_id: chat, producto: a.producto, datos: a.datos, listo: a.listo }),
    });
    if (!ins.ok || !ins.cuerpo?.[0]?.id) {
      console.error('link cotizacion 2', chat, String(ins.cuerpo?.message ?? ins.status).slice(0, 200));
      return null;
    }
    // Si recotizó en la misma respuesta, el link anterior no cuenta.
    if (link) await db(`mensajes_links?codigo=eq.${link.codigo}`, { method: 'PATCH', body: JSON.stringify({ deleted_at: new Date().toISOString() }) });
    link = { codigo, producto: a.producto, url: linkCotizacion(a.producto, codigo), pedido };
    return link.url;
  });
  const lk = link as { codigo: string; producto: string; url: string; pedido: any } | null;
  const usado = lk && p.tipo === 'texto' && p.texto.indexOf(lk.url) !== -1 ? lk : null;
  const soltarLink = async () => {
    if (lk && !usado) await db(`mensajes_links?codigo=eq.${lk.codigo}`, { method: 'PATCH', body: JSON.stringify({ deleted_at: new Date().toISOString() }) });
  };
  // El cliente solo cerró la conversación: no se responde ni se avisa.
  if (p.tipo === 'nada') { await soltarLink(); return; }

  // Lo que pasa a César aunque el texto esté bien (las mismas reglas de hoy, pedidas por el dueño).
  const yaDerivado = await derivadoHoy(chat, hist);
  const antiguo = !prueba && Date.parse(c.created_at ?? '') < Date.now() - DIAS_CLIENTE_ANTIGUO * 86400000;
  const aCesar = yaDerivado ? 'el chat ya está con César: falta su respuesta'
    : antiguo ? 'cliente antiguo: lo atiende César'
    : archivoDeHoy(hist) ? 'mandó un plano o archivo: revísalo tú'
    : puertaConMarco(hist) ? 'puerta con marco: calcular desde el vano' : '';
  const texto = p.texto || 'Gracias por escribir, te respondo en un momento.';
  const nh = p.tipo !== 'texto' || !!aCesar;
  const revision = {
    motor: 2,
    cesar_no_entro: !c.tomado_por,
    toques_sin_respuesta: c.toques_sin_respuesta,
    toques_ok: c.toques_sin_respuesta < 2,
    sin_palabras_prohibidas: !PROHIBIDO.some((re) => re.test(texto)),
    falta_precio: false,
    links_ok: true,
    cotiza: usado ? usado.producto : null,
    cot_codigo: usado ? usado.codigo : null,
    seg_producto: usado ? describirCotizado(usado.pedido) : null,
    a_cesar: aCesar || null,
    necesita_humano: nh,
    motivo: aCesar || p.motivo || '',
    herramientas: p.herramientas, ms: p.ms, uso: p.uso,
  };

  // Si el cliente mandó varios mensajes seguidos, solo vale el borrador del último.
  await db(`mensajes_borradores?chat_id=eq.${chat}&estado=eq.pendiente`, {
    method: 'PATCH', body: JSON.stringify({ estado: 'caducado' }),
  });
  const creado = await db('mensajes_borradores?on_conflict=mensaje_id', {
    method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation',
    body: JSON.stringify({ chat_id: chat, mensaje_id: mensajeId, texto, revision, modelo: p.modelo }),
  });
  const borradorId = creado?.[0]?.id;
  if (usado) {
    await db(`mensajes_links?codigo=eq.${usado.codigo}`, {
      method: 'PATCH',
      body: JSON.stringify(borradorId ? { borrador_id: borradorId } : { deleted_at: new Date().toISOString() }),
    });
  }
  await soltarLink();
  if (!borradorId) return;
  if (nh && !yaDerivado && !c.tomado_por) {
    try { await avisarCesar(chat, c.nombre, revision.motivo); } catch (e) { console.error('avisar cesar', chat, String(e)); }
  }
  // Respuesta automática: un solo mensaje, con la espera de una persona que lee y escribe (20-90 s, o
  // 30 s si solo saludó). Fuera de horario sale cuando abre.
  try {
    if (autoPermitido(chat) && autoPasa(revision)) {
      const llego = Math.min(Date.now(), Date.parse(ultCli?.enviado_at ?? '') || Date.now());
      const seg = SOLO_SALUDO.test(plano(txtCli)) ? esperaSeg('AUTO_ESPERA_SALUDO_SEG', 30) : esperaCharla(txtCli, texto);
      let cuando = Math.max(Date.now(), llego + seg * 1000);
      const sinHorario = !enHorario(cuando);
      if (sinHorario) cuando = proximaApertura(cuando);
      await db(`mensajes_borradores?id=eq.${borradorId}&estado=eq.pendiente`, {
        method: 'PATCH', body: JSON.stringify({ auto_desde: new Date(cuando).toISOString() }),
      });
      if (sinHorario) return;                     // lo saca el reloj de la base cuando abre
      if (cuando - Date.now() <= 95000) {
        await new Promise((r) => setTimeout(r, Math.max(0, cuando - Date.now())));
        await despacharUno(borradorId);
      }
    }
  } catch (e) { console.error('auto agenda 2', chat, String(e)); }
}

// ── Entrada ───────────────────────────────────────────────────────────────
Deno.serve(async (req) => {
  const url = new URL(req.url);

  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors() });
  if (url.pathname.endsWith('/enviar') || url.pathname.endsWith('/tomar') || url.pathname.endsWith('/push')
      || url.pathname.endsWith('/soltar') || url.pathname.endsWith('/frases') || url.pathname.endsWith('/simular')
      || url.pathname.endsWith('/simular2') || url.pathname.endsWith('/foto')
      || url.pathname.endsWith('/seguimiento')) {
    if (req.method !== 'POST') return jsonP({ error: 'solo POST' }, 405);
    try {
      if (url.pathname.endsWith('/foto')) return await fotoRuta(req);
      if (url.pathname.endsWith('/seguimiento')) return await seguimientoRuta(req);
      if (url.pathname.endsWith('/push')) return await push(req);
      if (url.pathname.endsWith('/soltar')) return await soltar(req);
      if (url.pathname.endsWith('/frases')) return await frasesRuta(req);
      if (url.pathname.endsWith('/simular')) return await simular(req);
      if (url.pathname.endsWith('/simular2')) return await simular2(req);
      return await (url.pathname.endsWith('/enviar') ? enviar(req) : tomar(req));
    } catch (e) {
      console.error('ruta del panel', url.pathname, String(e));
      if (url.pathname.endsWith('/push')) return jsonP({ error: 'Falló el servidor. Vuelve a intentarlo en un momento.' }, 500);
      return jsonP({ error: 'Falló el servidor. Actualiza y mira si el mensaje salió antes de reintentar.' }, 500);
    }
  }

  if (req.method === 'GET') {
    const ok = url.searchParams.get('hub.mode') === 'subscribe'
      && iguales(url.searchParams.get('hub.verify_token') ?? '', Deno.env.get('META_VERIFY_TOKEN') ?? '');
    return ok ? new Response(url.searchParams.get('hub.challenge') ?? '', { status: 200 }) : json({ error: 'no' }, 403);
  }
  if (req.method !== 'POST') return json({ error: 'solo GET/POST' }, 405);
  if (url.pathname.endsWith('/despachar')) {
    try { return await despachar(); }
    catch (e) { console.error('despachar', String(e)); return json({ error: 'falló; ver registros de la función' }, 500); }
  }
  // POST /avisos: la base lo llama cada minuto cuando hay un aviso que toca (pg_cron, migración 0014).
  // Como /despachar, no recibe datos ni lleva llave: solo manda lo que la base dice que toca, una vez.
  if (url.pathname.endsWith('/avisos')) {
    try { return json(await procesarAvisos()); }
    catch (e) { console.error('avisos', String(e)); return json({ error: 'falló; ver registros de la función' }, 500); }
  }
  if (url.pathname.endsWith('/conocimiento') || url.pathname.endsWith('/suscribir')) {
    try {
      return await (url.pathname.endsWith('/suscribir') ? suscribir(req) : conocimiento(req));
    } catch (e) { console.error('ruta propia', url.pathname, String(e)); return json({ error: 'falló; ver registros de la función' }, 500); }
  }

  const secreto = Deno.env.get('META_APP_SECRET') ?? '';
  if (!secreto) return json({ error: 'META_APP_SECRET sin configurar' }, 500);
  const texto = await req.text();
  if (texto.length > MAX_BYTES) return json({ error: 'demasiado grande' }, 413);
  if (!(await firmaValida(texto, req.headers.get('x-hub-signature-256') ?? '', secreto))) return json({ error: 'firma' }, 401);

  let cuerpo: unknown;
  try { cuerpo = JSON.parse(texto); } catch { return json({ error: 'JSON inválido' }, 400); }

  // Guardar es lo urgente (Meta reintenta si no hay 200). El borrador va después, en segundo plano.
  // Si uno falla se sigue con los demás y al final se responde 500: Meta reenvía el aviso completo
  // y los ya guardados se ignoran por meta_id, sin duplicar ni perder su borrador.
  const nuevos: { chat: number; id: number }[] = [];
  const audios: { chat: number; id: number }[] = [];
  const archivos: { chat: number; id: number }[] = [];
  let fallos = 0, deCliente = 0;
  for (const x of leerAviso(cuerpo)) {
    try {
      const g = await guardar(x);
      if (g && x.autor === 'cliente') deCliente++;
      if (g && x.autor === 'cliente' && x.texto) nuevos.push(g);
      else if (g && x.autor === 'cliente' && x.tipo === 'audio') audios.push(g);
      else if (g && x.autor === 'cliente' && SIN_RESPUESTA.indexOf(x.tipo) === -1) archivos.push(g);
    } catch (e) { fallos++; console.error('guardar', x.canal, x.metaId, String(e)); }
  }
  const trabajo = (async () => {
    for (const n of nuevos) {
      // Con MOTOR=nuevo (o =prueba en los chats de prueba) responde el motor 2 y no hace falta la sombra.
      if (usaMotor2(n.chat)) {
        await redactar2(n.chat, n.id).catch((e) => console.error('borrador2', n.chat, String(e)));
        continue;
      }
      // El motor 2 en sombra corre al lado (no espera al borrador de hoy ni lo toca).
      await Promise.all([
        redactar(n.chat, n.id).catch((e) => console.error('borrador', n.chat, String(e))),
        sombra(n.chat, n.id).catch((e) => console.error('sombra', n.chat, String(e))),
      ]);
    }
    // Un audio no lo puede escuchar el asistente: pasa a César (pedido del dueño, 27-11).
    for (const n of audios) {
      try { await derivarSinModelo(n.chat, n.id, 'mandó un audio: escúchalo y contéstale tú', 'Gracias, escucho tu audio y te respondo.'); }
      catch (e) { console.error('audio', n.chat, String(e)); }
    }
    // Con el borrador listo se avisa al equipo (0014). Si esto falla, la base lo reintenta en un minuto.
    if (deCliente) { try { await procesarAvisos(); } catch (e) { console.error('avisos', String(e)); } }
    // Fotos y archivos al final, porque esperan por si el cliente sigue escribiendo.
    await Promise.all(archivos.map((n) => redactarArchivo(n.chat, n.id).catch((e) => console.error('archivo', n.chat, String(e)))));
  })();
  // @ts-ignore EdgeRuntime existe en Supabase
  if (typeof EdgeRuntime !== 'undefined') EdgeRuntime.waitUntil(trabajo); else await trabajo;
  return fallos ? json({ error: 'guardar', fallos, guardados: nuevos.length }, 500)
                : json({ ok: true, guardados: nuevos.length });
});
