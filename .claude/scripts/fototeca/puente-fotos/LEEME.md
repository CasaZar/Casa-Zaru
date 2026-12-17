# Puente de fotos (Apps Script, cuenta hola@)

La página **cotizador.casazaru.cl/fotos.html** (Fototeca para el celular, 16-12-2026) manda fotos por
WhatsApp en 1600 px. Las miniaturas de la Fototeca miden 280 px y Drive no deja que otra página baje los
originales, así que las fotos pasan por este puente, que corre como hola@.

**Qué revisa antes de entregar una foto**
1. Que la sesión del Cotizador pueda leer el bucket `fototeca` (le pide a Supabase un link firmado de
   `datos.json` con esa sesión). Sin acceso al bucket, no entrega nada.
2. Que el id de Drive esté en `datos.json` o `datos-2.json`. Nada más del Drive de hola@ sale por aquí.

No guarda ni escribe nada y no tiene secretos (la llave de Supabase es la pública).

## Instalarlo (una vez, con la cuenta hola@)

1. script.google.com → **Proyecto nuevo**. Nombre: «Puente Fototeca».
2. Pegar `Codigo.gs` en el archivo de código.
3. Configuración del proyecto (engranaje) → marcar «Mostrar el archivo de manifiesto appsscript.json» →
   pegar `appsscript.json`.
4. Elegir la función `probarDrive` → **Ejecutar** → autorizar con hola@ (pide ver los archivos de Drive y
   conectarse a servicios externos). El registro debe decir «Drive OK».
5. **Implementar → Nueva implementación** → tipo «Aplicación web» → Ejecutar como: **Yo** → Quién tiene
   acceso: **Cualquier usuario**. Copiar la URL que termina en `/exec`.
6. Poner esa URL en `var PUENTE = '…'` de `fotos.html` (repo Cotizador), commit y push.

«Cualquier usuario» es necesario para que el teléfono lo llame sin cuenta de Google; la protección es la
revisión de la sesión y del índice de arriba.

## Cambiarlo
Editar el código y **Implementar → Gestionar implementaciones → editar → Versión nueva**. Así la URL no
cambia. Una implementación nueva da otra URL y hay que cambiarla en `fotos.html`.

## Límites
- Videos de hasta 16 MB; los más pesados se mandan desde Drive.
- Las piezas recién publicadas tardan hasta 10 minutos en entrar a la lista del puente.
- Cuota de Apps Script: 20.000 pedidos a otros servicios por día. Cada foto usa unos 3.
