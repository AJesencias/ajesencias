-- AJ Esencias: facturación comercial interna.
-- No genera NCF, e-CF ni comprobantes fiscales.
-- Las facturas emitidas se conservan como snapshots inmutables.

create table if not exists public.aj_invoices (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete restrict,
  invoice_number bigint generated always as identity,
  document_type text not null default 'internal_invoice'
    check (document_type = 'internal_invoice'),
  issue_date timestamptz not null default now(),
  customer_name text not null,
  customer_phone text,
  delivery_location text,
  items jsonb not null
    check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) > 0),
  subtotal numeric(12,2) not null check (subtotal >= 0),
  addon_amount numeric(12,2) not null default 0 check (addon_amount >= 0),
  total numeric(12,2) not null check (total >= 0),
  amount_paid numeric(12,2) not null default 0
    check (amount_paid >= 0 and amount_paid <= total),
  balance_due numeric(12,2) not null check (balance_due >= 0),
  personal_message text,
  created_at timestamptz not null default now(),
  constraint aj_invoices_owner_number_unique unique(owner_id, invoice_number),
  constraint aj_invoices_amounts_consistent check (balance_due = total - amount_paid)
);

create index if not exists aj_invoices_owner_date_idx
  on public.aj_invoices(owner_id, issue_date desc);
create index if not exists aj_invoices_owner_number_idx
  on public.aj_invoices(owner_id, invoice_number desc);

alter table public.aj_invoices enable row level security;

drop policy if exists "AJ authorized admins read invoices" on public.aj_invoices;
create policy "AJ authorized admins read invoices"
on public.aj_invoices for select to authenticated
using (owner_id = auth.uid() and public.aj_is_authorized_admin());

drop policy if exists "AJ authorized admins create invoices" on public.aj_invoices;
create policy "AJ authorized admins create invoices"
on public.aj_invoices for insert to authenticated
with check (owner_id = auth.uid() and public.aj_is_authorized_admin());

revoke all on public.aj_invoices from anon;
revoke all on public.aj_invoices from authenticated;
grant select, insert on public.aj_invoices to authenticated;

-- No UPDATE/DELETE policies: emitted invoices are immutable.
