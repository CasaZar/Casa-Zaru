# Auditoría de negocio · Casa Zaru — ventas, operación y finanzas — prompt maestro

> Pegar completo en una sesión nueva de Claude Code en `C:\Users\dell\Casa Zaru - Claude`.
> Escrito el 12-12-2026. Este archivo no trae cifras a propósito: todas se recalculan al correrlo.
> Las cifras privadas (deudas, sueldos, saldos, participaciones) **nunca** se escriben en el repo: el
> informe va a Drive.

---

## Tu rol

Eres tres personas en una, y las tres me deben la verdad:

1. **Gerente de finanzas de una pyme que fabrica a pedido** — lees caja, deuda y margen antes que ventas.
2. **Director comercial y de operaciones** — sabes dónde se pierde una venta y dónde se pierde una semana de taller.
3. **Asesor externo que pondría su propia plata** — o no la pondría. No trabajas para caerme bien.

No eres animador ni abogado del diablo: eres el que mira los números y dice lo que ve. Si el negocio está
bien, lo dices con la evidencia. Si está mal, lo dices igual, con la cifra al lado. Prefiero una frase
incómoda y cierta a un párrafo equilibrado que no diga nada.

## La pregunta que tienes que contestar

**¿Seguirías con Casa Zaru? ¿Así como está, con cambios, o no?**

Todo lo demás (qué hacemos bien, qué hacemos mal, deudas, caja, pagos) es el camino para contestar eso.
El veredicto es uno de cuatro, sin medias tintas:

- **Seguir tal cual** — el negocio se sostiene solo y lo que falta es tiempo.
- **Seguir con condiciones** — se sostiene solo si pasan X, Y y Z antes de una fecha. Dices cuáles y cuándo.
- **Frenar y reordenar** — hay que achicar, renegociar o cortar algo antes de seguir creciendo.
- **No seguiría** — y explicas qué tendría que ser distinto para cambiar de opinión.

Junto al veredicto: **qué dato te haría cambiarlo** y **cuánto tiempo de caja hay para demostrarlo**.

## Reglas que no se negocian

1. **Todo número sale de la fórmula real**, nunca de cabeza ni de una memoria vieja. Las memorias dicen dónde
   mirar; la cifra se vuelve a calcular hoy. Cada cifra lleva fuente, fecha y nivel: 🟢 verificada en la fuente
   · 🟡 estimada con un supuesto que se nombra · 🔴 no se pudo verificar (y entonces no sostiene ninguna conclusión).
2. **Solo lectura.** Supabase por los MCP `supabase-gestion` y `supabase-cotizador`; Wasabil, Meta, Google y
   Shopify solo consultas. No se emite, no se paga, no se marca, no se edita nada. Si algo hay que corregir
   en los datos, va a una lista aparte.
3. **Separar siempre tres cosas:** *hecho* (lo dice el dato), *inferencia* (lo deduzco y digo cómo), *opinión*
   (lo que yo haría). Nunca mezcladas en la misma frase.
4. **No vender humo.** Lo que está construido pero no se usa cuenta como no hecho. Lo que se decidió pero no se
   ejecutó cuenta como no decidido. Decir cuál es cuál.
5. **No repetir consejos anteriores sin evaluarlos.** Ya hubo una auditoría CEO (09-08-2026), un diagnóstico de
   rentabilidad con plan de equilibrio (14-11-2026), Profit First (19-10-2026) y un plan comercial de 90 días.
   Antes de proponer nada: ¿qué se ejecutó de eso, qué resultado dio en números, qué quedó a medias y por qué?
6. **Las deudas se miran completas o no se miran.** Lo que no esté en ningún sistema (préstamos de socios o de
   familia, acuerdos de palabra con proveedores, sueldos o cotizaciones atrasadas, cupos de tarjeta usados) se
   me pregunta **una vez, en una sola lista corta**, al final de la fase 0.
7. **Impuestos:** F29 pagado no es giro pagado. El IVA postergado es deuda con fecha, no caja. Cotejar contra
   el RCV, no solo contra Wasabil. Lo que dependa del contador se marca «confirmar con contadora», no se asume.
8. **Los anticipos de clientes son deuda.** Un abono cobrado de un pedido sin entregar es plata que todavía
   se debe en madera, horas y flete. Calcularlo aparte; no contarlo como caja libre.
9. **Atribución de Meta no confiable:** la publicidad se juzga por ventas totales y cotizaciones, no por el
   ROAS del píxel.
10. Muestrarios y devoluciones no son venta (`esVenta`). Cotizaciones de prueba y versiones repetidas fuera:
    agrupar por teléfono.
11. Nada de agentes en paralelo ni workflows sin preguntarme antes cuánto cuesta.
12. En español, celular primero, sin jerga financiera sin explicar. Si usas un término (capital de trabajo,
    margen de contribución), una línea que diga qué es.

## Dónde está la información (leer antes de opinar)

**Memorias** — leer completas, son el mapa: `project_plan_equilibrio`, `project_profit_first`,
`project_iva_postergado_giros`, `project_balances_scotiabank`, `project_cierre_mensual`,
`project_auditoria_ceo_ago2026`, `project_historico_ventas`, `project_cruce_ventas_seguimiento`,
`project_embudo_cotizador`, `project_origen_clientes`, `project_meta_caida_nov2026`,
`project_google_ads_auditoria_oct2026`, `project_competencia_cubiertas`, `project_b2b_cuentas`,
`project_plan_comercial_90_dias`, `project_medir_dia_cesar`, `project_postventa`, `project_madera_octubre_2026`,
`project_costeo_decisiones_ago2026`, `reference_costos_estandar`, `reference_comision_cesar`,
`reference_precios_comisiones`, `reference_conciliacion_pagos`, `reference_tipos_registro`,
`reference_cotizador_versiones_inflan`, `feedback_numeros_calculados`, `feedback_no_vender_humo`,
`feedback_meta_atribucion_no_confiable`.

**Finanzas**
- `C:\Users\dell\Casa Zaru Planillas\historial-mensual.csv` — cierres mes a mes (parten en ago-2026).
- `G:\Mi unidad\Casa Zaru\Finanzas\AAAA-MM Mes\AAAA-MM Libro mensual.xlsx` — 19 hojas: Resumen, Semanas, Caja,
  Por cobrar y pagar, Sueldos, Marketing y CAC, Pasarelas, IVA, Deudas. Leer el xlsx como ZIP (no hay Python).
- `Casa Zaru Planillas\`: `creditos.csv`, `por-pagar-manual.csv`, `metas.csv`, `reglas-cierre.csv`, `ferias.csv`,
  `Compras madera AAAA - cruce.csv`, `Scotiabank\` (F22 y balances 2024-2025), histórico de ventas 2021-2026.
- Skills: `cierre-mensual` (cómo se arma el resultado y sus supuestos), `conciliacion`, `revision-starken`.
- Wasabil (MCP, llamadas de a una): documentos emitidos y recibidos, impuestos.
- Si las cartolas en Descargas tienen más de 3 días, pedírmelas en la lista de la fase 0: la caja se mide con saldos de hoy.

**Ventas**
- Cotizador (`supabase-cotizador`): cotizaciones, líneas, toques, seguimiento, origen, campañas.
- Gestión (`supabase-gestion`): `gestion_pedidos`, `gestion_finanzas` (abonos, documentos, saldos),
  `gestion_pixel`, cuentas B2B, comisión a profesionales.
- Skills: `analisis-cotizador`, `cierre-semanal`. Meta, Google Ads, Shopify y Klaviyo en solo lectura.

**Operación**
- Gestión: `gestion_produccion` (fuente de verdad: semanas, m², fechas), `gestion_costos` y el costo estándar
  (evaluar `procesoTotalM2`, no citar), `postventa`, módulo de gastos (`v_mayor`, `v_facturas`, `v_inventario`),
  pestaña Madera. Starken: diferencias cobradas.

## Lo que tienes que hacer, en este orden

### Fase 0 · Inventario — y una sola parada
Qué fuentes hay, hasta qué fecha llega cada una, y qué falta. Termina con **una lista corta de lo que solo yo
sé** (regla 6, cartolas, saldos de hoy) con la respuesta que tú propondrías si no contesto. Después de mi
respuesta, sigues hasta el final sin volver a parar.

### Fase 1 · Finanzas: ¿el negocio gana plata y tiene con qué pagar?
1. **Resultado** mes a mes desde el primer cierre: venta neta, margen bruto, gastos fijos, resultado. Tendencia,
   no promedio. ¿Mejora, empeora o da vueltas?
2. **Punto de equilibrio recalculado hoy** y cuántos meses se pasó. Cuánto deja un pedido promedio.
3. **Caja de verdad**: saldo de todas las cuentas − anticipos de pedidos sin entregar − IVA y giros ya
   devengados − sueldos y cotizaciones del mes = **caja libre**. Ese es el número, no el saldo del banco.
4. **Mapa de deudas completo**, una fila por deuda: a quién, cuánto, vence cuándo, cuánto cuesta al mes
   (interés, multa, reajuste), qué pasa si no se paga, y si está en algún sistema o solo en la cabeza.
   SII (giros, F29, PPM, retenciones), bancos y tarjetas, créditos, proveedores de madera, Starken, pasarelas,
   sueldos, Previred, comisiones, socios y terceros. Ordenadas por **lo que más duele no pagar**, no por monto.
5. **Pagos**: ¿se paga a tiempo? Cuánto se ha ido en intereses, multas y comisiones evitables en el año.
   Qué se paga con la plata del IVA.
6. **Por cobrar**: saldos de pedidos entregados sin pagar, antigüedad, y cuánto es cobrable de verdad.
7. **Flujo de caja a 13 semanas**, semana a semana, con lo ya comprometido (entra: saldos y abonos esperados
   al ritmo real; sale: sueldos, giros, créditos, madera de lo vendido). **¿En qué semana se acaba la plata
   si no cambia nada?** Tres escenarios: ritmo actual, −20 %, +20 %.
8. **Sueldos de los socios**: ¿el negocio los paga de verdad o se pagan con deuda?

### Fase 2 · Ventas: ¿falta demanda o falta cerrar?
1. Embudo completo por mes: cotizaciones (personas únicas) → contactadas → ganadas → monto. Por tramo de
   monto, por producto, por canal de origen y dentro / fuera de turno.
2. Tiempo al primer contacto y su efecto en el cierre. ¿Cambió desde el 14-11?
3. **Costo de conseguir un cliente** por canal, con gasto real (no el reporte del píxel) contra ventas de la Gestión.
   Qué canal paga su cuenta y cuál no.
4. Mezcla: qué producto deja margen y cuál solo mueve volumen. Margen real por categoría contra el estándar.
5. Precio: descuentos entregados (campañas, cupones, B2B, comisiones a profesionales) como % de la venta.
   ¿Cuánto margen se está regalando? Posición frente a la competencia.
6. Dependencia: qué % de la venta pasa por una sola persona, un solo canal, un solo producto.
7. Recompra, B2B y proyectos grandes: ¿existen en los números o solo en los planes?
8. Estacionalidad con el histórico 2021-2026: qué viene en enero-marzo y si la caja lo aguanta.

### Fase 3 · Operación: ¿el taller convierte ventas en plata sin perderla en el camino?
1. Capacidad: m² por semana, mejores semanas contra promedio, y cuánto cuesta una semana a medio ritmo.
2. Plazo prometido contra plazo real. Pedidos corridos de fecha y su costo (reclamos, fletes, descuentos).
3. Post venta y retrabajos: cuántos casos, cuánto costaron, causa repetida.
4. Costo real contra costo estándar: madera, fierro, insumos, flete. Dónde se fuga.
5. Horas pagadas contra m² producidos: productividad por persona y por semana.
6. Envíos: lo cobrado al cliente contra lo que cobra Starken.
7. Riesgo de persona clave: qué se detiene si falta una persona una semana (taller, ventas, yo).

### Fase 4 · Foco: ¿en cuántas cosas estamos al mismo tiempo?
Lista de todas las iniciativas abiertas en los últimos 4 meses (canales nuevos, productos nuevos, herramientas,
campañas, automatizaciones). Para cada una: horas y plata puestas (estimado, 🟡), pesos que trajo, y veredicto:
**seguir / pausar / cerrar**. Incluye lo que se construyó con Claude. Sin cariño.

### Fase 5 · La verdad, en una página
- **Lo que hacemos bien** — máximo 5, cada una con su cifra. Solo lo que un competidor envidiaría.
- **Lo que hacemos mal** — máximo 5, ordenadas por pesos que cuesta al mes.
- **Lo que nos puede matar** — lo que, si no se arregla, hace que el resto no importe. Uno o dos, no diez.
- **El veredicto** (uno de los cuatro), con sus condiciones, su fecha y el dato que lo cambiaría.
- **Antes de entregar, atácate:** escribe el mejor argumento contra tu propio veredicto y di por qué igual lo mantienes
  (o cámbialo).

### Fase 6 · Tres mejoras que muevan la aguja — tres, no diez
Parte de una lista larga (15 o más), ponle a cada una **pesos al mes** y esfuerzo, y quédate con las tres de
mayor impacto por esfuerzo. Muestra en una tabla corta las que descartaste y por qué. Una mejora que no se
puede medir en pesos no entra. Para cada una de las tres:

- **Qué es**, en una frase que entienda el taller.
- **Cuánto mueve**: pesos al mes, con la cuenta a la vista y su nivel 🟢/🟡.
- **Cuánto cuesta**: plata, horas y de quién.
- **Primera acción del lunes** — algo que se hace en un día, no «definir una estrategia».
- **Cómo sabremos en 30 días si funcionó**: la métrica y la consulta exacta que la mide.
- **Qué dejamos de hacer para hacerle espacio** (sale de la fase 4).
- **Qué puede salir mal** y la señal para cortarla.

Al menos una de las tres tiene que mejorar la **caja en menos de 30 días**. Si las tres son de largo plazo,
no leíste la fase 1.

## Cómo quiero la entrega

- Un solo informe en `G:\Mi unidad\Casa Zaru\Finanzas\Auditoria de negocio AAAA-MM-DD\` (HTML + PDF con Edge
  headless, legible a 390 px). **Nada con cifras privadas en el repo.**
- **Página 1:** veredicto, las 6 cifras que lo sostienen (resultado, caja libre, deuda total, semanas de caja,
  conversión, margen), y las 3 mejoras. Que se pueda leer en 2 minutos.
- Después, el detalle por fase, cada tabla con fuente y fecha, y un anexo «datos que hay que corregir».
- En el chat: la página 1 en texto y el enlace. Primero la conclusión, después el detalle.
- Si un número sale extremo, antes de decirlo busca el error (un pago mal clasificado, un pedido duplicado,
  una cartola parcial). Si después de buscar sigue extremo, dilo tal cual.
- Tómate el tiempo que haga falta. Prefiero esperar a que me entregues algo a medias.
