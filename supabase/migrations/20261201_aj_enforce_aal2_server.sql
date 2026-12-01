-- AJ Esencias: refuerzo de autorización servidor-side.
-- Esta migración requiere la migración tenant_permissions anterior.
-- No ejecutar en producción hasta validar en un proyecto Supabase de staging.

-- Toda autorización a datos privados requiere MFA verificado (AAL2).
-- El perfil de membresía puede seguir leyéndose antes de MFA para mostrar el reto.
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
    and coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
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

-- Storage: valida MFA y membresía activa antes de permitir operaciones.
-- La carpeta de cada usuario se mantiene por compatibilidad con las rutas actuales.
create or replace function public.aj_has_permission(p_permission text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    auth.uid() is not null
    and coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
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

-- Importante: este parche no cambia propietarios ni rutas de objetos.
-- Se debe probar que todas las cargas existentes usan auth.uid() como primer
-- segmento de la ruta antes de aplicar políticas Storage definitivas.
