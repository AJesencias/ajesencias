# Facturación interna de AJ Esencias

## Alcance
El módulo conserva facturas comerciales internas. No genera comprobantes fiscales y no integra DGII, NCF ni e-CF.

## Funciones
- Guardar una cotización como factura interna.
- Numeración consecutiva de presentación: AJ-F-000001, AJ-F-000002, etc.
- Historial de hasta 200 facturas recientes, con búsqueda por número o cliente.
- Reimpresión desde el historial en página A4 o tirilla térmica de 80 mm.
- Conservación de una copia de los artículos, cantidades, precios, total, abono y balance al momento de emitir.

Las facturas emitidas son inmutables desde el cliente: la tabla permite lectura e inserción, pero no actualización ni eliminación mediante el rol authenticated.

## Instalación
1. Confirmar que existe la función `public.aj_is_authorized_admin()` y que autoriza las cuentas propietarias correctas.
2. Confirmar respaldo reciente de Supabase.
3. En SQL Editor del proyecto correcto, ejecutar `supabase/migrations/20261130_aj_invoices_internal.sql`.
4. Publicar el `admin.html` de esta rama.
5. Iniciar sesión con una cuenta autorizada, completar MFA y crear una cotización de prueba.
6. Guardarla como factura y comprobar numeración, historial, búsqueda y ambas impresiones.

## Seguridad y datos
- RLS está habilitado en `aj_invoices`.
- Lectura e inserción requieren `owner_id = auth.uid()` y `aj_is_authorized_admin()`.
- No se conceden permisos de UPDATE ni DELETE al cliente autenticado.
- La migración no modifica las tablas de ventas, productos, inventario ni el payload comercial existente.
- La tabla nueva no se crea ni modifica en producción hasta que un administrador ejecute expresamente la migración.

## Limitación funcional actual
La factura guarda una fotografía de los datos de la cotización y su abono inicial. La aplicación aún no registra pagos posteriores desde el historial ni genera notas de crédito/anulaciones. No debe presentarse como módulo fiscal o contabilidad formal.
