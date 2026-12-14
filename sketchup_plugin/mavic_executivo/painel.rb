# encoding: UTF-8
require 'json'

module MAVIC
  module Executivo
    module Painel
      def self.abrir
        abrir_painel
      rescue StandardError, ScriptError => e
        puts "[MAVIC Executivo] Erro ao abrir o painel: #{e.class}: #{e.message}\n#{(e.backtrace || []).first(5).join("\n")}"
        UI.messagebox("Não foi possível abrir o MAVIC Executivo:\n#{e.message}\n\nFeche e abra o SketchUp. Se continuar, mande um print desta mensagem.")
      end

      def self.abrir_painel
        Bolinhas.aplicar(Sketchup.active_model) if defined?(Bolinhas)
        unless Sessao.logado?
          Login.abrir { Painel.abrir }
          return
        end
        if @dlg && @dlg.visible?
          @dlg.bring_to_front
          return
        end
        @dlg = UI::HtmlDialog.new(
          dialog_title: 'MAVIC Executivo',
          preferences_key: 'MAVIC_Executivo_Painel',
          scrollable: true, resizable: true,
          width: 380, height: 680, min_width: 320, min_height: 420,
          style: UI::HtmlDialog::STYLE_DIALOG
        )
        @dlg.set_file(File.join(PASTA, 'ui', 'painel.html'))
        registrar(@dlg)
        observar_selecao
        @dlg.show
      end

      class ObservadorSelecao < Sketchup::SelectionObserver
        def onSelectionBulkChange(_sel)
          Painel.enviar_selecao
        end

        def onSelectionCleared(_sel)
          Painel.enviar_selecao
        end
      end

      def self.observar_selecao
        @observados ||= {}
        @obs ||= ObservadorSelecao.new
        m = Sketchup.active_model
        return if @observados[m.guid]
        m.selection.add_observer(@obs)
        @observados[m.guid] = true
      end

      def self.dados_selecao
        Marcenaria.info_selecao.merge('alvo' => Prancha.info_alvo,
                                      'contagem' => defined?(Bolinhas) ? Bolinhas.contagem(Marcenaria.movel_da_selecao) : {})
      end

      def self.enviar_selecao
        enviar('receberSelecao', dados_selecao)
      end

      def self.visivel?
        @dlg && @dlg.visible?
      end

      def self.enviar(funcao, dados)
        return unless visivel?
        @dlg.execute_script("#{funcao}(#{JSON.generate(dados)})")
      end

      def self.enviar_estado
        tipos = Biblioteca::TIPOS.map do |k, t|
          [k, { 'nome' => t['nome'], 'sigla' => t['sigla'], 'cat' => t['cat'], 'cor' => t['cor'], 'forma' => t['forma'] }]
        end.to_h
        enviar('receberEstado',
               'bib' => Biblioteca.carregar,
               'tipos' => tipos,
               'cfg' => Pontos.config,
               'pontos' => Pontos.lista,
               'tags' => tags,
               'funcoes' => Marcenaria::FUNCOES,
               'selecao' => dados_selecao,
               'bolinhas' => defined?(Bolinhas) ? Bolinhas.cfg : {},
               'bolinhasOk' => defined?(Bolinhas) ? Bolinhas.disponivel? : false,
               'prancha' => Prancha.config,
               'layout' => Prancha.disponivel?,
               'versao' => VERSION,
               'email' => Sessao.email,
               'novaVersao' => (defined?(Atualizador) ? Atualizador.nova_versao : nil))
      end

      def self.fechar
        @dlg.close if visivel?
      end

      def self.avisar_versao
        enviar('receberVersao', 'versao' => VERSION, 'novaVersao' => Atualizador.nova_versao)
      end

      # Depois de atualizar: recarrega a tela do painel aberto com os arquivos novos
      def self.recarregar_html
        return unless visivel?
        @dlg.set_file(File.join(PASTA, 'ui', 'painel.html'))
      end

      def self.enviar_pontos
        enviar('receberPontos', Pontos.lista)
      end

      def self.ferramenta(nome)
        enviar('ferramenta', nome)
      end

      def self.tags
        [Pontos::TAG_ELET, Pontos::TAG_HID, Pontos::TAG_ETQ].map do |n|
          t = Sketchup.active_model.layers[n]
          { 'nome' => n, 'visivel' => t ? t.visible? : true }
        end
      end

      def self.json(txt)
        JSON.parse(txt.to_s)
      end

      def self.registrar(dlg)
        dlg.add_action_callback('pronto') { |_c| enviar_estado }

        dlg.add_action_callback('inserir') do |_c, txt|
          preset = json(txt)
          Sketchup.active_model.select_tool(FerramentaPonto.new(preset))
        end

        dlg.add_action_callback('sairFerramenta') { |_c| Sketchup.active_model.select_tool(nil) }

        dlg.add_action_callback('salvarBiblioteca') do |_c, txt|
          Biblioteca.salvar(json(txt))
        end

        dlg.add_action_callback('restaurarBiblioteca') do |_c|
          Biblioteca.restaurar
          enviar_estado
        end

        dlg.add_action_callback('salvarConfig') do |_c, txt|
          Pontos.salvar_config(json(txt))
        end

        dlg.add_action_callback('atualizar') { |_c| enviar_estado }

        dlg.add_action_callback('verificarAtualizacao') { |_c| Atualizador.verificar_manual }
        dlg.add_action_callback('sair') { |_c| Login.sair }

        dlg.add_action_callback('bolinhasCfg') { |_c, txt| Bolinhas.salvar_cfg(json(txt)) }

        dlg.add_action_callback('selecionarFuncao') do |_c, funcao|
          Bolinhas.selecionar(funcao.to_s)
          enviar_selecao
        end

        dlg.add_action_callback('localizar') { |_c, pid| Pontos.localizar(pid) }

        dlg.add_action_callback('editar') do |_c, txt|
          d = json(txt)
          g = Pontos.por_pid(d['pid'])
          Pontos.atualizar(g, d['itens']) if g
          enviar_pontos
        end

        dlg.add_action_callback('excluir') do |_c, pid|
          Pontos.excluir(pid)
          enviar_pontos
        end

        dlg.add_action_callback('exportarCsv') { |_c| Pontos.exportar_csv }

        # ---- marcenaria ----
        dlg.add_action_callback('selecao') { |_c| observar_selecao; enviar_selecao }

        dlg.add_action_callback('definirMovel') do |_c, txt|
          Marcenaria.definir_movel(json(txt))
          enviar_selecao
        end

        dlg.add_action_callback('configMovel') do |_c, txt|
          Marcenaria.configurar_movel(json(txt))
          enviar_selecao
        end

        dlg.add_action_callback('marcar') do |_c, funcao|
          Marcenaria.marcar(funcao.to_s)
          enviar_selecao
        end

        dlg.add_action_callback('lerMateriais') do |_c|
          lista = Marcenaria.lista_materiais
          if lista
            enviar('receberMateriais', lista)
          else
            UI.messagebox('Selecione o móvel ou entre nele para ler os materiais.')
          end
        end

        dlg.add_action_callback('salvarMateriais') do |_c, txt|
          Marcenaria.salvar_materiais(json(txt))
        end

        dlg.add_action_callback('gerar') do |_c, txt|
          Marcenaria.gerar(json(txt))
          enviar_selecao
        end

        dlg.add_action_callback('gerarPrancha') do |_c, txt|
          Prancha.gerar(json(txt))
          enviar_selecao
        end

        dlg.add_action_callback('previa') do |_c, txt|
          enviar('receberPrevia', Prancha.previa(json(txt)))
        end

        dlg.add_action_callback('irCena') { |_c, nome| Prancha.ir_cena(nome) }

        dlg.add_action_callback('alternarTag') do |_c, txt|
          d = json(txt)
          Pontos.alternar_tag(d['nome'], d['visivel'])
        end
      end
    end
  end
end
