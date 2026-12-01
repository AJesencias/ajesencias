-- AJ Esencias — auditoría PREVIA de esquema Supabase
-- SOLO LECTURA: contiene SELECT/CTE sobre catálogos del sistema.
-- Ejecutar primero en un proyecto STAGING. No crea, modifica ni elimina datos.

-- 1) Confirmar tablas y columnas requeridas por las migraciones.
select
  c.table_schema,
  c.table_name,
  c.column_name,
  c.data_type,
  c.is_nullable
from information_schema.columns c
where c.table_schema = 'public'
  and c.table_name in (
    'aj_user_memberships',
    'aj_business_data',
    'aj_business_backups',
    'aj_product_image_history',
    'aj_activity_log',
    'aj_products',
    'aj_sales',
    'aj_sale_payments',
    'aj_expenses',
    'aj_purchases',
    'aj_public_catalog',
    'aj_invoices',
    'aj_auth_login_attempts'
  )
order by c.table_name, c.ordinal_position;

-- 2) Confirmar las membresías y los dos administradores esperados.
-- Revisa tenant_owner_id, user_id, username, role e is_active.
select
  tenant_owner_id,
  user_id,
  username,
  role,
  is_active,
  created_by
from public.aj_user_memberships
order by tenant_owner_id, role, username;

-- 3) Detectar duplicados de username sin distinguir mayúsculas.
select lower(username) as normalized_username, count(*) as occurrences
from public.aj_user_memberships
where username is not null
group by lower(username)
having count(*) > 1;

-- 4) Confirmar índices, constraints y claves de membresía.
select
  schemaname,
  tablename,
  indexname,
  indexdef
from pg_indexes
where schemaname = 'public'
  and tablename in ('aj_user_memberships', 'aj_invoices', 'aj_auth_login_attempts')
order by tablename, indexname;

select
  conrelid::regclass as table_name,
  conname,
  contype,
  pg_get_constraintdef(oid) as definition
from pg_constraint
where conrelid in (
  to_regclass('public.aj_user_memberships'),
  to_regclass('public.aj_invoices'),
  to_regclass('public.aj_auth_login_attempts')
)
order by table_name::text, conname;

-- 5) Ver estado RLS/FORCE RLS en tablas privadas y nuevas.
select
  n.nspname as schema_name,
  c.relname as table_name,
  c.relrowsecurity as rls_enabled,
  c.relforcerowsecurity as force_rls
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname in (
    'aj_user_memberships',
    'aj_business_data',
    'aj_business_backups',
    'aj_product_image_history',
    'aj_activity_log',
    'aj_products',
    'aj_sales',
    'aj_sale_payments',
    'aj_expenses',
    'aj_purchases',
    'aj_public_catalog',
    'aj_invoices',
    'aj_auth_login_attempts'
  )
order by c.relname;

-- 6) Exportar las políticas actuales ANTES de cualquier migración RLS.
select
  schemaname,
  tablename,
  policyname,
  permissive,
  roles,
  cmd,
  qual,
  with_check
from pg_policies
where (schemaname = 'public' and tablename in (
    'aj_user_memberships',
    'aj_business_data',
    'aj_business_backups',
    'aj_product_image_history',
    'aj_activity_log',
    'aj_products',
    'aj_sales',
    'aj_sale_payments',
    'aj_expenses',
    'aj_purchases',
    'aj_public_catalog',
    'aj_invoices',
    'aj_auth_login_attempts'
  ))
  or (schemaname = 'storage' and tablename = 'objects')
order by schemaname, tablename, policyname;

-- 7) Comprobar existencia, tamaño y formato de rutas del bucket.
select
  bucket_id,
  count(*) as object_count,
  count(*) filter (where cardinality(storage.foldername(name)) = 0) as root_objects,
  count(distinct (storage.foldername(name))[1]) as distinct_first_segments
from storage.objects
where bucket_id = 'aj-product-images'
group by bucket_id;

-- Muestra limitada de prefijos, sin exponer nombres completos de archivos.
select
  (storage.foldername(name))[1] as first_path_segment,
  count(*) as object_count
from storage.objects
where bucket_id = 'aj-product-images'
group by (storage.foldername(name))[1]
order by object_count desc
limit 50;

-- 8) Verificar funciones esperadas y su definición instalada.
select
  n.nspname as schema_name,
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as arguments,
  pg_get_userbyid(p.proowner) as owner,
  p.prosecdef as security_definer,
  p.proconfig as function_settings
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'aj_can_access_tenant',
    'aj_get_my_membership',
    'aj_can_manage_storage_object',
    'aj_has_permission',
    'aj_auth_rate_limit',
    'aj_validate_invoice_amounts'
  )
order by p.proname, arguments;

-- 9) Verificar grants relevantes del limitador sin leer datos operativos.
select
  routine_schema,
  routine_name,
  grantee,
  privilege_type
from information_schema.routine_privileges
where routine_schema = 'public'
  and routine_name = 'aj_auth_rate_limit'
order by grantee, privilege_type;

-- 10) Confirmar el propietario/tenant de las tablas existentes sin contar filas privadas.
select
  'aj_business_data' as table_name,
  count(*) as rows,
  count(distinct owner_id) as distinct_owner_ids
from public.aj_business_data
union all
select 'aj_products', count(*), count(distinct owner_id) from public.aj_products
union all
select 'aj_sales', count(*), count(distinct owner_id) from public.aj_sales
union all
select 'aj_expenses', count(*), count(distinct owner_id) from public.aj_expenses
union all
select 'aj_purchases', count(*), count(distinct owner_id) from public.aj_purchases;
