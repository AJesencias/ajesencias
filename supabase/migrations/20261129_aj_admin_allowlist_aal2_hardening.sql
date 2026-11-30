-- AJ Esencias: lista unificada de administradores y MFA obligatorio en RLS.
-- Ejecutar DESPUÉS de las migraciones previas y cuando ambos administradores
-- hayan registrado su factor MFA. No modifica ni elimina datos comerciales.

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

do $$
declare
  t text;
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
      execute format('drop policy if exists %I on public.%I', 'AJ authorized admin only', t);
      execute format(
        'create policy %I on public.%I for all to authenticated using (owner_id = auth.uid() and public.aj_is_authorized_admin() and (auth.jwt() ->> ''aal'') = ''aal2'') with check (owner_id = auth.uid() and public.aj_is_authorized_admin() and (auth.jwt() ->> ''aal'') = ''aal2'')',
        'AJ authorized admin only', t
      );
      execute format('revoke all on table public.%I from anon', t);
      execute format('grant select, insert, update, delete on table public.%I to authenticated', t);
    end if;
  end loop;
end $$;

-- Mantener lectura pública únicamente de las filas activas del catálogo.
do $$
begin
  if to_regclass('public.aj_public_catalog') is not null then
    alter table public.aj_public_catalog enable row level security;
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
  end if;
end $$;

-- Escritura de imágenes limitada a administradores con sesión MFA AAL2.
drop policy if exists "AJ users upload their own product images" on storage.objects;
create policy "AJ users upload their own product images"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'aj-product-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.aj_is_authorized_admin()
  and (auth.jwt() ->> 'aal') = 'aal2'
);

drop policy if exists "AJ users update their own product images" on storage.objects;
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

drop policy if exists "AJ users delete their own product images" on storage.objects;
create policy "AJ users delete their own product images"
on storage.objects for delete to authenticated
using (
  bucket_id = 'aj-product-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.aj_is_authorized_admin()
  and (auth.jwt() ->> 'aal') = 'aal2'
);

-- Importante: revisar cualquier otra política permisiva en storage.objects.
-- Las políticas PERMISSIVE se combinan con OR; una política adicional amplia
-- podría conceder acceso aunque estas políticas exijan AAL2.
