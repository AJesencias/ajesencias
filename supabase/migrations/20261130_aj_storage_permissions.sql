-- AJ Esencias: Storage tenant membership and permission enforcement.
-- Keep product images publicly readable, but require an active AJ membership
-- with the appropriate permission for every write operation.
-- Object paths remain prefixed by auth.uid() for compatibility with existing uploads.

create or replace function public.aj_can_manage_storage_object(
  p_object_name text,
  p_permission text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $
  select
    auth.uid() is not null
    and coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
    and exists (
      select 1
      from public.aj_user_memberships actor
      join public.aj_user_memberships uploader
        on uploader.tenant_owner_id = actor.tenant_owner_id
       and uploader.is_active is true
       and uploader.user_id::text = (storage.foldername(p_object_name))[1]
      where actor.user_id = auth.uid()
        and actor.is_active is true
        and (
          (storage.foldername(p_object_name))[1] = actor.tenant_owner_id::text
          or uploader.user_id is not null
        )
        and (
          actor.role in ('master', 'admin')
          or (
            p_permission is not null
            and coalesce(actor.permissions ->> p_permission, 'false') = 'true'
          )
        )
    );
$;

revoke all on function public.aj_can_manage_storage_object(text, text) from public;
revoke all on function public.aj_can_manage_storage_object(text, text) from anon;
grant execute on function public.aj_can_manage_storage_object(text, text) to authenticated;

-- Remove every existing policy specifically scoped to this bucket. PostgreSQL
-- combines permissive policies with OR, so leaving an older broad policy would
-- defeat the permission checks below.
do $$
declare
  p record;
begin
  for p in
    select policyname
    from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and (
        coalesce(qual, '') ilike '%aj-product-images%'
        or coalesce(with_check, '') ilike '%aj-product-images%'
        or policyname in (
          'Public can view AJ product images',
          'Users upload own AJ product images',
          'Users update own AJ product images',
          'Users delete own AJ product images'
        )
      )
  loop
    execute format('drop policy if exists %I on storage.objects', p.policyname);
  end loop;
end $$;

create policy "AJ product images public read"
on storage.objects for select
using (bucket_id = 'aj-product-images');

create policy "AJ product images insert with permission"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'aj-product-images'
  and public.aj_can_manage_storage_object(name, 'products.manage')
);

create policy "AJ product images update with permission"
on storage.objects for update to authenticated
using (
  bucket_id = 'aj-product-images'
  and public.aj_can_manage_storage_object(name, 'products.manage')
)
with check (
  bucket_id = 'aj-product-images'
  and public.aj_can_manage_storage_object(name, 'products.manage')
);

create policy "AJ product images delete with permission"
on storage.objects for delete to authenticated
using (
  bucket_id = 'aj-product-images'
  and public.aj_can_manage_storage_object(name, 'products.manage')
);
