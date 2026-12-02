-- AJ Esencias: limpieza de políticas antiguas de Storage y MFA obligatorio.
-- Ejecutar después de 20261129_aj_admin_allowlist_aal2_hardening.sql.
-- No modifica ni elimina productos, ventas, imágenes ni otros datos comerciales.

create or replace function public.aj_is_authorized_admin()
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
  select lower(coalesce(auth.jwt() ->> 'email', '')) = any (array[
    'ambardilone06@gmail.com',
    'mejiajeremy2820@gmail.com'
  ]::text[]);
$$;

revoke all on function public.aj_is_authorized_admin() from public;
grant execute on function public.aj_is_authorized_admin() to authenticated;

-- Reaplicar una política única con propiedad, allowlist y JWT AAL2
-- en todas las tablas privadas que existan en este proyecto.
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

      for p in
        select policyname
        from pg_policies
        where schemaname = 'public' and tablename = t
      loop
        execute format('drop policy if exists %I on public.%I', p.policyname, t);
      end loop;

      execute format(
        'create policy %I on public.%I for all to authenticated using (owner_id = auth.uid() and public.aj_is_authorized_admin() and (auth.jwt() ->> ''aal'') = ''aal2'') with check (owner_id = auth.uid() and public.aj_is_authorized_admin() and (auth.jwt() ->> ''aal'') = ''aal2'')',
        'AJ authorized admin AAL2 only', t
      );

      execute format('revoke all on table public.%I from anon', t);
      execute format('grant select, insert, update, delete on table public.%I to authenticated', t);
    end if;
  end loop;
end $$;

-- Mantener el catálogo público de solo lectura para productos activos.
alter table if exists public.aj_public_catalog enable row level security;
drop policy if exists "AJ public catalog read active" on public.aj_public_catalog;
create policy "AJ public catalog read active"
  on public.aj_public_catalog for select to anon, authenticated
  using (is_active = true);

drop policy if exists "AJ authorized admin manage public catalog" on public.aj_public_catalog;
create policy "AJ authorized admin manage public catalog"
  on public.aj_public_catalog for all to authenticated
  using (
    owner_id = auth.uid()
    and public.aj_is_authorized_admin()
    and (auth.jwt() ->> 'aal') = 'aal2'
  )
  with check (
    owner_id = auth.uid()
    and public.aj_is_authorized_admin()
    and (auth.jwt() ->> 'aal') = 'aal2'
  );

revoke all on table public.aj_public_catalog from anon, authenticated;
grant select (product_id, category, name, price, image_url, is_active)
  on public.aj_public_catalog to anon;
grant select, insert, update, delete
  on public.aj_public_catalog to authenticated;

-- Retirar expresamente las políticas de escritura antiguas del archivo
-- storage-setup.sql, que permitían escribir sin allowlist ni AAL2.
drop policy if exists "Users upload own AJ product images" on storage.objects;
drop policy if exists "Users update own AJ product images" on storage.objects;
drop policy if exists "Users delete own AJ product images" on storage.objects;

-- Retirar también las versiones previas de las políticas AJ y recrearlas
-- con MFA obligatorio. La lectura pública de fotos de productos se conserva.
drop policy if exists "AJ users upload their own product images" on storage.objects;
drop policy if exists "AJ users update their own product images" on storage.objects;
drop policy if exists "AJ users delete their own product images" on storage.objects;

create policy "AJ users upload their own product images"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'aj-product-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.aj_is_authorized_admin()
  and (auth.jwt() ->> 'aal') = 'aal2'
);

create policy "AJ users update their own product images"
on storage.objects for update to authenticated
using (
  bucket_id = 'aj-product-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.aj_is_authorized_admin()
  and (auth.jwt() ->> 'aal') = 'aal2'
)
with check (
  bucket_id = 'aj-product-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.aj_is_authorized_admin()
  and (auth.jwt() ->> 'aal') = 'aal2'
);

create policy "AJ users delete their own product images"
on storage.objects for delete to authenticated
using (
  bucket_id = 'aj-product-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.aj_is_authorized_admin()
  and (auth.jwt() ->> 'aal') = 'aal2'
);

-- IMPORTANTE:
-- Las políticas PERMISSIVE de storage.objects se combinan con OR.
-- Revisar el resultado de security_audit_read_only.sql y eliminar cualquier
-- otra política de INSERT/UPDATE/DELETE que conceda acceso a este bucket
-- sin comprobar allowlist + AAL2. No se eliminan políticas de otros buckets.
