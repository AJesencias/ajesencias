# AJ Esencias — pruebas obligatorias antes de producción

Esta rama contiene cambios de preparación. No ejecutar migraciones en producción hasta completar todas las pruebas en un proyecto Supabase de staging con copia anonimizada de los datos.

## Orden de migraciones

1. `20261130_aj_tenant_permissions.sql`
2. `20261130_aj_storage_permissions.sql`
3. `20261201_aj_enforce_aal2_server.sql`
4. `20261201_aj_invoices_tenant.sql`

La función `aj_has_permission` de Storage exige AAL2 después del paso 3. Las rutas de objetos conservan el prefijo `auth.uid()` para no romper las cargas actuales.

## Matriz de pruebas

| Caso | Sesión / rol | Acción | Resultado esperado |
|---|---|---|---|
| 1 | Anónimo | Consultar o insertar facturas | Denegado |
| 2 | Usuario autenticado sin AAL2 | Consultar datos privados, facturas o escribir imágenes | Denegado por RLS/políticas |
| 3 | Master con AAL2 | Consultar y crear factura | Permitido |
| 4 | Admin con AAL2 | Consultar y crear factura | Permitido |
| 5 | Empleado sin permiso de facturación | Consultar o crear factura | Denegado |
| 6 | Master/Admin de otro tenant | Consultar facturas AJ Esencias | Sin filas / denegado |
| 7 | Admin | Insertar línea con cantidad cero, negativa o nula | Rechazado por trigger |
| 8 | Admin | Insertar subtotal distinto de suma de líneas | Rechazado por trigger |
| 9 | Admin | Insertar total distinto de subtotal + cargo | Rechazado por trigger |
| 10 | Admin | Insertar balance distinto de total - abono | Rechazado por constraint/trigger |
| 11 | Admin | Actualizar o borrar factura guardada | Denegado; historial inmutable |
| 12 | Master/Admin con AAL2 | Cargar imagen en carpeta propia | Permitido según permiso |
| 13 | Usuario sin permiso o sin AAL2 | Cargar, reemplazar o borrar imagen | Denegado |

## Pruebas funcionales de facturación

- Crear una cotización con varios productos, cargo adicional y abono.
- Guardarla y confirmar que el número AJ-F se muestra en el documento.
- Cerrar sesión, iniciar con la otra cuenta administradora del mismo tenant y comprobar que aparece en el historial.
- Buscar por número y por nombre de cliente.
- Reimprimir una factura guardada en tirilla de 80 mm.
- Confirmar que el documento de cliente conserva su diseño beige y que la tirilla administrativa no se presenta como NCF/e-CF.
- Confirmar que el botón de WhatsApp solo prepara el mensaje; el usuario debe pulsar Enviar.

## Criterios de salida

- Ningún caso de denegación puede devolver datos privados.
- Las dos cuentas administradoras deben compartir el historial del mismo tenant.
- No debe cambiarse el propietario de los registros comerciales existentes.
- Confirmar las rutas reales de Storage antes de aplicar políticas en staging.
- Respaldar staging y conservar evidencia de cada prueba.

## Limitaciones conocidas

- La secuencia identity puede dejar huecos si una transacción falla; no es una numeración fiscal ni una secuencia legal gapless.
- La facturación es un registro comercial interno, no genera NCF, e-CF ni reportes DGII.
- Los permisos de empleados sobre el payload monolítico `aj_business_data` siguen limitados; no se debe habilitar acceso general a ese JSON.
