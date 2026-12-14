# MAVIC Executivo (plugin SketchUp)

Pontos hidráulicos e elétricos com alturas, executivo de marcenaria e prancha no LayOut.
O código-fonte fica aqui; o site do MAVIC Projetos distribui e atualiza o plugin (mesmo modelo do iGUi Tools).

## Como funciona
- **Login:** o plugin pede a mesma conta do painel MAVIC Projetos (Supabase Auth). A sessão fica salva e funciona offline.
- **Versão publicada:** `plugin/version.json` (público, só tem versão, novidades e SHA-256).
- **Pacote:** `api/_privado/MAVIC_Executivo.rbz`, entregue só pela rota `api/plugin-download.js`, que exige login.
- **Atualização:** ao abrir o SketchUp, o plugin lê o `version.json`; se houver versão maior, mostra as novidades e pergunta
  (ou instala sozinho se `mandatory: true`). Só instala se o SHA-256 do arquivo baixado bater.
- **Painel:** botão "Plugin SketchUp" na barra superior (ícone de plugin), com versão, novidades e Baixar.

## Publicar uma versão nova
1. Suba a `VERSION` em `sketchup_plugin/mavic_executivo.rb`.
2. Empacote:
   - Windows: `.\sketchup_plugin\build_rbz.ps1 -Changelog "O que mudou"` (acrescente `-Obrigatoria` para instalar sem perguntar)
   - Linux/Claude: `python3 sketchup_plugin/build_rbz.py "O que mudou"` (acrescente `--obrigatoria`)
3. Commit + push dos arquivos do plugin, `api/_privado/MAVIC_Executivo.rbz` e `plugin/version.json`. A Vercel publica.

Nunca edite o `.rbz` à mão: altere os arquivos desta pasta e empacote de novo.
