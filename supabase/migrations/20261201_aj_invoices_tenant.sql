-- AJ Esencias: facturación interna vinculada al tenant, no al usuario.
-- Requiere 20261130_aj_tenant_permissions.sql y 20261201_aj_enforce_aal2_server.sql.
-- No genera NCF/e-CF ni sustituye comprobantes fiscales.

create table if not exists public.aj_invoices (
  id uuid primary key default gen_random_uuid(),
  tenant_owner_id uuid not null,
  created_by uuid not null references auth.users(id) on delete restrict,
  invoice_number bigint generated always as identity,
  document_type text not null default 'internal_invoice'
    check (document_type = 'internal_invoice'),
  issue_date timestamptz not null default now(),
  customer_name text not null check (length(btrim(customer_name)) between 1 and 160),
  customer_phone text,
  delivery_location text,
  items jsonb not null check (
    jsonb_typeof(items) = 'array'
    and jsonb_array_length(items) > 0
  ),
  subtotal numeric(12,2) not null check (subtotal >= 0),
  addon_amount numeric(12,2) not null default 0 check (addon_amount >= 0),
  total numeric(12,2) not null check (total >= 0),
  amount_paid numeric(12,2) not null default 0
    check (amount_paid >= 0 and amount_paid <= total),
  balance_due numeric(12,2) not null check (balance_due >= 0),
  personal_message text,
  created_at timestamptz not null default now(),
  constraint aj_invoices_tenant_number_unique unique(tenant_owner_id, invoice_number),
  constraint aj_invoices_amounts_consistent check (balance_due = total - amount_paid)
);

create index if not exists aj_invoices_tenant_date_idx
  on public.aj_invoices(tenant_owner_id, issue_date desc);
create index if not exists aj_invoices_tenant_number_idx
  on public.aj_invoices(tenant_owner_id, invoice_number desc);

alter table public.aj_invoices enable row level security;
alter table public.aj_invoices force row level security;

drop policy if exists "AJ authorized admins read invoices" on public.aj_invoices;
drop policy if exists "AJ authorized admins create invoices" on public.aj_invoices;
drop policy if exists "AJ tenant read invoices" on public.aj_invoices;
drop policy if exists "AJ tenant create invoices" on public.aj_invoices;

create policy "AJ tenant read invoices"
on public.aj_invoices for select to authenticated
using (public.aj_can_access_tenant(tenant_owner_id, 'invoices.view'));

create policy "AJ tenant create invoices"
on public.aj_invoices for insert to authenticated
with check (
  created_by = auth.uid()
  and public.aj_can_access_tenant(tenant_owner_id, 'invoices.create')
);

revoke all on public.aj_invoices from anon;
revoke all on public.aj_invoices from authenticated;
grant select, insert on public.aj_invoices to authenticated;

-- Sin políticas UPDATE/DELETE: el historial emitido permanece inmutable.
