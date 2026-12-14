// Vercel Serverless Function: entrega o plugin do SketchUp (.rbz) SÓ para usuário logado
// (mesma conta do painel MAVIC Projetos, Supabase Auth). Mesmo modelo do iGUi Tools.
// O arquivo fica em api/_privado/ (pastas com "_" dentro de api/ não viram rota nem página)
// e é incluído nesta função pelo vercel.json ("includeFiles").
// Usado pelo botão "Plugin SketchUp" do painel e pela atualização automática do plugin.

const fs = require("fs");
const path = require("path");

const SUPABASE_URL = (process.env.SUPABASE_URL || "https://ygwrpwkkriaeqaeuuxan.supabase.co").replace(/\/+$/, "");
const ANON_KEY = process.env.SUPABASE_ANON_KEY || "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inlnd3Jwd2trcmlhZXFhZXV1eGFuIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODAwMTM5MjYsImV4cCI6MjA5NTU4OTkyNn0.WuWbVwgF1DAZLEMMTDR3WPpoLLfCu0HockD2ty4F9iA";

// Plugins que o site entrega (?plugin=...). Sem o parâmetro = MAVIC Executivo.
const PLUGINS = {
  executivo: { arquivo: "MAVIC_Executivo.rbz", nome: "MAVIC Executivo" }
};

function caminhoPacote(arquivoNome) {
  const candidatos = [
    path.join(process.cwd(), "api", "_privado", arquivoNome),
    path.join(__dirname, "_privado", arquivoNome)
  ];
  return candidatos.find(p => { try { return fs.statSync(p).size > 100; } catch (_e) { return false; } }) || null;
}

module.exports = async (req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Methods", "GET, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "authorization, content-type");
  res.setHeader("Cache-Control", "no-store");
  if (req.method === "OPTIONS") return res.status(200).end();
  if (req.method !== "GET") return res.status(405).json({ error: "Método não permitido." });

  try {
    const qual = String((req.query && req.query.plugin) || "executivo").toLowerCase();
    const plugin = PLUGINS[qual];
    if (!plugin) return res.status(400).json({ error: "Plugin desconhecido." });

    const token = String(req.headers["authorization"] || "").replace(/^Bearer\s+/i, "");
    if (!token) return res.status(401).json({ error: "Faça login para baixar o plugin." });

    // Sessão válida? (o cadastro público do Supabase Auth fica desligado: só contas do escritório)
    const respUser = await fetch(`${SUPABASE_URL}/auth/v1/user`, { headers: { apikey: ANON_KEY, Authorization: `Bearer ${token}` } });
    if (!respUser.ok) return res.status(401).json({ error: "Sessão expirada. Faça login novamente para baixar o plugin." });

    const arquivo = caminhoPacote(plugin.arquivo);
    if (!arquivo) return res.status(404).json({ error: `O ${plugin.nome} ainda não foi publicado.` });

    const dados = fs.readFileSync(arquivo);
    res.setHeader("Content-Type", "application/octet-stream");
    res.setHeader("Content-Disposition", `attachment; filename="${plugin.arquivo}"`);
    res.setHeader("Content-Length", String(dados.length));
    return res.status(200).end(dados);
  } catch (err) {
    return res.status(500).json({ error: `Erro interno: ${err.message}` });
  }
};
