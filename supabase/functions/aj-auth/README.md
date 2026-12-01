# AJ Esencias — despliegue de autenticación multiusuario (preparación)

Esta rama **no está desplegada en producción**. No ejecutar la migración ni publicar la Edge Function hasta completar la integración del frontend y las pruebas descritas aquí.

## Archivos incluidos

- `supabase/migrations/20261130_aj_tenant_permissions.sql`: políticas RLS por tenant y permisos.
- `supabase/migrations/20261130_aj_storage_permissions.sql`: permisos tenant-aware de carga, modificación y eliminación de imágenes.
- `supabase/migrations/20261201_aj_auth_rate_limit.sql`: limitador persistente y atómico de intentos de acceso.
- `supabase/functions/aj-auth/index.ts`: acciones `login` (correo o username) e `invite-user`.
- `supabase/config.toml`: desactiva la verificación JWT automática solo para `aj-auth`; la acción de invitación valida manualmente el Bearer token con Auth Admin.

## Dependencias previas

1. La tabla `public.aj_user_memberships` ya debe existir y tener `username`, `role`, `permissions`, `is_active`, `tenant_owner_id`, `user_id`, `created_by`.
2. Las membresías de Jeremy (`master`) y Ámbar (`admin`) deben estar registradas.
3. Los nombres de usuario deben ser únicos y normalizados en minúsculas.
4. Confirmar un respaldo reciente de la base de datos.

## Secretos de Edge Function

En Supabase Dashboard → Edge Functions → Secrets, configurar:
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY` (solo secreto del servidor; nunca incluirlo en HTML/JS)
- `AJ_ALLOWED_ORIGINS` (lista separada por comas con los dominios reales de AJ Esencias)

No guardar secretos en GitHub ni en el frontend.

## Despliegue manual (solo después de aprobar la integración)

```bash
supabase link --project-ref egkqaymaqednmweaqbaz
supabase functions deploy aj-auth
supabase db push
```

El orden de despliegue debe coordinarse con el cambio del frontend. La migración modifica las políticas RLS de las tablas privadas; desplegarla antes de que la aplicación use la membresía/tenant puede bloquear la sincronización actual.

## Contratos HTTP

### Login

`POST /functions/v1/aj-auth`

```json
{
  "action": "login",
  "identifier": "AJjeremy o correo@dominio.com",
  "password": "contraseña"
}
```

Respuesta exitosa: `{ "session": { ... }, "user": { "id": "...", "email": "..." } }`.
El cliente debe ejecutar `supabase.auth.setSession(session)` y luego el flujo MFA AAL2 existente.

### Invitar usuario

`POST /functions/v1/aj-auth`

Header: `Authorization: Bearer <access_token>`

```json
{
  "action": "invite-user",
  "email": "empleado@dominio.com",
  "username": "empleado01",
  "role": "employee",
  "permissions": { "sales.view": true }
}
```

El usuario recibe una invitación por correo. La Edge Function valida la sesión, la membresía activa y la jerarquía de roles. Solo el master puede invitar otro admin; admin solo puede invitar empleados.

## Endurecimiento adicional en rama de revisión

- Las invitaciones ahora exigen `tenant_owner_id` explícito y verifican la membresía activa del invitador dentro de ese tenant; no seleccionan una membresía arbitraria.
- El login usa un contador persistente/atómico en PostgreSQL; solo se almacenan hashes SHA-256 de IP + identificador y el RPC es ejecutable por `service_role`.
- El frontend envía el tenant activo al solicitar una invitación.
- Las escrituras de Storage pasan por una función tenant-aware, requieren AAL2 y permiten rutas de carga pertenecientes a miembros activos del mismo tenant. Se conserva el permiso `offers.manage` además de `products.manage`.
- Estos cambios aún requieren pruebas SQL y de integración en staging; no se han desplegado.

## Avances en la rama

- [x] Formulario de inicio por usuario/correo y contraseña.
- [x] Consulta de membresía propia y tenant al iniciar/restaurar sesión.
- [x] Sincronización del payload consolidado bajo el `tenant_owner_id`.
- [x] Panel inicial para invitar usuarios y asignar permisos.
- [x] Corrección de delimitadores SQL de la función de membresía.

## Bloqueadores antes de producción

- [x] Integrar el formulario de inicio de sesión de `admin.html` para correo/username y contraseña.
- [x] Sustituir la allowlist estática del frontend por la membresía obtenida tras autenticación.
- Cambiar lecturas, escrituras y Realtime de `aj_business_data` para usar `tenant_owner_id`, no `auth.uid()`.
- Mantener `aj_business_data` restringida a master/admin mientras el payload sea un JSON único; no habilitarla a empleados, porque contiene varios módulos.
- Refactorizar el payload monolítico por módulos antes de ofrecer permisos granulares reales a empleados. El panel de invitación deja claro que los empleados no tendrán acceso operativo al payload consolidado hasta completar esa separación.
- Integrar y validar la visibilidad de acciones según rol/permisos; la seguridad real debe seguir en RLS.
- Añadir pruebas automatizadas: miembro inactivo, usuario externo, employee sin permiso, employee con permiso, admin, master, tenant manipulado, catálogo público y acceso a Storage.
- Probar el limitador persistente con intentos concurrentes, bloqueo al superar el umbral y reinicio tras ventana/correcto acceso.
- Verificar la política Storage corregida en staging con rutas históricas reales de imágenes antes de producción.
- Confirmar que el flujo MFA exige AAL2 antes de cargar datos privados.
- [x] Preparar una migración de Storage que elimina políticas previas específicas del bucket y exige membresía activa con `products.manage` u `offers.manage` para escribir; las imágenes siguen siendo públicas para lectura.
- Aplicar y probar la migración de Storage en staging antes de producción; comprobar que usuarios sin permiso no puedan subir, reemplazar ni borrar imágenes.

## Advertencia

La migración preparada habilita acceso multiusuario en tablas operativas, pero el frontend actual todavía está construido alrededor de una lista de dos correos y un payload consolidado. **No está lista para producción hasta completar esos cambios y pruebas.**
