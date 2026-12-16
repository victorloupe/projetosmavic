# encoding: UTF-8
# Atualização automática do MAVIC Executivo (mesmo modelo do PapaSys):
# - ao abrir o SketchUp (com login feito) confere o version.json publicado no site
#   do MAVIC Projetos (projetosmavic.vercel.app/plugin/version.json);
# - versão comum: mostra as novidades e pergunta se quer instalar (uma vez por sessão);
# - versão obrigatória ("mandatory": true): instala sozinha;
# - só instala pacote baixado por HTTPS e com SHA-256 igual ao do version.json;
# - o pacote só é entregue para quem está logado (rota /api/plugin-download, mesma conta do painel).
require 'json'
require 'digest'
require 'uri'

module MAVIC
  module Executivo
    module Atualizador
      SITE       = 'https://projetosmavic.vercel.app'.freeze
      VERSAO_URL = "#{SITE}/plugin/version.json".freeze
      PACOTE_URL = "#{SITE}/api/plugin-download?plugin=executivo".freeze
      NOME        = 'MAVIC Executivo'.freeze
      PREF        = 'MAVIC_Executivo'.freeze

      class << self
        attr_reader :nova_versao
      end

      def self.versao_atual
        MAVIC::Executivo::VERSION
      end

      def self.maior?(a, b)
        Gem::Version.new(a.to_s) > Gem::Version.new(b.to_s)
      rescue
        false
      end

      def self.auto?
        Sketchup.read_default(PREF, 'atualizacao_auto', true) != false
      end

      def self.alternar_auto
        novo = !auto?
        Sketchup.write_default(PREF, 'atualizacao_auto', novo)
        UI.messagebox(novo ? 'Atualização automática ligada.' : "Atualização automática desligada.\n\nAtualizações obrigatórias continuam sendo instaladas.")
      end

      def self.ler_json(body)
        JSON.parse(body.to_s.dup.force_encoding('UTF-8').sub(/\A﻿/, ''))
      rescue => e
        puts "[MAVIC Executivo] version.json inválido: #{e.message}"
        nil
      end

      # Consulta o site e devolve { tem_nova:, versao:, novidades:, url:, sha256:, obrigatoria: }
      def self.consultar(&bloco)
        unless defined?(Sketchup::Http::Request)
          bloco.call(nil)
          return
        end
        req = Sketchup::Http::Request.new("#{VERSAO_URL}?ts=#{Time.now.to_i}", Sketchup::Http::GET)
        req.headers = { 'User-Agent' => "SketchUp-MAVICExecutivo/#{versao_atual}", 'Accept' => 'application/json', 'Cache-Control' => 'no-cache' }
        Sessao.segurar(req)
        req.start do |_r, resp|
          dados = resp && resp.status_code == 200 ? ler_json(resp.body) : nil
          if dados && !dados['version'].to_s.strip.empty?
            remota = dados['version'].to_s.strip
            url = PACOTE_URL
            st = {
              tem_nova: maior?(remota, versao_atual),
              versao: remota,
              novidades: dados['changelog'].to_s.strip,
              url: url,
              sha256: dados['sha256'].to_s.strip.downcase,
              obrigatoria: dados['mandatory'] == true
            }
            @nova_versao = st[:tem_nova] ? remota : nil
            Painel.avisar_versao if defined?(Painel) && Painel.respond_to?(:avisar_versao)
            bloco.call(st)
          else
            bloco.call(nil)
          end
        end
      rescue => e
        puts "[MAVIC Executivo] Erro ao consultar atualização: #{e.message}"
        bloco.call(nil)
      end

      def self.pacote_ok?(url, corpo, sha)
        return false unless url.to_s.start_with?('https://')
        return false unless sha.to_s =~ /\A[0-9a-f]{64}\z/
        Digest::SHA256.hexdigest(corpo) == sha
      end

      def self.baixar_e_instalar(st, silencioso: false)
        return if @instalando
        if st[:url].to_s.empty?
          UI.messagebox("Não achei o pacote da v#{st[:versao]} no site.") unless silencioso
          return
        end
        @instalando = true
        Sketchup.status_text = "MAVIC Executivo: baixando a v#{st[:versao]}..."
        Sessao.com_token do |token|
          if token
            baixar_com(token, st, silencioso)
          else
            @instalando = false
            UI.messagebox("Para baixar a v#{st[:versao]}, entre na sua conta (Extensões > MAVIC Executivo > Abrir painel).") unless silencioso
          end
        end
      end

      def self.baixar_com(token, st, silencioso)
        req = Sketchup::Http::Request.new(st[:url], Sketchup::Http::GET)
        req.headers = { 'User-Agent' => "SketchUp-MAVICExecutivo/#{versao_atual}", 'Authorization' => "Bearer #{token}", 'Cache-Control' => 'no-cache' }
        Sessao.segurar(req)
        req.start do |_r, resp|
          begin
            cod = resp ? resp.status_code.to_i : 0
            corpo = cod == 200 ? resp.body.to_s : ''
            if cod == 401
              UI.messagebox('A sessão expirou. Entre de novo no plugin para baixar a atualização.') unless silencioso
            elsif cod == 403
              UI.messagebox('Sua conta não tem acesso ao download do plugin.') unless silencioso
            elsif corpo.bytesize < 100
              UI.messagebox("Falha ao baixar a atualização v#{st[:versao]}.") unless silencioso
            elsif !pacote_ok?(st[:url], corpo, st[:sha256])
              puts '[MAVIC Executivo] Pacote recusado: HTTPS ou SHA-256 não confere.'
              UI.messagebox("Atualização v#{st[:versao]} recusada: o arquivo baixado não passou na verificação de integridade.") unless silencioso
            else
              instalar(corpo, st)
            end
          rescue => e
            puts "[MAVIC Executivo] Erro na atualização: #{e.message}"
          ensure
            @instalando = false
          end
        end
      end

      def self.instalar(corpo, st)
        tmp = File.join(Sketchup.temp_dir, "MAVIC_Executivo_v#{st[:versao]}_#{Time.now.to_i}.rbz")
        File.open(tmp, 'wb') { |f| f.write(corpo) }
        ok = Sketchup.install_from_archive(tmp, false) rescue Sketchup.install_from_archive(tmp)
        File.delete(tmp) rescue nil
        if ok
          recarregar
          @nova_versao = nil
          Painel.avisar_versao if defined?(Painel) && Painel.respond_to?(:avisar_versao)
          msg = "MAVIC Executivo atualizado para v#{st[:versao]}."
          msg += "\n\nFeche e abra o SketchUp para terminar a atualização." if @recarregar_falhou
          msg += "\n\nNovidades:\n#{st[:novidades]}" unless st[:novidades].empty?
          UI.messagebox(msg)
        else
          UI.messagebox("Não foi possível instalar a v#{st[:versao]}.")
        end
      end

      # Recarrega os arquivos já carregados para a versão nova valer sem reiniciar
      def self.recarregar
        @recarregar_falhou = false
        raiz = File.dirname(PASTA)
        nucleo = File.join(raiz, 'mavic_executivo.rb')
        if File.exist?(nucleo)
          MAVIC::Executivo.send(:remove_const, :VERSION) rescue nil
          load nucleo
        end
        # Todos os arquivos do plugin, inclusive os que a versão nova acrescentou
        # (o main.rb fica de fora: ele só cria menu e barra, que já existem).
        arquivos = Dir.glob(File.join(PASTA, '*.rb')).map { |f| File.basename(f, '.rb') } - %w[main atualizador]
        primeiro = %w[sessao biblioteca]
        (primeiro + (arquivos - primeiro).sort + %w[atualizador]).each do |n|
          arq = File.join(PASTA, "#{n}.rb")
          begin
            load arq if File.exist?(arq)
          rescue StandardError, ScriptError => e
            puts "[MAVIC Executivo] Erro ao recarregar #{n}.rb: #{e.message}"
            @recarregar_falhou = true
          end
        end
        Bolinhas.aplicar(Sketchup.active_model) if defined?(Bolinhas) && Bolinhas.respond_to?(:aplicar)
        Painel.recarregar_html if defined?(Painel) && Painel.respond_to?(:recarregar_html)
      rescue => e
        puts "[MAVIC Executivo] Aviso ao recarregar: #{e.message}"
      end

      # Menu "Verificar atualização"
      def self.verificar_manual
        unless Sessao.logado?
          Login.abrir { verificar_manual }
          return
        end
        consultar do |st|
          if st.nil?
            UI.messagebox("Não consegui consultar o site agora. Confira a internet e tente de novo.\n\nVersão instalada: v#{versao_atual}")
          elsif st[:tem_nova]
            perguntar(st)
          else
            UI.messagebox("O MAVIC Executivo já está na versão mais recente (v#{versao_atual}).")
          end
        end
      end

      def self.perguntar(st)
        texto = "Nova versão do MAVIC Executivo: v#{st[:versao]} (você tem a v#{versao_atual})."
        texto += "\n\nNovidades:\n#{st[:novidades]}" unless st[:novidades].empty?
        if UI.messagebox("#{texto}\n\nInstalar agora?", MB_YESNO) == IDYES
          baixar_e_instalar(st)
        else
          Sketchup.status_text = "MAVIC Executivo: v#{st[:versao]} disponível (Extensões > MAVIC Executivo > Verificar atualização)."
        end
      end

      # Ao abrir o SketchUp (uma vez por sessão). Sem login, confere logo depois de entrar.
      def self.iniciar
        return if @iniciado
        @iniciado = true
        UI.start_timer(6, false) { conferir_ao_abrir if Sessao.logado? }
      end

      def self.apos_login
        return if @conferido
        conferir_ao_abrir
      end

      def self.conferir_ao_abrir
        return if @conferido
        @conferido = true
        consultar do |st|
          next unless st && st[:tem_nova]
          if st[:obrigatoria]
            baixar_e_instalar(st)
          elsif auto?
            perguntar(st)
          else
            Sketchup.status_text = "MAVIC Executivo: v#{st[:versao]} disponível."
          end
        end
      end
    end
  end
end
