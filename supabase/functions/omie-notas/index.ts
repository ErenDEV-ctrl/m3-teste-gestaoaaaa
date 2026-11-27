import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const API_OMIE = "https://app.omie.com.br/api/v1/produtos/nfconsultar/";
const EMPRESAS = {
  "Palmácea": ["OMIE_PALMACEA_APP_KEY", "OMIE_PALMACEA_APP_SECRET"],
  "Uniserve": ["OMIE_UNISERVE_APP_KEY", "OMIE_UNISERVE_APP_SECRET"],
} as const;
type Empresa = keyof typeof EMPRESAS;

const corsHeaders = {
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Max-Age": "86400",
  "Content-Type": "application/json; charset=utf-8",
  "Cache-Control": "no-store",
  Vary: "Origin",
};

function resposta(status: number, body: unknown, origin: string) {
  const headers = new Headers(corsHeaders);
  if (origin) headers.set("Access-Control-Allow-Origin", origin);
  return new Response(status === 204 ? null : JSON.stringify(body), { status, headers });
}

function numero(value: unknown): number {
  const n = Number(value ?? 0);
  return Number.isFinite(n) ? n : 0;
}

function isoParaOmie(value: string): string {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) throw new Error("Informe um período válido para consultar as notas.");
  return `${match[3]}/${match[2]}/${match[1]}`;
}

function dataOmieISO(value: unknown): string {
  const text = String(value ?? "").trim();
  let m = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(text);
  if (m) return `${m[3]}-${m[2]}-${m[1]}`;
  m = /^(\d{4})-(\d{2})-(\d{2})/.exec(text);
  return m ? `${m[1]}-${m[2]}-${m[3]}` : "";
}

function respostaOmie(raw: Record<string, unknown>) {
  const fault = String(raw.faultstring ?? raw.faultcode ?? raw.message ?? "").trim();
  if (fault) throw new Error("O Omie recusou a consulta. Confira as credenciais e o acesso à API.");
  return raw;
}

async function chamarOmie(empresa: Empresa, call: string, param: Record<string, unknown>) {
  const [keyName, secretName] = EMPRESAS[empresa];
  const appKey = Deno.env.get(keyName)?.trim();
  const appSecret = Deno.env.get(secretName)?.trim();
  if (!appKey || !appSecret) {
    throw new Error(`As credenciais do Omie para ${empresa} ainda não foram cadastradas nos Secrets do Supabase.`);
  }

  const response = await fetch(API_OMIE, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ call, app_key: appKey, app_secret: appSecret, param: [param] }),
    signal: AbortSignal.timeout(25_000),
  });
  if (!response.ok) throw new Error("Não foi possível consultar o Omie agora. Tente novamente em instantes.");
  const data = await response.json() as Record<string, unknown>;
  return respostaOmie(data);
}

function normalizarNota(raw: Record<string, any>, empresa: Empresa) {
  const ide = raw.ide ?? {};
  const compl = raw.compl ?? {};
  const total = raw.total?.ICMSTot ?? raw.total ?? {};
  const accessKey = String(compl.cChaveNFe ?? ide.cChaveNFe ?? "").replace(/\D/g, "");
  const itemsRaw = Array.isArray(raw.det) ? raw.det : [];
  const items = itemsRaw.map((entry: Record<string, any>, lineIndex: number) => {
    const product = entry.prod ?? {};
    const quantity = numero(product.qCom ?? product.qTrib);
    const value = numero(product.vUnCom ?? product.vUnTrib);
    return {
      lineIndex,
      codigo: String(product.cProd ?? product.cProdOrig ?? "").slice(0, 100),
      descricao: String(product.xProd ?? product.xProdOrig ?? "Item sem descrição").slice(0, 500),
      quantidade: quantity,
      unidade: String(product.uCom ?? product.uTrib ?? "UN").slice(0, 20),
      valorUnitario: value,
      valorTotal: numero(product.vProd ?? product.vTotItem),
    };
  });
  const cancelled = Boolean(ide.dCan || ide.dInut || ide.cDeneg);
  return {
    empresa,
    chaveAcesso: accessKey,
    numero: String(ide.nNF ?? "").slice(0, 30),
    serie: String(ide.serie ?? "").slice(0, 10),
    dataEmissao: dataOmieISO(ide.dEmi),
    cliente: String(raw.dest?.xNome ?? raw.cliente?.razao_social ?? "").slice(0, 240),
    valorTotal: numero(total.vNF),
    cancelada: cancelled,
    modelo: String(ide.mod ?? ""),
    tipoOperacao: String(ide.tpNF ?? ""),
    itens: items,
  };
}

function notaDeConsulta(raw: Record<string, any>, empresa: Empresa) {
  const candidate = Array.isArray(raw.nfCadastro)
    ? raw.nfCadastro[0]
    : (raw.nfCadastro ?? raw.nf ?? raw);
  if (!candidate || typeof candidate !== "object") throw new Error("A nota não foi localizada no Omie.");
  return normalizarNota(candidate, empresa);
}

async function consultarNota(empresa: Empresa, chave: string) {
  const data = await chamarOmie(empresa, "ConsultarNF", { cChaveNFe: chave, tpNF: "1" });
  const note = notaDeConsulta(data as Record<string, any>, empresa);
  if (note.chaveAcesso !== chave || note.tipoOperacao !== "1") {
    throw new Error("A nota retornada pelo Omie não corresponde à chave informada.");
  }
  return note;
}

async function listarNotas(empresa: Empresa, dataInicial: string, dataFinal: string) {
  const start = new Date(`${dataInicial}T00:00:00Z`);
  const end = new Date(`${dataFinal}T00:00:00Z`);
  const span = (end.getTime() - start.getTime()) / 86_400_000;
  if (!Number.isFinite(span) || span < 0 || span > 90) {
    throw new Error("O período deve estar entre 1 e 90 dias.");
  }

  const startOmie = isoParaOmie(dataInicial);
  const endOmie = isoParaOmie(dataFinal);
  const notas: ReturnType<typeof normalizarNota>[] = [];
  let totalPages = 1;
  for (let pagina = 1; pagina <= Math.min(totalPages, 10); pagina++) {
    const raw = await chamarOmie(empresa, "ListarNF", {
      pagina,
      registros_por_pagina: 50,
      ordenar_por: "CODIGO",
      ordem_decrescente: "S",
      tpNF: "1",
      cApenasResumo: "N",
      dEmiInicial: startOmie,
      dEmiFinal: endOmie,
    });
    const pageData = raw as Record<string, any>;
    const rows = Array.isArray(pageData.nfCadastro) ? pageData.nfCadastro : [];
    notas.push(...rows.map((row: Record<string, any>) => normalizarNota(row, empresa)));
    totalPages = Math.max(1, numero(pageData.total_de_paginas ?? pageData.totalDePaginas ?? 1));
  }

  const unique = new Map<string, ReturnType<typeof normalizarNota>>();
  for (const note of notas) {
    if (note.modelo === "55" && note.tipoOperacao === "1" && note.chaveAcesso) {
      unique.set(note.chaveAcesso, note);
    }
  }
  return { notas: [...unique.values()], limiteAtingido: totalPages > 10 };
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") ?? "";
  const allowedOrigin = origin === "https://m3-gestao-rho.vercel.app"
    || /^https:\/\/m3-gestao-[a-z0-9-]+\.vercel\.app$/.test(origin)
    || /^http:\/\/localhost:\d+$/.test(origin);
  if (req.method === "OPTIONS") return resposta(204, {}, allowedOrigin ? origin : "");
  if (req.method !== "POST" || (origin && !allowedOrigin)) {
    return resposta(403, { error: "Origem não autorizada." }, allowedOrigin ? origin : "");
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const authHeader = req.headers.get("authorization") ?? "";
    const apiKey = req.headers.get("apikey") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "");
    if (!supabaseUrl || !apiKey || !token || token.length > 12_000) {
      return resposta(401, { error: "Entre novamente no M3 para consultar as notas." }, origin);
    }

    const supabase = createClient(supabaseUrl, apiKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: authHeader } },
    });
    const { data: userData, error: userError } = await supabase.auth.getUser(token);
    if (userError || !userData.user) return resposta(401, { error: "Sessão do M3 inválida ou expirada." }, origin);

    const { data: profile, error: profileError } = await supabase
      .from("perfis").select("papel,setor,ativo").eq("id", userData.user.id).maybeSingle();
    if (profileError || !profile?.ativo) return resposta(403, { error: "Seu usuário não está ativo no M3." }, origin);

    const body = await req.json();
    const empresa = body.empresa as Empresa;
    if (!Object.hasOwn(EMPRESAS, empresa)) return resposta(400, { error: "Selecione Palmácea ou Uniserve." }, origin);
    const acao = String(body.acao ?? "");
    const isAdmin = profile.papel === "admin";
    if (!isAdmin && !(acao === "listar" && profile.setor === "financeiro")) {
      return resposta(403, { error: "Somente administradores podem vincular notas do Omie." }, origin);
    }

    if (acao === "listar") {
      const { notas, limiteAtingido } = await listarNotas(
        empresa,
        String(body.dataInicial ?? ""),
        String(body.dataFinal ?? ""),
      );
      const { data: linked, error: linkedError } = await supabase
        .from("m3_omie_notas")
        .select("chave_acesso,status,projeto_id,contrato_id")
        .eq("empresa", empresa);
      if (linkedError) throw new Error("Não foi possível carregar os vínculos já feitos no M3.");
      const byKey = new Map((linked ?? []).map((row: any) => [row.chave_acesso, row]));
      return resposta(200, {
        notas: notas.map((note) => ({ ...note, vinculo: byKey.get(note.chaveAcesso) ?? null })),
        limiteAtingido,
      }, origin);
    }

    if (acao === "vincular") {
      const chave = String(body.chaveAcesso ?? "").replace(/\D/g, "");
      const projetoId = String(body.projetoId ?? "");
      const mapeamento = body.mapeamento;
      if (!/^\d{44}$/.test(chave) || !projetoId || !Array.isArray(mapeamento)) {
        return resposta(400, { error: "Nota, projeto ou vínculo dos itens inválido." }, origin);
      }
      const note = await consultarNota(empresa, chave);
      if (note.cancelada) return resposta(409, { error: "A NF-e está cancelada no Omie e não pode ser vinculada." }, origin);
      if (!note.dataEmissao || !note.numero || note.itens.length !== mapeamento.length) {
        return resposta(409, { error: "A nota está incompleta ou seus itens mudaram. Atualize a consulta." }, origin);
      }
      const { data, error } = await supabase.rpc("m3_importar_nota_omie", {
        p_nota: note,
        p_projeto_id: projetoId,
        p_mapeamento: mapeamento,
      });
      if (error) throw new Error(error.message || "Não foi possível vincular a nota ao projeto.");
      return resposta(200, { sucesso: true, resultado: data }, origin);
    }

    if (acao === "estornar") {
      const chave = String(body.chaveAcesso ?? "").replace(/\D/g, "");
      if (!/^\d{44}$/.test(chave)) return resposta(400, { error: "Chave da NF-e inválida." }, origin);
      const note = await consultarNota(empresa, chave);
      if (!note.cancelada) return resposta(409, { error: "O Omie ainda informa esta NF-e como ativa." }, origin);
      const { data, error } = await supabase.rpc("m3_estornar_nota_omie", {
        p_empresa: empresa,
        p_chave_acesso: chave,
      });
      if (error) throw new Error(error.message || "Não foi possível estornar as movimentações da nota.");
      return resposta(200, { sucesso: true, resultado: data }, origin);
    }

    return resposta(400, { error: "Ação do Omie não reconhecida." }, origin);
  } catch (error) {
    const message = error instanceof Error ? error.message : "Falha ao processar a solicitação.";
    return resposta(400, { error: message }, origin);
  }
});
