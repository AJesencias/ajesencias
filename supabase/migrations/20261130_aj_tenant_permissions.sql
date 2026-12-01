-- AJ Esencias: autorización multiusuario por empresa y permisos granulares.
-- Rama de preparación: NO ejecutar en producción hasta completar pruebas de integración.
-- Conserva owner_id existente (Ámbar) y no mueve ni elimina registros.
--
-- Roles:
--   master/admin: acceso total al tenant asignado.
--   employee: solo permisos explícitos en aj_user_memberships.permissions.
--
-- La tabla aj_user_memberships debe existir con:
-- tenant_owner_id, user_id, role, permissions (jsonb), is_active.
-- La función es SECURITY DEFINER únicamente para consultar la tabla de membresías,
-- cuya RLS/FORCE RLS actualmente impide lectura directa a authenticated.

-- Identificador de inicio de sesión. La restricción evita duplicados entre tenants
-- porque el login resuelve el username sin exponer correos en una API pública.
alter table public.aj_user_memberships
  add column if not exists username text;

create unique index if not exists aj_user_memberships_username_lower_uidx
  on public.aj_user_memberships (lower(username))
  where username is not null;

update public.aj_user_memberships
set username = case
  when user_id = 'f4e575df-5ad9-4651-b3b9-a3691b0fadcc'::uuid then 'ajjeremy'
  when user_id = 'bb8a9930-f084-4f17-beaf-960304b82e2a'::uuid then 'ajambar'
  else username
end
where user_id in (
  'f4e575df-5ad9-4651-b3b9-a3691b0fadcc'::uuid,
  'bb8a9930-f084-4f17-beaf-960304b82e2a'::uuid
);

create or replace function public.aj_can_access_tenant(
  p_tenant_owner_id uuid,
  p_permission text default null
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    auth.uid() is not null
    and exists (
      select 1
      from public.aj_user_memberships m
      where m.tenant_owner_id = p_tenant_owner_id
        and m.user_id = auth.uid()
        and m.is_active is true
        and (
          m.role in ('master', 'admin')
          or (
            p_permission is not null
            and coalesce(m.permissions ->> p_permission, 'false') = 'true'
          )
        )
    );
$$;

revoke all on function public.aj_can_access_tenant(uuid, text) from public;
revoke all on function public.aj_can_access_tenant(uuid, text) from anon;
grant execute on function public.aj_can_access_tenant(uuid, text) to authenticated;

-- Elimina políticas antiguas en tablas privadas para evitar que políticas
-- PERMISSIVE previas se combinen con OR y amplíen el acceso.
do $$
declare
  t text;
  p record;
  private_tables text[] := array[
    'aj_business_data',
    'aj_business_backups',
    'aj_product_image_history',
    'aj_activity_log',
    'aj_products',
    'aj_sales',
    'aj_sale_payments',
    'aj_expenses',
    'aj_purchases'
  ];
begin
  foreach t in array private_tables loop
    if to_regclass('public.' || t) is not null then
      execute format('alter table public.%I enable row level security', t);
      execute format('alter table public.%I force row level security', t);

      for p in
        select policyname
        from pg_policies
        where schemaname = 'public' and tablename = t
      loop
        execute format('drop policy if exists %I on public.%I', p.policyname, t);
      end loop;

      execute format('revoke all on table public.%I from anon', t);
      execute format('grant select, insert, update, delete on table public.%I to authenticated', t);
    end if;
  end loop;
end $$;

-- Datos operativos consolidados: el HTML actual sincroniza un único payload.
-- Hasta separar ese payload por módulos, solo master/admin pueden acceder.
drop policy if exists "AJ tenant data master admin" on public.aj_business_data;
create policy "AJ tenant data master admin"
on public.aj_business_data for all to authenticated
using (public.aj_can_access_tenant(owner_id, 'system.admin_full'))
with check (public.aj_can_access_tenant(owner_id, 'system.admin_full'));

-- Respaldos: solo usuarios con permiso de respaldo (o master/admin).
drop policy if exists "AJ tenant backups permission" on public.aj_business_backups;
create policy "AJ tenant backups permission"
on public.aj_business_backups for all to authenticated
using (public.aj_can_access_tenant(owner_id, 'backups.manage'))
with check (public.aj_can_access_tenant(owner_id, 'backups.manage'));

-- Historial de fotografías y cambios de productos.
drop policy if exists "AJ tenant product image history permission" on public.aj_product_image_history;
create policy "AJ tenant product image history permission"
on public.aj_product_image_history for all to authenticated
using (public.aj_can_access_tenant(owner_id, 'products.manage'))
with check (public.aj_can_access_tenant(owner_id, 'products.manage'));

-- Registro de actividad: consulta explícita; inserción para miembros activos
-- que tengan acceso a la operación. La edición/eliminación queda reservada
-- a master/admin para preservar la trazabilidad.
drop policy if exists "AJ tenant activity read" on public.aj_activity_log;
create policy "AJ tenant activity read"
on public.aj_activity_log for select to authenticated
using (public.aj_can_access_tenant(owner_id, 'activity.view'));

drop policy if exists "AJ tenant activity insert" on public.aj_activity_log;
create policy "AJ tenant activity insert"
on public.aj_activity_log for insert to authenticated
with check (
  public.aj_can_access_tenant(owner_id, 'activity.view')
  or public.aj_can_access_tenant(owner_id, 'sales.create')
  or public.aj_can_access_tenant(owner_id, 'expenses.manage')
  or public.aj_can_access_tenant(owner_id, 'purchases.register')
);

drop policy if exists "AJ tenant activity master admin manage" on public.aj_activity_log;
create policy "AJ tenant activity master admin manage"
on public.aj_activity_log for update to authenticated
using (public.aj_can_access_tenant(owner_id, 'system.admin_full'))
with check (public.aj_can_access_tenant(owner_id, 'system.admin_full'));

drop policy if exists "AJ tenant activity master admin delete" on public.aj_activity_log;
create policy "AJ tenant activity master admin delete"
on public.aj_activity_log for delete to authenticated
using (public.aj_can_access_tenant(owner_id, 'system.admin_full'));

-- Productos e inventario.
drop policy if exists "AJ tenant products read" on public.aj_products;
create policy "AJ tenant products read"
on public.aj_products for select to authenticated
using (
  public.aj_can_access_tenant(owner_id, 'inventory.view')
  or public.aj_can_access_tenant(owner_id, 'products.manage')
);

drop policy if exists "AJ tenant products insert" on public.aj_products;
create policy "AJ tenant products insert"
on public.aj_products for insert to authenticated
with check (public.aj_can_access_tenant(owner_id, 'products.manage'));

drop policy if exists "AJ tenant products update" on public.aj_products;
create policy "AJ tenant products update"
on public.aj_products for update to authenticated
using (public.aj_can_access_tenant(owner_id, 'products.manage'))
with check (public.aj_can_access_tenant(owner_id, 'products.manage'));

drop policy if exists "AJ tenant products delete" on public.aj_products;
create policy "AJ tenant products delete"
on public.aj_products for delete to authenticated
using (public.aj_can_access_tenant(owner_id, 'products.delete'));

-- Ventas.
drop policy if exists "AJ tenant sales read" on public.aj_sales;
create policy "AJ tenant sales read"
on public.aj_sales for select to authenticated
using (public.aj_can_access_tenant(owner_id, 'sales.view'));

drop policy if exists "AJ tenant sales insert" on public.aj_sales;
create policy "AJ tenant sales insert"
on public.aj_sales for insert to authenticated
with check (public.aj_can_access_tenant(owner_id, 'sales.create'));

drop policy if exists "AJ tenant sales update" on public.aj_sales;
create policy "AJ tenant sales update"
on public.aj_sales for update to authenticated
using (public.aj_can_access_tenant(owner_id, 'sales.edit'))
with check (public.aj_can_access_tenant(owner_id, 'sales.edit'));

drop policy if exists "AJ tenant sales delete" on public.aj_sales;
create policy "AJ tenant sales delete"
on public.aj_sales for delete to authenticated
using (public.aj_can_access_tenant(owner_id, 'sales.edit'));

-- Abonos y cuentas por cobrar.
drop policy if exists "AJ tenant payments read" on public.aj_sale_payments;
create policy "AJ tenant payments read"
on public.aj_sale_payments for select to authenticated
using (
  public.aj_can_access_tenant(owner_id, 'receivables.view')
  or public.aj_can_access_tenant(owner_id, 'sales.view')
);

drop policy if exists "AJ tenant payments insert" on public.aj_sale_payments;
create policy "AJ tenant payments insert"
on public.aj_sale_payments for insert to authenticated
with check (public.aj_can_access_tenant(owner_id, 'receivables.manage'));

drop policy if exists "AJ tenant payments update" on public.aj_sale_payments;
create policy "AJ tenant payments update"
on public.aj_sale_payments for update to authenticated
using (public.aj_can_access_tenant(owner_id, 'receivables.manage'))
with check (public.aj_can_access_tenant(owner_id, 'receivables.manage'));

drop policy if exists "AJ tenant payments delete" on public.aj_sale_payments;
create policy "AJ tenant payments delete"
on public.aj_sale_payments for delete to authenticated
using (public.aj_can_access_tenant(owner_id, 'receivables.manage'));

-- Gastos.
drop policy if exists "AJ tenant expenses read" on public.aj_expenses;
create policy "AJ tenant expenses read"
on public.aj_expenses for select to authenticated
using (public.aj_can_access_tenant(owner_id, 'expenses.view'));

drop policy if exists "AJ tenant expenses insert" on public.aj_expenses;
create policy "AJ tenant expenses insert"
on public.aj_expenses for insert to authenticated
with check (public.aj_can_access_tenant(owner_id, 'expenses.manage'));

drop policy if exists "AJ tenant expenses update" on public.aj_expenses;
create policy "AJ tenant expenses update"
on public.aj_expenses for update to authenticated
using (public.aj_can_access_tenant(owner_id, 'expenses.manage'))
with check (public.aj_can_access_tenant(owner_id, 'expenses.manage'));

drop policy if exists "AJ tenant expenses delete" on public.aj_expenses;
create policy "AJ tenant expenses delete"
on public.aj_expenses for delete to authenticated
using (public.aj_can_access_tenant(owner_id, 'expenses.manage'));

-- Compras y entradas de mercancía.
drop policy if exists "AJ tenant purchases read" on public.aj_purchases;
create policy "AJ tenant purchases read"
on public.aj_purchases for select to authenticated
using (public.aj_can_access_tenant(owner_id, 'purchases.register'));

drop policy if exists "AJ tenant purchases insert" on public.aj_purchases;
create policy "AJ tenant purchases insert"
on public.aj_purchases for insert to authenticated
with check (public.aj_can_access_tenant(owner_id, 'purchases.register'));

drop policy if exists "AJ tenant purchases update" on public.aj_purchases;
create policy "AJ tenant purchases update"
on public.aj_purchases for update to authenticated
using (public.aj_can_access_tenant(owner_id, 'purchases.register'))
with check (public.aj_can_access_tenant(owner_id, 'purchases.register'));

drop policy if exists "AJ tenant purchases delete" on public.aj_purchases;
create policy "AJ tenant purchases delete"
on public.aj_purchases for delete to authenticated
using (public.aj_can_access_tenant(owner_id, 'purchases.register'));



-- Perfil mínimo que el frontend puede consultar después de autenticarse.
-- Solo devuelve la membresía del propio usuario; nunca permite listar empleados.
create or replace function public.aj_get_my_membership()
returns table (
  tenant_owner_id uuid,
  username text,
  role text,
  permissions jsonb,
  is_active boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select m.tenant_owner_id, m.username, m.role, m.permissions, m.is_active
  from public.aj_user_memberships m
  where m.user_id = auth.uid()
    and m.is_active is true
  order by (m.role = 'master') desc, (m.role = 'admin') desc
  limit 1;
$$;

revoke all on function public.aj_get_my_membership() from public;
revoke all on function public.aj_get_my_membership() from anon;
grant execute on function public.aj_get_my_membership() to authenticated;

-- Permisos que Ámbar puede delegar a empleados. Su rol admin mantiene
-- administración operativa; la creación de otros administradores queda reservada
-- al master en la Edge Function.
update public.aj_user_memberships
set permissions = '{
  "dashboard.view": true,
  "catalog.view": true,
  "offers.manage": true,
  "sales.view": true,
  "sales.create": true,
  "sales.edit": true,
  "clients.manage": true,
  "receivables.view": true,
  "receivables.manage": true,
  "inventory.view": true,
  "products.manage": true,
  "products.delete": true,
  "purchases.register": true,
  "suppliers.manage": true,
  "expenses.view": true,
  "expenses.manage": true,
  "costs.view": true,
  "reports.financial": true,
  "cashflow.view": true,
  "employees.view": true,
  "payroll.view": true,
  "payroll.manage": true,
  "backups.manage": true,
  "activity.view": true,
  "settings.manage": true
}'::jsonb
where tenant_owner_id = 'bb8a9930-f084-4f17-beaf-960304b82e2a'::uuid
  and user_id = 'bb8a9930-f084-4f17-beaf-960304b82e2a'::uuid
  and role = 'admin';

-- Permisos expresamente seleccionados para Jeremy (rol master).
-- Se conservan ambos UUID y el tenant de Ámbar; no se reasignan registros.
update public.aj_user_memberships
set permissions = '{
  "dashboard.view": true,
  "catalog.view": true,
  "offers.manage": true,
  "sales.view": true,
  "sales.create": true,
  "sales.edit": true,
  "clients.manage": true,
  "receivables.view": true,
  "inventory.view": true,
  "products.manage": true,
  "products.delete": true,
  "purchases.register": true,
  "suppliers.manage": true,
  "expenses.view": true,
  "expenses.manage": true,
  "costs.view": true,
  "reports.financial": true,
  "cashflow.view": true,
  "employees.view": true,
  "payroll.view": true,
  "payroll.manage": true,
  "backups.manage": true,
  "activity.view": true,
  "users.manage": true,
  "permissions.assign": true,
  "settings.manage": true,
  "system.admin_full": true
}'::jsonb
where tenant_owner_id = 'bb8a9930-f084-4f17-beaf-960304b82e2a'::uuid
  and user_id = 'f4e575df-5ad9-4651-b3b9-a3691b0fadcc'::uuid
  and role = 'master';

-- Catálogo público: mantener lectura pública, permitir publicación al tenant
-- mediante los mismos permisos de productos/ofertas.
drop policy if exists "AJ authorized admin manage public catalog" on public.aj_public_catalog;
create policy "AJ tenant manage public catalog"
on public.aj_public_catalog for all to authenticated
using (
  public.aj_can_access_tenant(owner_id, 'products.manage')
  or public.aj_can_access_tenant(owner_id, 'offers.manage')
)
with check (
  public.aj_can_access_tenant(owner_id, 'products.manage')
  or public.aj_can_access_tenant(owner_id, 'offers.manage')
);

-- NOTA IMPORTANTE:
-- El panel actual sincroniza inventario, ventas, clientes, nómina, gastos y
-- configuración mediante aj_business_data (payload JSON consolidado). Por eso
-- los empleados quedan bloqueados de ese payload hasta que el frontend migre
-- cada módulo a tablas/operaciones con permisos granulares.
-- No habilitar acceso de empleados a aj_business_data para simular permisos:
-- eso expondría módulos completos que no hayan sido autorizados.
