import { createClient } from "npm:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ALLOWED_ORIGINS = (Deno.env.get("AJ_ALLOWED_ORIGINS") ?? "").split(",").map(v => v.trim()).filter(Boolean);
const LOGIN_LIMIT = 8;
const LOGIN_WINDOW_SECONDS = 10 * 60;

async function loginAttemptKey(ip: string, identifier: string) {
  const raw = new TextEncoder().encode(ip + ":" + identifier.trim().toLowerCase());
  const digest = await crypto.subtle.digest("SHA-256", raw);
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
}

async function checkLoginAttempt(keyHash: string, reset = false) {
  const { data, error } = await admin.rpc("aj_auth_rate_limit", {
    p_key_hash: keyHash,
    p_max_attempts: LOGIN_LIMIT,
    p_window_seconds: LOGIN_WINDOW_SECONDS,
    p_reset: reset,
  });
  if (error) throw error;
  return data === true;
}

const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
const anon = createClient(SUPABASE_URL, ANON_KEY, { auth: { persistSession: false, autoRefreshToken: false } });

const corsHeaders = (origin: string | null) => ({
  "Access-Control-Allow-Origin": origin && ALLOWED_ORIGINS.includes(origin) ? origin : "null",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
});

function json(body: unknown, status = 200, origin: string | null = null) {
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders(origin), "Content-Type": "application/json" } });
}

function normalizeUsername(value: unknown) {
  return String(value ?? "").trim().toLowerCase();
}

// admin.auth.getUser(token) valida primero la firma y vigencia del JWT.
// Después comprobamos el claim AAL firmado para exigir MFA también en servidor.
function hasVerifiedAal2(token: string) {
  try {
    const payload = token.split(".")[1];
    if (!payload) return false;
    const base64 = payload.replace(/-/g, "+").replace(/_/g, "/");
    const claims = JSON.parse(atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, "=")));
    return claims.aal === "aal2";
  } catch {
    return false;
  }
}

Deno.serve(async (req) => {
  const origin = req.headers.get("origin");
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders(origin) });
  if (req.method !== "POST") return json({ error: "Método no permitido." }, 405, origin);
  if (!ALLOWED_ORIGINS.length || !origin || !ALLOWED_ORIGINS.includes(origin)) return json({ error: "Origen no autorizado. Configura AJ_ALLOWED_ORIGINS." }, 403, origin);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Solicitud inválida." }, 400, origin); }

  const action = String(body.action ?? "");

  // Inicio de sesión: correo o nombre de usuario. La búsqueda del correo ocurre
  // exclusivamente en servidor; nunca se expone el correo por una consulta pública.
  if (action === "login") {
    const ip = req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ?? "unknown";
    const identifier = String(body.identifier ?? "").trim();
    const password = String(body.password ?? "");
    let attemptKeyHash: string;
    try {
      attemptKeyHash = await loginAttemptKey(ip, identifier);
      const identifierKeyHash = await loginAttemptKey("identifier", identifier);
      const ipAllowed = await checkLoginAttempt(attemptKeyHash);
      const identifierAllowed = await checkLoginAttempt(identifierKeyHash);
      if (!ipAllowed || !identifierAllowed) {
        return json({ error: "Demasiados intentos. Espera 10 minutos y vuelve a intentarlo." }, 429, origin);
      }
    } catch {
      // Fallar cerrado si el limitador persistente no está disponible.
      return json({ error: "El servicio de autenticación no está disponible temporalmente." }, 503, origin);
    }
    if (!identifier || !password || password.length > 256) return json({ error: "Credenciales inválidas." }, 400, origin);

    let email = identifier.toLowerCase();
    if (!identifier.includes("@")) {
      const username = normalizeUsername(identifier);
      if (!/^[a-z0-9_]{3,30}$/.test(username)) return json({ error: "Credenciales inválidas." }, 401, origin);
      const { data: membership, error: lookupError } = await admin
        .from("aj_user_memberships")
        .select("user_id, is_active")
        .eq("username", username)
        .maybeSingle();
      if (lookupError || !membership?.is_active) return json({ error: "Credenciales inválidas." }, 401, origin);
      const { data: userData, error: userError } = await admin.auth.admin.getUserById(membership.user_id);
      if (userError || !userData.user?.email) return json({ error: "Credenciales inválidas." }, 401, origin);
      email = userData.user.email.toLowerCase();
    }

    const { data, error } = await anon.auth.signInWithPassword({ email, password });
    if (error || !data.session || !data.user) return json({ error: "Credenciales inválidas." }, 401, origin);

    const { data: activeMembership, error: membershipError } = await admin
      .from("aj_user_memberships")
      .select("user_id")
      .eq("user_id", data.user.id)
      .eq("is_active", true)
      .limit(1)
      .maybeSingle();
    if (membershipError || !activeMembership) {
      await anon.auth.signOut({ scope: "local" });
      return json({ error: "Cuenta no autorizada o suspendida." }, 403, origin);
    }

    try {
      await checkLoginAttempt(attemptKeyHash, true);
      await checkLoginAttempt(await loginAttemptKey("identifier", identifier), true);
    } catch {
      return json({ error: "No se pudo completar el control de seguridad del acceso." }, 503, origin);
    }
    return json({ session: data.session, user: { id: data.user.id, email: data.user.email } }, 200, origin);
  }

  // Crear/invitar usuarios: requiere un JWT válido y una membresía activa.
  if (action === "invite-user") {
    const authHeader = req.headers.get("authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "");
    if (!token) return json({ error: "Sesión requerida." }, 401, origin);
    const { data: actorData, error: actorError } = await admin.auth.getUser(token);
    const actor = actorData.user;
    if (actorError || !actor) return json({ error: "Sesión inválida." }, 401, origin);
    if (!hasVerifiedAal2(token)) {
      return json({ error: "Debes completar la verificación en dos pasos antes de administrar usuarios." }, 403, origin);
    }

    const requestedTenant = String(body.tenant_owner_id ?? "").trim();
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(requestedTenant)) {
      return json({ error: "Debes indicar una empresa válida." }, 400, origin);
    }

    // La autorización se resuelve dentro del tenant solicitado; nunca se toma
    // una membresía arbitraria cuando una cuenta pertenece a más de una empresa.
    const { data: actorMembership, error: actorMembershipError } = await admin
      .from("aj_user_memberships")
      .select("tenant_owner_id, role, permissions, is_active")
      .eq("user_id", actor.id)
      .eq("tenant_owner_id", requestedTenant)
      .eq("is_active", true)
      .maybeSingle();
    if (actorMembershipError || !actorMembership || !["master", "admin"].includes(actorMembership.role)) {
      return json({ error: "No tienes autorización para administrar usuarios en esta empresa." }, 403, origin);
    }

    const email = String(body.email ?? "").trim().toLowerCase();
    const username = normalizeUsername(body.username);
    const requestedRole = String(body.role ?? "employee");
    const permissions = (body.permissions && typeof body.permissions === "object" && !Array.isArray(body.permissions))
      ? body.permissions as Record<string, unknown> : {};

    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return json({ error: "Correo inválido." }, 400, origin);
    if (!/^[a-z0-9_]{3,30}$/.test(username)) return json({ error: "Nombre de usuario inválido." }, 400, origin);
    if (!["employee", "admin"].includes(requestedRole)) return json({ error: "Rol no permitido." }, 400, origin);
    if (requestedRole === "admin" && actorMembership.role !== "master") return json({ error: "Solo el usuario maestro puede crear administradores." }, 403, origin);
    if (actorMembership.role === "admin" && requestedRole !== "employee") return json({ error: "Los administradores solo pueden crear empleados." }, 403, origin);

    // Los administradores solo pueden delegar permisos que ellos mismos poseen.
    if (actorMembership.role !== "master") {
      const actorPermissions = actorMembership.permissions ?? {};
      for (const [key, value] of Object.entries(permissions)) {
        if (value === true && actorPermissions[key] !== true) return json({ error: "No puedes delegar permisos que no tienes." }, 403, origin);
      }
    }

    const { data: created, error: createError } = await admin.auth.admin.inviteUserByEmail(email, {
      data: { aj_username: username, aj_tenant_owner_id: actorMembership.tenant_owner_id, full_name: String(body.full_name ?? '').trim().slice(0, 80) },
    });
    if (createError || !created.user) return json({ error: createError?.message ?? "No se pudo invitar al usuario." }, 400, origin);

    const { error: membershipInsertError } = await admin.from("aj_user_memberships").insert({
      tenant_owner_id: actorMembership.tenant_owner_id,
      user_id: created.user.id,
      username,
      role: requestedRole,
      permissions,
      is_active: true,
      created_by: actor.id,
    });

    if (membershipInsertError) {
      await admin.auth.admin.deleteUser(created.user.id);
      return json({ error: "No se pudo crear la membresía. La invitación fue revertida." }, 500, origin);
    }

    return json({ ok: true, user_id: created.user.id, username, role: requestedRole, invitation_sent: true }, 201, origin);
  }

  return json({ error: "Acción no reconocida." }, 400, origin);
});
