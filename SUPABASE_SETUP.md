# Configuración de sincronización segura para AJ Esencias

El módulo actual de Gestión Comercial funciona en el navegador y ofrece respaldo/restauración JSON. Para sincronizar datos privados entre teléfonos y computadoras, AJ Esencias necesita un proyecto Supabase propio.

## 1. Crear el proyecto
1. Crear un proyecto en https://supabase.com/ con una cuenta controlada por los propietarios de AJ Esencias.
2. Elegir una contraseña de base de datos fuerte y guardarla en un gestor de contraseñas.
3. En Authentication > Providers, mantener habilitado Email y configurar confirmación de correo.
4. En Authentication > URL Configuration, agregar el dominio publicado de AJ Esencias como Site URL y Redirect URL.

## 2. Crear las tablas protegidas
1. Abrir SQL Editor en Supabase.
2. Copiar y ejecutar el contenido de `supabase/schema.sql`.
3. Verificar que las cinco tablas `aj_products`, `aj_sales`, `aj_sale_payments`, `aj_expenses` y `aj_purchases` tengan Row Level Security (RLS) habilitado.

Cada registro tiene `owner_id` y las políticas solo permiten a un usuario autenticado consultar o modificar sus propios registros. No desactivar RLS.

## 3. Credenciales
En Project Settings > API, copiar:
- Project URL.
- Publishable key (o anon key heredada).

La clave pública/publishable puede utilizarse en el navegador únicamente porque las políticas RLS protegen las tablas. **Nunca** colocar la service_role key, una contraseña de base de datos ni tokens privados en el HTML, GitHub o mensajes.

## 4. Restringir la administración a cuentas autorizadas
1. En Supabase > SQL Editor, ejecutar también `supabase/migrations/20261127_aj_admin_allowlist.sql`.
2. Esta migración activa RLS y reemplaza las políticas de las tablas privadas para que solo la cuenta cuyo correo esté en la lista autorizada pueda leer o modificar datos. Actualmente la lista contiene `ambardilone06@gmail.com`.
3. No añadas correos que no sean de los propietarios. Para incorporar a Jeremy más adelante, agrega su correo verificado a la lista dentro de `aj_is_authorized_admin()` y vuelve a ejecutar la migración.
4. Las fotografías de productos mantienen lectura pública para que la tienda pueda mostrarlas; la carga, sustitución y eliminación quedan limitadas a la cuenta autorizada.

## 5. Separar el catálogo público
1. Ejecutar `supabase/migrations/20261127_aj_public_catalog.sql` después de la migración de administradores autorizados.
2. La tabla `aj_public_catalog` contiene solo identificador de producto, categoría, nombre, precio e imagen. No contiene costos, existencias, proveedores, ventas, clientes ni movimientos.
3. El sitio carga el catálogo desde esta tabla con acceso público de solo lectura. La cuenta administrativa autorizada publica los cambios desde la información privada sincronizada.
4. El sitio ya no carga los registros privados desde localStorage cuando un visitante no ha iniciado sesión; al cerrar sesión o bloquearse, elimina las copias locales privadas y vuelve a mostrar únicamente el catálogo público.
5. La primera publicación del catálogo ocurre cuando la cuenta administrativa autorizada inicia sesión y existe un respaldo privado cargado. Si aún no se ejecutó esta migración, el catálogo remoto no podrá consultarse ni publicarse.

## 6. Endurecimiento final de seguridad (obligatorio)
Después de registrar Google Authenticator en las dos cuentas administrativas, ejecutar en este orden:

1. `supabase/migrations/20261129_aj_admin_allowlist_aal2_hardening.sql`.
2. `supabase/migrations/20261129_aj_require_mfa_aal2.sql`.
3. `supabase/migrations/20261202_aj_storage_aal2_policy_cleanup.sql`.

La tercera migración elimina las políticas antiguas de carga, edición y eliminación de imágenes que no exigían MFA, y vuelve a crear políticas que requieren cuenta autorizada, carpeta propia y JWT AAL2. Conserva la lectura pública de las fotos del catálogo.

Después, ejecutar `supabase/security_audit_read_only.sql` y revisar todas las políticas de `storage.objects`. Las políticas PERMISSIVE se combinan con OR: si queda otra política de INSERT, UPDATE o DELETE que permita escribir en `aj-product-images` sin allowlist y AAL2, debe corregirse antes de publicar. No elimines políticas que pertenezcan a otros buckets.

La migración SQL no se ejecuta desde GitHub ni desde el navegador: debe ejecutarse manualmente en SQL Editor del proyecto Supabase correcto. No la ejecutes hasta confirmar que ambas cuentas administradoras completaron MFA, para evitar bloquear el acceso administrativo.

## 7. Migración de datos
Antes de activar la nube:
1. Abrir Gestión Comercial en el sitio que contiene los datos actuales.
2. Pulsar **Respaldar datos** y guardar el archivo JSON en un lugar privado.
3. Probar la restauración del archivo en un navegador secundario.
4. Solo después de validar el respaldo, importar productos y registros a Supabase.

No subir el archivo de respaldo a un repositorio público: puede contener nombres de clientes, ventas, saldos y otros datos comerciales.

## Alcance actual
- Registro de ventas con validación de existencia y descuento de inventario.
- Costos unitarios, precios y existencias editables.
- Gastos por categoría.
- Compras de mercancía con actualización de existencias y costo promedio ponderado.
- Abonos y cuentas por cobrar.
- Resumen de ventas, costo de ventas, ganancia bruta y resultado estimado.
- Respaldo y restauración manual en JSON.

El resultado es gerencial y estimado; no sustituye contabilidad formal, conciliación bancaria, comprobantes fiscales ni declaraciones DGII.
