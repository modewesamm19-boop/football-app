const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json; charset=utf-8",
};

const reply = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: corsHeaders });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply({ error: "استخدم طلب POST." }, 405);

  const authorization = req.headers.get("Authorization") || "";
  const token = authorization.replace(/^Bearer\s+/i, "");
  if (!token) return reply({ error: "سجّل الدخول أولاً." }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    console.error("Missing Supabase function secrets.");
    return reply({ error: "إعدادات وظيفة الحذف غير مكتملة." }, 500);
  }

  const { createClient } = await import("https://esm.sh/@supabase/supabase-js@2");
  const userClient = createClient(supabaseUrl, anonKey);
  const { data: userResult, error: userError } = await userClient.auth.getUser(token);
  if (userError || !userResult.user) return reply({ error: "انتهت جلسة الدخول. سجّل الدخول من جديد." }, 401);

  let body: { confirmation?: string } = {};
  try {
    body = await req.json();
  } catch {
    return reply({ error: "تأكيد حذف الحساب مطلوب." }, 400);
  }
  if (body.confirmation !== "حذف") return reply({ error: "لم يتم تأكيد حذف الحساب." }, 400);
  if ((userResult.user.email || "").toLowerCase() === "malabteem@gmail.com") {
    return reply({ error: "حساب إدارة التطبيق الرئيسي محمي من الحذف." }, 403);
  }

  const userId = userResult.user.id;
  const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });
  const deletions: Array<[string, string, string]> = [
    ["open_match_players", "user_id", userId],
    ["open_matches", "organizer_id", userId],
    ["teams", "captain_id", userId],
    ["bookings", "user_id", userId],
    ["shop_orders", "buyer_id", userId],
    ["shop_orders", "store_owner_id", userId],
    ["shop_products", "store_owner_id", userId],
    ["shop_profiles", "owner_id", userId],
    ["owner_profiles", "user_id", userId],
    ["player_profiles", "id", userId],
    ["push_subscriptions", "user_id", userId],
  ];

  for (const [table, column, value] of deletions) {
    const { error } = await admin.from(table).delete().eq(column, value);
    if (error) {
      console.error(`Account cleanup failed for ${table}:`, error);
      return reply({ error: `تعذر حذف بيانات الحساب من ${table}.` }, 500);
    }
  }

  for (const bucket of ["player-avatars", "shop-product-images"]) {
    const { data: files, error: listError } = await admin.storage.from(bucket).list(userId, { limit: 1000 });
    if (listError) {
      console.error(`Storage cleanup failed for ${bucket}:`, listError);
      return reply({ error: "تعذر حذف صور الحساب." }, 500);
    }
    if (files?.length) {
      const paths = files.map((file) => `${userId}/${file.name}`);
      const { error: removeError } = await admin.storage.from(bucket).remove(paths);
      if (removeError) {
        console.error(`Storage cleanup failed for ${bucket}:`, removeError);
        return reply({ error: "تعذر حذف صور الحساب." }, 500);
      }
    }
  }

  const { error: deleteUserError } = await admin.auth.admin.deleteUser(userId);
  if (deleteUserError) {
    console.error("Auth user deletion failed:", deleteUserError);
    return reply({ error: "تعذر حذف حساب الدخول." }, 500);
  }

  return reply({ success: true });
});
