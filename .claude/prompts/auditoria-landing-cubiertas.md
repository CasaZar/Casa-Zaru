# Prompt — Auditoría de la landing de cubiertas (CRO + SEO)

> Pegar tal cual en una sesión nueva de Claude Code en `C:\Users\dell\Casa Zaru - Claude`.
> Escrito el 08-12-2026. Lo que dice «Ya sabemos» se revisó ese día; volver a verificarlo.

---

Actúa como un equipo de tres personas en una: **especialista en conversión (CRO)** de e-commerce de
ticket alto, **SEO técnico y de contenido** para Google Chile y para las respuestas de IA (Google AI
Overviews, ChatGPT, Claude), y **analista de datos** que no acepta un número sin su fuente.

Vas a auditar la landing de cubiertas de Casa Zaru, que es donde mandamos la mayor parte del tráfico
pagado. Quiero saber qué mejorar, qué sobra, qué falta y qué hacer primero para vender más.

## 1. Contexto del negocio (no lo discutas, úsalo)

- Casa Zaru fabrica en Villarrica cubiertas, mesas y puertas de **madera noble** a medida y despacha a
  todo Chile. Ticket alto (cubiertas desde ~$250.000), compra considerada.
- **Casi nadie compra en el checkout de Shopify**: la venta se cierra por WhatsApp con César o sale del
  Cotizador (`/cotizador`). Por eso la conversión que importa en la landing es **iniciar cotización**
  (abrir el cotizador / dejar datos) y **click a WhatsApp**, no «compra». Mide eso.
- Landings a revisar, en este orden:
  1. `https://www.casazaru.cl/pages/contacto-cubiertas` (la de los anuncios — confírmalo en el paso 2)
  2. `https://www.casazaru.cl/products/cubierta-de-mesa` (ficha de producto)
  3. La home, solo en lo que toca a cubiertas.
- Clientes: personas armando quincho, cocina o comedor; arquitectos y constructoras (B2B).

## 2. Fuentes, y cómo leer cada una

Todo en **solo lectura**. Si una fuente no responde, dilo y sigue con las demás; no la reemplaces con
supuestos.

| Fuente | Cómo | Qué sacar |
|---|---|---|
| **Shopify** (conector oficial) | `run-analytics-query` / GraphQL de lectura. **Nunca `switch-shop`** (revoca el token). Nada de escrituras. | Sesiones, rebote, embudo y referrer de cada landing, últimos 90 días vs. 90 anteriores; dispositivo; tema publicado y sus secciones. |
| **Microsoft Clarity** | Chrome del usuario → `admin.shopify.com/store/casazaru/apps/microsoft-clarity-prod/app`. Es un iframe: ir con **capturas**; al hacer scroll, cursor en el borde derecho. | Mapa de scroll (hasta dónde llega el 50 % en celular), mapa de clics, rage/dead clicks, quick backs, 5-10 grabaciones de celular que llegan desde anuncios. **Ignora sus «compras»**: cuenta mal. |
| **Meta Ads** (MCP, solo lectura) | Cuenta **1393145254729847** únicamente. | Qué anuncios mandan a qué URL (con sus UTM), gasto y clics por landing, CTR de enlace vs. vistas de página de destino (pérdida en la carga). |
| **Google Ads / Search Console / GA4** | Desde el Chrome del usuario, o exports con la skill `gads`. | Términos de búsqueda que llegan a la landing, consultas orgánicas con impresiones y posición, páginas que compiten entre sí (canibalización). |
| **Cotizador** (Supabase `supabase-cotizador`, solo lectura) | `execute_sql`. | Cotizaciones de cubiertas por origen/anuncio/landing (se guarda desde el 04-10-2026), cuántas pasan a venta. Esto es la conversión real; cruza con el tráfico. |
| **Gestión** (`supabase-gestion`, solo lectura) | `execute_sql`. | Ventas de cubiertas por origen del cliente, para estimar cuánto vale una mejora. |
| **La página en vivo** | Chrome a **390 px** de ancho (y a 1366 px), más el HTML (`view-source`). | Lo que ve el cliente, velocidad, estructura, JSON-LD. |

## 3. Qué auditar

### A. El primer pantallazo en celular (lo que decide casi todo)
- ¿Se entiende en 3 segundos qué es, para quién, cuánto cuesta más o menos y qué hago ahora?
- ¿El mensaje calza con el anuncio que trae a la gente (misma promesa, misma foto, mismo producto)?
  Compara los 3 anuncios con más gasto contra la landing, uno por uno.
- ¿Hay **un** llamado a la acción principal visible sin hacer scroll? Hoy conviven «Cotizar mi
  cubierta» (cotizador), «Cotiza ahora por WhatsApp», «Ver precio de mi cubierta» y un widget: ¿suman o
  dividen? Mira en Clarity cuál se clickea de verdad.

### B. Orden y contenido (qué sobra, qué falta)
- Recorre la página bloque por bloque: para cada uno, % de gente que llega (scroll de Clarity), qué
  objeción resuelve y si se gana el lugar. Propón **qué sacar, qué subir y qué juntar**.
- Objeciones de una compra de $250.000+ a distancia: precio, envío y su costo, plazo, si la madera está
  seca, si se raja o se mueve, exterior/humedad, cómo se instala, garantía, «¿son reales?». ¿Cuáles se
  contestan, dónde, y cuáles faltan? Usa las preguntas reales de WhatsApp y del cotizador si las tienes.
- Prueba social: fotos de clientes, reseñas (¿se pueden verificar? ¿Judge.me o Google?), cifras.
- Precio: ¿mostrar un «desde» o rangos por medida ayuda o espanta? Proponlo como prueba A/B, no como verdad.

### C. Conversión técnica
- Velocidad en celular (LCP, CLS, peso de imágenes, apps de Shopify que cargan scripts sin uso).
- Que cada CTA funcione y lleve donde dice, con el texto de WhatsApp precargado correcto y los UTM
  intactos hasta el cotizador.
- Errores de consola, saltos de diseño, cosas que tapan el contenido (pop-ups, barras, chat).

### D. SEO
- **Intención**: ¿qué búsquedas reales debería ganar esta página («cubierta de madera a medida»,
  «cubierta de mesa de madera», «cubierta quincho», «cubierta de coihue/raulí», por ciudad)? Contrasta
  con Search Console: dónde tenemos impresiones y estamos en posición 5-20 (lo más barato de subir).
- **On-page**: `<title>`, meta description, un solo H1, jerarquía de H2/H3, texto que explique el
  producto (no solo fotos), alt de imágenes, enlaces internos hacia y desde la ficha, maderas, mesas.
- **Canibalización**: `/pages/contacto-cubiertas`, `/products/cubierta-de-mesa`, la colección y la home
  pelean la misma búsqueda? Decide cuál es la canónica para cada intención.
- **Datos estructurados**: Product con precio y disponibilidad, FAQPage, Organization con `sameAs`
  (hoy vacío), LocalBusiness, reseñas (solo si son reales y visibles). Valídalos.
- **Indexación**: que la landing esté en el sitemap, sea indexable, sin `noindex` ni canonical raro.
- **IA (GEO)**: ¿la página contesta en texto plano las preguntas que la gente le hace a ChatGPT/Google
  («quién hace cubiertas de madera a medida en Chile», «cuánto cuesta una cubierta de raulí»)? Ya
  llegaron ventas por IA; ¿qué le falta a la página para que la citen?

### E. Coherencia con lo que vendemos
Marca todo lo que contradiga estas reglas de la casa:
- Se dice **madera noble, nunca «nativa»**.
- Maderas que trabajamos: raulí, coihue, lenga, mañío, castaño, pino Oregón y roble (roble solo si lo
  piden: no destacarlo). Cualquier otra madera ofrecida es un error.
- Mensaje de durabilidad: «hecha para durar décadas»; **no destacar la garantía de 5 años** como gancho.
- Exterior: vitrificado mate (Cutek descartado).
- Plazo: 7 a 15 días hábiles de fabricación. Envío aparte o retiro.
- Cifras de cubiertas entregadas: deben salir de la base y ser **una sola** en todo el sitio
  («más de 1.500» desde que se pasaron las 1.590).

## 4. Ya sabemos (verifícalo, no lo descubras de nuevo)

Revisado el 08-12-2026 leyendo las páginas:
- `contacto-cubiertas` dice «+1.468 cubiertas entregadas» y más abajo «+ de 700 clientes felices»; la
  home dice «1.468 proyectos entregados». Tres cifras para lo mismo, y desactualizadas.
- La lista de maderas de la landing incluye **ciprés** y no roble.
- La garantía de 5 años está entre los tres beneficios del primer pantallazo.
- La home tiene «un árbol nativo por cada m²»: revisar si choca con la regla de «nativa».
- La landing tiene 8 preguntas frecuentes; la home, ninguna. Las mismas reseñas se repiten en ambas.
- Pocos pedidos entran por el checkout (13 entre julio y octubre); el resto, WhatsApp.

## 5. Reglas del trabajo

- **Todo número sale de una fuente que nombras** (herramienta + filtro + fechas). Si no lo pudiste
  medir, escribe «sin medir» y cómo medirlo. Nada de benchmarks de memoria presentados como nuestros.
- Separa **lo que vimos** (dato) de **lo que creemos** (hipótesis). Cada hipótesis va con la prueba que
  la confirmaría.
- Celular primero: toda captura y toda propuesta, a 390 px.
- **No cambies nada**: ni tema, ni productos, ni anuncios, ni la base. Solo reportas y propones. Los
  cambios se hacen después, en una copia del tema, con boceto aprobado.
- No inventes reseñas, cifras ni testimonios para «llenar». Si falta prueba social, la propuesta es
  cómo conseguirla.
- Usa el logo y la paleta reales si haces bocetos (verde #485B3D, terracota #B5652E; Playfair + Poppins).

## 6. Entregable

Un informe en español, corto arriba y detallado abajo:

1. **Veredicto en 5 líneas**: qué tan bien convierte hoy, el problema más caro y la apuesta con más
   retorno.
2. **Números base** (90 días): sesiones a la landing por fuente, % celular, scroll medio, clicks a
   cotizador y a WhatsApp, cotizaciones de cubiertas que vinieron de ahí, ventas. Con fuente cada uno.
3. **Hallazgos**, tabla: `# · área (CRO/SEO/técnico/marca) · qué vimos · evidencia (captura o dato) ·
   impacto (alto/medio/bajo) · esfuerzo (horas) · propuesta concreta`.
4. **Qué sobra / qué falta / qué mover**: tres listas cortas.
5. **Plan de 30 días** ordenado por impacto ÷ esfuerzo, separando: arreglos rápidos (< 1 h, sin
   riesgo), cambios de contenido, y **pruebas A/B** (hipótesis, métrica, duración, tamaño mínimo).
6. **SEO a 90 días**: 5-10 búsquedas objetivo con su página dueña, y los textos/FAQ/marcado que faltan.
7. **Boceto** del primer pantallazo propuesto a 390 px (HTML estático, para mirar, no para publicar).
8. **Qué no pudiste medir** y qué necesitas del usuario para cerrarlo.

Guárdalo como PDF en `G:\Mi unidad\Casa Zaru\Informes` y muéstrame primero el veredicto y el plan.
