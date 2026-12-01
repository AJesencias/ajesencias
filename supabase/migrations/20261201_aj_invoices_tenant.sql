-- AJ Esencias: facturación interna vinculada al tenant, no al usuario.
-- Requiere 20261130_aj_tenant_permissions.sql y 20261201_aj_enforce_aal2_server.sql.
-- No genera NCF/e-CF ni sustituye comprobantes fiscales.

create table if not exists public.aj_invoices (
  id uuid primary key default gen_random_uuid(),
  tenant_owner_id uuid not null references auth.users(id) on delete restrict,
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
grant usage, select on sequence public.aj_invoices_invoice_number_seq to authenticated;

-- Recalcula y valida las líneas en el servidor; nunca confía en totales del navegador.
create or replace function public.aj_validate_invoice_amounts()
returns trigger
language plpgsql
set search_path = ''
as $invoice$
declare
  v_subtotal numeric(12,2);
  v_invalid boolean;
begin
  select
    coalesce(sum(x.line_total), 0),
    coalesce(bool_or(
      x.name is null
      or length(btrim(x.name)) = 0
      or x.quantity is null
      or x.unit_price is null
      or x.line_total is null
      or x.quantity <= 0
      or x.unit_price < 0
      or x.line_total < 0
      or round(x.quantity * x.unit_price, 2) <> x.line_total
    ), false)
  into v_subtotal, v_invalid
  from jsonb_to_recordset(new.items)
    as x(name text, quantity numeric, unit_price numeric, line_total numeric);

  if v_invalid then
    raise exception 'Las líneas de la factura contienen cantidades o importes inválidos';
  end if;

  if round(v_subtotal, 2) <> new.subtotal then
    raise exception 'El subtotal no coincide con el detalle de productos';
  end if;

  if round(new.subtotal + new.addon_amount, 2) <> new.total then
    raise exception 'El total no coincide con subtotal más cargos adicionales';
  end if;

  if round(new.total - new.amount_paid, 2) <> new.balance_due then
    raise exception 'El balance pendiente no coincide con el total menos el abono';
  end if;

  return new;
end;
$invoice$;

drop trigger if exists aj_invoices_validate_amounts on public.aj_invoices;
create trigger aj_invoices_validate_amounts
before insert on public.aj_invoices
for each row execute function public.aj_validate_invoice_amounts();

-- Sin políticas UPDATE/DELETE: el historial emitido permanece inmutable.
