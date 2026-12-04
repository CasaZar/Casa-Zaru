# Histórico de ventas 2021-2026

Arma, a partir de las planillas viejas y del respaldo de Gestión, un solo histórico de ventas y de pedidos del taller.
Las salidas (CSV + xlsx) llevan nombres, correos y celulares: van a `Casa Zaru Planillas\historico` y a
`Drive\Casa Zaru\Finanzas\Historico ventas`, nunca al repo.

Cómo regenerarlo (PowerShell 5.1, sin Excel ni Python):

1. Exportar cada planilla a CSV (una carpeta por archivo, el nombre de la carpeta es la clave `a` de la configuración):
   `.\export-xlsx.ps1 -Path "...\VENTAS CASA ZARU 2024 .xlsx" -OutDir datos\v2024`
   (idem `v2025` = VENTAS CASA ZARU 2025 (1).xlsx, `vgen` = VENTAS GENERAL 2025 - 2026 (4).xlsx,
   `taller2024` = PEDIDOS CASA ZARU TALLER 2024.xlsx).
2. `.\consolidar.ps1 -Datos <carpeta datos>` (toma el último `respaldo-gestion-*.json` de Drive; `-SinDrive` para no copiar).

`lib-hist.ps1` trae el lector de números chilenos, fechas, el normalizador de encabezados y el escritor xlsx
(copiado de `libro-mensual.ps1`). `ver.ps1` muestra un CSV exportado de forma compacta para inspeccionar hojas.

Reglas que aplica: semanas por su lunes; serie oficial = planilla de ventas desde sep 2024 (valor del producto con IVA,
sin envío ni comisiones), antes el taller con el precio real cuando existe y, si solo hay costo de Cristián, costo × la razón
precio/costo mediana del mes (1,2 a 1,35 según la época). Piezas duplicadas entre hojas se marcan y no se cuentan.
Devoluciones y muestrarios no suman. Los detalles de cada época están en la hoja «Fuentes y notas» del xlsx.
## Planilla de revisión 2025-2026 (antes de subir el histórico a la Gestión)

`pedidos-2025-2026.ps1` arma `Ventas y pedidos 2025-2026 (para revisar).xlsx` (privado: `Casa Zaru Planillas\historico` + Drive):
una fila por venta con cliente, contacto, pagos y el detalle del taller cruzado, más «Piezas taller», «Taller sin venta»,
«Semana a semana» y «Qué falta». Requiere haber corrido `consolidar.ps1` (usa `ventas-historico.csv` y `taller-historico.csv`).

1. `.\export-xlsx.ps1 -Path "...\PEDIDOS CASA ZARU (2).xlsx" -OutDir <tmp>\ped2025` (taller jul 2025 → abr 2026, hoja «ENERO TODOS» llega al #447)
2. `.\export-xlsx.ps1 -Path "...\VENTAS GENERAL 2025 - 2026 (4).xlsx" -OutDir <tmp>\vgen` (fecha/correo/celular de ago-sep 2025)
3. `.\export-xlsx.ps1 -Path "...\PIXEL VENTAS (1).xlsx" -OutDir <tmp>\pixel` (carga offline a Meta: fecha, correo y celular por venta, 2022 → hoy)
4. Cartolas BCI 7175 («Movimientos detallado»): cada una con `export-xlsx.ps1` a `<tmp>\bci\c1`, `c2`… (pagos de las ventas sin abonos)
5. `.\pedidos-2025-2026.ps1 -Taller2025 <tmp>\ped2025 -VentasGeneral <tmp>\vgen -Pixel <tmp>\pixel -Cartolas <tmp>\bci` (`-SinDrive` para no copiar)

2024: `.\pedidos-2025-2026.ps1 -Anio 2024 -Pixel <tmp>\pixel [-Cartolas <tmp>\bci2024]` arma
`Ventas y pedidos 2024 (para revisar).xlsx`. Sep-dic sale de VENTAS CASA ZARU 2024; ene-ago no tiene planilla de ventas y cada
pedido del taller (por N°, o comprador + semana antes de la numeración) pasa a ser una venta, con el valor del taller o el
estimado (marcado). El total anual calza con `serie_bruta` 2024 de `resumen-anual.csv`. Las ventas 2024 no anotan folio: sin semana
por Wasabil. Cliente de una sola palabra («SONIA»): se completa con PIXEL (mismo nombre, mes ±1, monto ±15 %, único candidato) o
con un link de Mercado Pago que lo nombre si cubre 90-115 %; todo marcado para revisar.

Correcciones revisadas a mano: `correcciones-taller-2025-2026.csv` (`taller;accion;venta;mes;cliente;valor;nota`, en
`Casa Zaru Planillas\historico`, privado). `misma_venta` amarra un pedido del taller a una venta (por N° o por el nombre exacto
de una venta sin N°), `no_venta` lo saca de «Taller sin venta» (reposición, pieza repetida) y `es_venta` agrega una venta que no
estaba en ninguna planilla, con el valor si se conoce. Ganan sobre el cruce automático y quedan marcadas «corrección: …».
Notas sin punto y coma. Primera tanda el 04-12-2026: de 39 pedidos sin venta quedaron 3.

Contactos de Shopify: `shopify-clientes-faltantes.csv` (`nombre;correo;celular`, en `Casa Zaru Planillas\historico`), sacado
con el conector de Shopify en solo lectura buscando por nombre; el script lo lee solo si existe.

Pagos de Mercado Pago: `mercadopago-cobros.csv` (`fecha;monto;nombre;descripcion;correo`, mismo lugar, privado). La actividad
de MP solo deja ver el último año: de ahí sale el cliente de cada cobro (`/activities/detail/<id>`, campo «Cliente»). Lo anterior,
del reporte «Cobros» (Reportes → Cobros, hasta un año por reporte), que no trae nombre: se asigna por correo y monto. El script
lo aplica solo a ventas sin abonos, igual que la cartola, y lo marca «pagos según Mercado Pago (revisar)». Klaviyo no aporta:
los clientes de WhatsApp no tienen perfil allí (revisado el 30-11-2026).

Desde may 2026 el detalle sale de `gestion_produccion` del último respaldo. La semana de dic 2025-abr 2026 sale de la fecha
de la boleta/factura: `wasabil-documentos-*.csv` (`tipo;folio;fecha`, leído de Wasabil en solo lectura); las tandas de
regularización (8+ documentos el mismo día) no se usan. Cruce venta ↔ taller en pasadas: N° y nombre → nombre en N° vecino
(±5; mar-jun 2025 y ago-sep 2025 vienen corridos) → su N° aunque el nombre no calce (marcado).

## Cruce con el SII

`sii-ventas-mensual.csv` (en `Casa Zaru Planillas\historico`, privado) trae el Resumen del Registro de Ventas del SII por mes y
tipo de documento (`periodo;tipo;docs;exento;neto;iva;total;nombre`). Se saca de www4.sii.cl/consdcvinternetui con la sesión del
usuario en Chrome: el servicio `facadeService/getResumen` recibe `{rutEmisor, dvEmisor, ptributario, estadoContab: 'REGISTRO',
operacion: 'VENTA'}` y el token de la cookie `TOKEN` como `conversationId`; se puede pedir un período tras otro con `fetch`
desde la misma página (64 meses en menos de un minuto). Si el archivo existe, `consolidar.ps1` agrega las columnas SII y
`% documentado` = (33 + 39 + 41 + 48 − 61, con IVA) / serie bruta.
