# AJ Esencias — revisión de seguridad multiusuario

Fecha: 2026-12-01

## Cambios de endurecimiento incluidos en esta rama

1. La acción `invite-user` exige un `tenant_owner_id` explícito y comprueba que el usuario que invita tenga una membresía activa dentro de ese tenant.
2. El panel administrativo envía el tenant activo al invitar usuarios.
3. Las escrituras de objetos del bucket `aj-product-images` requieren AAL2, permiso de productos/ofertas o rol administrador, y que la ruta pertenezca a un usuario activo del mismo tenant.
4. La lectura pública del bucket se conserva como estaba configurada.

## Bloqueadores que siguen abiertos

- El limitador persistente ya está implementado mediante RPC atómico y aplica límites por combinación de IP/identificador y por identificador. Aún debe probarse bajo concurrencia en staging.
- La tabla `aj_user_memberships`, sus restricciones reales y la relación entre `tenant_owner_id`, `user_id` y rutas históricas de Storage deben verificarse contra el esquema real de staging.
- La migración de Storage debe probarse con los nombres de objetos existentes antes de aplicarse; una ruta antigua que no corresponda a un usuario activo del tenant puede impedir reemplazar o borrar imágenes.
- La migración RLS de la rama base elimina políticas previas en nueve tablas. Se requiere exportar/revisar las políticas actuales y probar los permisos de SELECT/INSERT/UPDATE/DELETE por rol.
- El payload de `aj_business_data` sigue siendo monolítico. Los empleados deben continuar sin acceso hasta separar módulos y datos.
- No hay evidencia de pruebas automatizadas ni de integración ejecutadas para estos cambios. El rate limit, SQL y Storage siguen pendientes de validación en staging.
- La facturación del PR #4 requiere aplicar primero la cadena de migraciones en staging y probar numeración, importes, aislamiento por tenant e impresión.

## Auditoría previa disponible

- `docs/AJ_SUPABASE_READ_ONLY_AUDIT.sql` contiene consultas exclusivamente de lectura para inspeccionar columnas, membresías, índices, constraints, RLS, políticas actuales, rutas del bucket, funciones y grants. Ejecutar primero en staging y conservar los resultados.
- Esta auditoría no se ha ejecutado porque no hay una conexión autorizada a la instancia Supabase desde esta sesión.

## Orden de validación recomendado

1. Crear/usar un proyecto Supabase de staging separado de producción.
2. Tomar respaldo y exportar esquema, políticas RLS, grants y nombres de objetos Storage.
3. Aplicar migraciones en orden dentro de staging.
4. Probar master, admin, employee con permiso, employee sin permiso, usuario inactivo y usuario de otro tenant.
5. Probar rutas Storage existentes y nuevas con ambas cuentas administradoras.
6. Probar invitaciones y evitar duplicados de username/correo.
7. Probar la facturación del PR #4.
8. No desplegar a producción hasta que todas las pruebas pasen y se confirme un respaldo recuperable.

## Estado

Esta rama solo modifica GitHub. No se ejecutó SQL, no se desplegó ninguna Edge Function, no se modificó Storage y no se tocaron datos de producción.
