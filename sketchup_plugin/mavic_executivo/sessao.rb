# encoding: UTF-8
# Login do plugin com a mesma conta do painel MAVIC Projetos (Supabase Auth).
# Guarda só o e-mail e o token de renovação; depois de entrar uma vez, o plugin
# funciona offline. O token de acesso é renovado quando precisa falar com o site.
require 'json'

module MAVIC
  module Executivo
    module Sessao
      SB_URL = 'https://ygwrpwkkriaeqaeuuxan.supabase.co'.freeze
      SB_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inlnd3Jwd2trcmlhZXFhZXV1eGFuIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODAwMTM5MjYsImV4cCI6MjA5NTU4OTkyNn0.WuWbVwgF1DAZLEMMTDR3WPpoLLfCu0HockD2ty4F9iA'.freeze
      PREF = 'MAVIC_Executivo'.freeze

      @requisicoes = []

      def self.email
        Sketchup.read_default(PREF, 'login_email', '').to_s
      end

      def self.refresh_token
        Sketchup.read_default(PREF, 'login_refresh', '').to_s
      end

      def self.logado?
        !refresh_token.empty?
      end

      def self.sair
        Sketchup.write_default(PREF, 'login_refresh', '')
        @access = nil
        @expira = nil
      end

      # Guarda a requisição até terminar (sem isso o SketchUp pode cancelá-la)
      def self.segurar(req)
        @requisicoes << req
        @requisicoes.shift while @requisicoes.size > 10
      end

      def self.cabecalhos(token = nil)
        h = { 'apikey' => SB_KEY, 'User-Agent' => "SketchUp-MAVICExecutivo/#{MAVIC::Executivo::VERSION}" }
        h['Authorization'] = "Bearer #{token}" if token
        h
      end

      def self.ler_json(texto)
        JSON.parse(texto.to_s.dup.force_encoding('UTF-8').sub(/\A﻿/, ''))
      rescue
        {}
      end

      def self.guardar(d, email_login = nil)
        @access = d['access_token']
        @expira = Time.now + d['expires_in'].to_i - 60
        Sketchup.write_default(PREF, 'login_refresh', d['refresh_token'].to_s)
        em = email_login || (d['user'] && d['user']['email'])
        Sketchup.write_default(PREF, 'login_email', em.to_s) if em
      end

      def self.post_token(tipo, corpo, &bloco)
        req = Sketchup::Http::Request.new("#{SB_URL}/auth/v1/token?grant_type=#{tipo}", Sketchup::Http::POST)
        req.headers = cabecalhos.merge('Content-Type' => 'application/json')
        req.body = JSON.generate(corpo)
        segurar(req)
        req.start do |_r, resp|
          cod = resp ? resp.status_code.to_i : 0
          bloco.call(cod, resp ? ler_json(resp.body) : {})
        end
      rescue => e
        puts "[MAVIC Executivo] Erro de conexão no login: #{e.message}"
        bloco.call(0, {})
      end

      # bloco.call(ok, mensagem_de_erro)
      def self.entrar(email, senha, &bloco)
        post_token('password', { 'email' => email.to_s.strip, 'password' => senha.to_s }) do |cod, d|
          if cod == 200 && d['access_token']
            guardar(d, email.to_s.strip.downcase)
            bloco.call(true, nil)
          elsif cod.zero?
            bloco.call(false, 'Sem conexão com o servidor. Confira a internet e tente de novo.')
          elsif [400, 401, 422].include?(cod)
            bloco.call(false, 'E-mail ou senha incorretos.')
          elsif cod == 429
            bloco.call(false, 'Muitas tentativas. Aguarde um pouco e tente de novo.')
          else
            bloco.call(false, "Não foi possível entrar (erro #{cod}).")
          end
        end
      end

      # Entrega um token de acesso válido: bloco.call(token) ou bloco.call(nil)
      def self.com_token(&bloco)
        return bloco.call(nil) unless logado?
        return bloco.call(@access) if @access && @expira && Time.now < @expira
        post_token('refresh_token', { 'refresh_token' => refresh_token }) do |cod, d|
          if cod == 200 && d['access_token']
            guardar(d)
            bloco.call(@access)
          else
            # Token recusado (conta removida, senha trocada, sessão encerrada): pede login de novo.
            # Sem internet (cod 0) ou servidor fora do ar (5xx): mantém o login e só não fala com o site agora.
            if [400, 401, 403].include?(cod)
              sair
              Sketchup.status_text = 'MAVIC Executivo: a sessão expirou. Entre de novo para receber atualizações.'
            end
            bloco.call(nil)
          end
        end
      end
    end
  end
end
