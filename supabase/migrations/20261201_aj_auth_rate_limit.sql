-- Persistent, atomic login throttling for the AJ authentication Edge Function.
-- Only SHA-256 hashes of IP + normalized identifier are stored.
create table if not exists public.aj_auth_login_attempts (
  key_hash text primary key
    check (key_hash ~ '^[0-9a-f]{64}$'),
  attempts integer not null default 0
    check (attempts >= 0),
  window_started_at timestamptz not null default now(),
  blocked_until timestamptz
);

alter table public.aj_auth_login_attempts enable row level security;
alter table public.aj_auth_login_attempts force row level security;
revoke all on table public.aj_auth_login_attempts from public;
revoke all on table public.aj_auth_login_attempts from anon;
revoke all on table public.aj_auth_login_attempts from authenticated;

create or replace function public.aj_auth_rate_limit(
  p_key_hash text,
  p_max_attempts integer default 8,
  p_window_seconds integer default 600,
  p_reset boolean default false
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $rate$
declare
  v_attempts integer;
  v_blocked_until timestamptz;
  v_window_expired boolean;
begin
  if p_key_hash is null
     or p_key_hash !~ '^[0-9a-f]{64}$'
     or p_max_attempts < 1
     or p_max_attempts > 100
     or p_window_seconds < 30
     or p_window_seconds > 86400 then
    return false;
  end if;

  if p_reset then
    delete from public.aj_auth_login_attempts
    where key_hash = p_key_hash;
    return true;
  end if;

  insert into public.aj_auth_login_attempts as current_attempt (
    key_hash, attempts, window_started_at, blocked_until
  )
  values (p_key_hash, 1, now(), null)
  on conflict (key_hash) do update
  set
    attempts = case
      when current_attempt.blocked_until > now() then current_attempt.attempts
      when current_attempt.window_started_at <= now() - make_interval(secs => p_window_seconds) then 1
      else current_attempt.attempts + 1
    end,
    window_started_at = case
      when current_attempt.blocked_until > now() then current_attempt.window_started_at
      when current_attempt.window_started_at <= now() - make_interval(secs => p_window_seconds) then now()
      else current_attempt.window_started_at
    end,
    blocked_until = case
      when current_attempt.blocked_until > now() then current_attempt.blocked_until
      when current_attempt.window_started_at <= now() - make_interval(secs => p_window_seconds) then null
      when current_attempt.attempts + 1 >= p_max_attempts then now() + make_interval(secs => p_window_seconds)
      else current_attempt.blocked_until
    end
  returning attempts, blocked_until into v_attempts, v_blocked_until;

  return v_attempts <= p_max_attempts
     and (v_blocked_until is null or v_blocked_until <= now());
end;
$rate$;

revoke all on function public.aj_auth_rate_limit(text, integer, integer, boolean) from public;
revoke all on function public.aj_auth_rate_limit(text, integer, integer, boolean) from anon;
revoke all on function public.aj_auth_rate_limit(text, integer, integer, boolean) from authenticated;
grant execute on function public.aj_auth_rate_limit(text, integer, integer, boolean) to service_role;

-- The table contains only hashed rate-limit keys. The service-role-only function
-- owns all writes; no client role can inspect or alter the counters.
