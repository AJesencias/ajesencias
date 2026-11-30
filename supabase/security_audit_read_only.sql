-- AJ Esencias: consultas de auditoría READ-ONLY.
-- Ejecutar en Supabase SQL Editor. Estas consultas NO cambian datos ni políticas.

-- 1) Tablas del esquema public y estado RLS.
select
  n.nspname as schema_name,
  c.relname as table_name,
  c.relrowsecurity as rls_enabled,
  c.relforcerowsecurity as rls_forced
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind = 'r'
order by c.relname;

-- 2) Políticas de todas las tablas privadas y del catálogo.
select schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
from pg_policies
where schemaname = 'public'
  and tablename in (
    'aj_business_data','aj_business_backups','aj_product_image_history',
    'aj_activity_log','aj_products','aj_sales','aj_sale_payments',
    'aj_expenses','aj_purchases','aj_public_catalog'
  )
order by tablename, policyname;

-- 3) Políticas de Storage. Revisar especialmente políticas PERMISSIVE
-- que permitan INSERT, UPDATE o DELETE sobre aj-product-images.
select policyname, permissive, roles, cmd, qual, with_check
from pg_policies
where schemaname = 'storage'
  and tablename = 'objects'
order by policyname;

-- 4) Privilegios directos de anon sobre tablas públicas.
select table_schema, table_name, privilege_type
from information_schema.table_privileges
where grantee = 'anon'
  and table_schema = 'public'
order by table_name, privilege_type;

-- 5) Verificar existencia de las tablas privadas y de la función de allowlist.
select
  t.table_name,
  (to_regclass('public.' || t.table_name) is not null) as exists
from (values
  ('aj_business_data'),('aj_business_backups'),('aj_product_image_history'),
  ('aj_activity_log'),('aj_products'),('aj_sales'),('aj_sale_payments'),
  ('aj_expenses'),('aj_purchases'),('aj_public_catalog')
) as t(table_name);

select
  to_regprocedure('public.aj_is_authorized_admin()') is not null
  as admin_function_exists;

-- 6) Tablas incluidas en la publicación Realtime (si se usa).
select schemaname, tablename
from pg_publication_tables
where pubname = 'supabase_realtime'
order by schemaname, tablename;
