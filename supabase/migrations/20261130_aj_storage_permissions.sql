-- AJ Esencias: Storage tenant membership and permission enforcement.
-- Keep product images publicly readable, but require an active AJ membership
-- with the appropriate permission for every write operation.
-- Object paths remain prefixed by auth.uid() for compatibility with existing uploads.

create or replace function public.aj_has_permission(p_permission text)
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
      where m.user_id = auth.uid()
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

revoke all on function public.aj_has_permission(text) from public;
revoke all on function public.aj_has_permission(text) from anon;
grant execute on function public.aj_has_permission(text) to authenticated;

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
  and (storage.foldername(name))[1] = auth.uid()::text
  and (
    public.aj_has_permission('products.manage')
    or public.aj_has_permission('offers.manage')
  )
);

create policy "AJ product images update with permission"
on storage.objects for update to authenticated
using (
  bucket_id = 'aj-product-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and (
    public.aj_has_permission('products.manage')
    or public.aj_has_permission('offers.manage')
  )
)
with check (
  bucket_id = 'aj-product-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and (
    public.aj_has_permission('products.manage')
    or public.aj_has_permission('offers.manage')
  )
);

create policy "AJ product images delete with permission"
on storage.objects for delete to authenticated
using (
  bucket_id = 'aj-product-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and (
    public.aj_has_permission('products.manage')
    or public.aj_has_permission('offers.manage')
  )
);
