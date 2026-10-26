
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

function resposta(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return resposta({ error: "Método não permitido." }, 405);

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const serviceRole = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const authHeader = req.headers.get("Authorization") || "";
    if (!authHeader.startsWith("Bearer ")) return resposta({ error: "Sessão inválida." }, 401);

    const admin = createClient(supabaseUrl, serviceRole, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const token = authHeader.slice(7);
    const { data: userData, error: userError } = await admin.auth.getUser(token);
    if (userError || !userData.user) return resposta({ error: "Sessão inválida." }, 401);

    const actorId = userData.user.id;
    const { data: actor, error: actorError } = await admin
      .from("perfis")
      .select("id,papel,ativo")
      .eq("id", actorId)
      .single();

    if (actorError || !actor || actor.papel !== "admin" || actor.ativo === false) {
      return resposta({ error: "Somente administradores ativos podem criar usuários." }, 403);
    }

    const payload = await req.json().catch(() => ({}));
    const nome = String(payload?.nome || "").trim();
    const email = String(payload?.email || "").trim().toLowerCase();
    const senha = String(payload?.senha || "");
    const papel = String(payload?.papel || "consulta");
    const setor = String(payload?.setor || "operacional").toLowerCase();

    if (!nome) return resposta({ error: "Informe o nome do usuário." }, 400);
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return resposta({ error: "Informe um e-mail válido." }, 400);
    if (senha.length < 8) return resposta({ error: "A senha temporária deve ter pelo menos 8 caracteres." }, 400);
    if (!["admin", "operador", "consulta"].includes(papel)) return resposta({ error: "Perfil inválido." }, 400);
    if (!["diretoria","financeiro","compras","estoque","operacional","coordenador"].includes(setor)) return resposta({ error: "Setor inválido." }, 400);

    const { data: criado, error: criarError } = await admin.auth.admin.createUser({
      email,
      password: senha,
      email_confirm: true,
      user_metadata: { name: nome, full_name: nome },
    });

    if (criarError || !criado.user) {
      const msg = String(criarError?.message || "");
      const duplicado = /already|registered|exists|duplicate/i.test(msg);
      return resposta({ error: duplicado ? "Já existe um usuário com este e-mail." : "Não foi possível criar o usuário." }, duplicado ? 409 : 400);
    }

    const novoId = criado.user.id;
    const { data: perfil, error: perfilError } = await admin
      .from("perfis")
      .update({
        nome,
        email,
        papel,
        setor,
        ativo: true,
        senha_temporaria: true,
        updated_by: actorId,
      })
      .eq("id", novoId)
      .select("id,nome,email,papel,setor,ativo,senha_temporaria,created_at,updated_at,updated_by")
      .single();

    if (perfilError || !perfil) {
      await admin.auth.admin.deleteUser(novoId).catch(() => {});
      return resposta({ error: "O usuário foi criado, mas o perfil não pôde ser configurado. A criação foi desfeita." }, 500);
    }

    return resposta({ usuario: perfil }, 201);
  } catch (e) {
    console.error(e);
    return resposta({ error: "Erro inesperado ao criar usuário." }, 500);
  }
});
