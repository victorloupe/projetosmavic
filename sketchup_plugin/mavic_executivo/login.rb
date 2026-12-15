# encoding: UTF-8
require 'json'

module MAVIC
  module Executivo
    module Login
      # Abre a tela de login; depois de entrar, roda o bloco (ex.: abrir o painel)
      def self.abrir(&depois)
        @depois = depois
        if @dlg && @dlg.visible?
          @dlg.bring_to_front
          return
        end
        @dlg = UI::HtmlDialog.new(
          dialog_title: 'MAVIC Executivo - Entrar',
          preferences_key: 'MAVIC_Executivo_Login',
          scrollable: false, resizable: false,
          width: 360, height: 450,
          style: UI::HtmlDialog::STYLE_DIALOG
        )
        @dlg.set_file(File.join(PASTA, 'ui', 'login.html'))
        @dlg.add_action_callback('pronto') do |_c|
          @dlg.execute_script("iniciar(#{JSON.generate('email' => Sessao.email, 'versao' => VERSION)})")
        end
        @dlg.add_action_callback('entrar') do |_c, txt|
          d = JSON.parse(txt.to_s) rescue {}
          Sessao.entrar(d['email'], d['senha']) do |ok, erro|
            if ok
              fechar_e_seguir
            else
              @dlg.execute_script("erro(#{JSON.generate(erro.to_s)})") if @dlg && @dlg.visible?
            end
          end
        end
        @dlg.add_action_callback('cancelar') { |_c| @dlg.close }
        @dlg.center
        @dlg.show
      end

      def self.fechar_e_seguir
        @dlg.close if @dlg
        depois = @depois
        @depois = nil
        Sketchup.status_text = "MAVIC Executivo: conectado como #{Sessao.email}."
        UI.start_timer(0.1, false) do
          depois.call if depois
          Atualizador.apos_login
        end
      end

      def self.sair
        return unless Sessao.logado?
        return unless UI.messagebox("Sair da conta #{Sessao.email}?\n\nPara usar o plugin de novo será preciso entrar.", MB_YESNO) == IDYES
        Sessao.sair
        Painel.fechar if Painel.respond_to?(:fechar)
        Sketchup.status_text = 'MAVIC Executivo: você saiu da conta.'
      end
    end
  end
end
