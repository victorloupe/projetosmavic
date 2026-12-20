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
          width: 424, height: 760, min_width: 350, min_height: 480,
          style: UI::HtmlDialog::STYLE_DIALOG
        )
        @dlg.set_file(File.join(PASTA, 'ui', 'painel.html'))
        registrar(@dlg)
        observar_app
        observar_selecao
        @dlg.show
      end

      class ObservadorSelecao < Sketchup::SelectionObserver
        def onSelectionBulkChange(_sel)
          Painel.agendar_selecao
        end

        def onSelectionCleared(_sel)
          Painel.agendar_selecao
        end
      end

      # Vigia mudanças no modelo para avisar que a prévia do caderno ficou desatualizada
      class ObservadorModelo < Sketchup::ModelObserver
        def onTransactionCommit(_m)
          Painel.modelo_mudou
        end

        def onTransactionUndo(_m)
          Painel.modelo_mudou
        end

        def onTransactionRedo(_m)
          Painel.modelo_mudou
        end
      end

      def self.modelo_mudou
        return unless @previa_mostrada && !@previa_ocupada && visivel?
        @previa_mostrada = false
        enviar('previaDesatualizada', true)
      rescue StandardError
        nil
      end

      def self.agendar_selecao
        Bolinhas.ao_mudar_selecao(Sketchup.active_model) if defined?(Bolinhas) && Bolinhas.respond_to?(:ao_mudar_selecao)
        return unless visivel?
        @sel_timer_seq = (@sel_timer_seq || 0) + 1
        seq = @sel_timer_seq
        UI.start_timer(0.08, false) do
          enviar_selecao if seq == @sel_timer_seq && visivel?
        end
      end

      class ObservadorApp < Sketchup::AppObserver
        def onNewModel(_model)
          Painel.ao_trocar_modelo
        end

        def onOpenModel(_model)
          Painel.ao_trocar_modelo
        end
      end

      def self.observar_app
        return if @app_obs
        @app_obs = ObservadorApp.new
        Sketchup.add_observer(@app_obs)
      end

      def self.ao_trocar_modelo
        observar_selecao
        UI.start_timer(0.2, false) { enviar_estado if visivel? }
      end

      def self.observar_selecao
        @observados ||= {}
        @obs ||= ObservadorSelecao.new
        m = Sketchup.active_model
        return unless m
        return if @observados[m.guid]
        m.selection.add_observer(@obs)
        @obs_modelo ||= ObservadorModelo.new
        m.add_observer(@obs_modelo)
        @observados[m.guid] = true
      end

      def self.dados_selecao
        m = Sketchup.active_model
        moveis = m ? Marcenaria.buscar_moveis(m.entities) : []
        movel = Marcenaria.movel_da_selecao
        marcadas = (defined?(Bolinhas) && movel) ? Bolinhas.listar_marcadas(movel) : []
        contagem =
          if movel
            h = Hash.new(0)
            marcadas.each { |it| h[it['f']] += 1 }
            h
          elsif defined?(Bolinhas)
            Bolinhas.contagem(nil, moveis)
          else
            {}
          end
        Marcenaria.info_selecao(moveis).merge(
          'alvo' => Prancha.info_alvo,
          'imovel' => Pontos.info_imovel,
          'tem_selecao' => m ? !m.selection.empty? : false,
          'contagem' => contagem,
          'marcadas' => marcadas
        )
      end

      def self.enviar_selecao
        return unless visivel?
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
        observar_selecao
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
               'auto' => defined?(AutoCenas) ? AutoCenas.ligado? : false,
               'ger' => Marcenaria.opcoes_geracao,
               'limpeza' => defined?(Limpeza) ? Limpeza.resumo : {},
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

      # Depois de atualizar: re-registra callbacks novos e recarrega o HTML do painel aberto
      def self.recarregar_html
        return unless visivel?
        registrar(@dlg)
        @dlg.set_file(File.join(PASTA, 'ui', 'painel.html'))
      end

      def self.enviar_pontos
        enviar('receberPontos', Pontos.lista)
        enviar('receberLimpeza', Limpeza.resumo) if defined?(Limpeza)
      end

      def self.ferramenta(nome)
        enviar('ferramenta', nome)
      end

      def self.tags
        m = Sketchup.active_model
        base = [Pontos::TAG_ELET, Pontos::TAG_HID, Pontos::TAG_ETQ]
        extras = (Marcenaria::TAGS_PECAS + Marcenaria::TAGS_GERADAS).select { |n| m.layers[n] }
        (base + extras).map do |n|
          t = m.layers[n]
          { 'nome' => n, 'visivel' => t ? t.visible? : true, 'grupo' => base.include?(n) ? 'pontos' : 'marcenaria' }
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
        dlg.add_action_callback('irInicio') { |_c| AutoCenas.pausar { Marcenaria.ir_inicio } }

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

        dlg.add_action_callback('bolinhasCfg') { |_c, txt| Bolinhas.salvar_cfg(json(txt)) if defined?(Bolinhas) }

        dlg.add_action_callback('selecionarFuncao') do |_c, funcao|
          Bolinhas.selecionar(funcao.to_s) if defined?(Bolinhas)
          enviar_selecao
        end

        dlg.add_action_callback('selecionarPeca') do |_c, pid|
          Bolinhas.selecionar_peca(pid) if defined?(Bolinhas)
          enviar_selecao
        end

        dlg.add_action_callback('desmarcarPeca') do |_c, pid|
          Bolinhas.desmarcar_peca(pid) if defined?(Bolinhas)
          enviar_selecao
        end

        dlg.add_action_callback('inverterPorta') do |_c, pid|
          Bolinhas.inverter_porta(pid) if defined?(Bolinhas)
          enviar_selecao
        end

        dlg.add_action_callback('limparSelecao') do |_c|
          Bolinhas.limpar_selecao if defined?(Bolinhas)
          enviar_selecao
        end

        dlg.add_action_callback('desmarcarTodasPecas') do |_c|
          Bolinhas.desmarcar_todas(Marcenaria.movel_da_selecao) if defined?(Bolinhas)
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

        # ---- imóvel / ambiente para plantas elétrica e hidráulica ----
        dlg.add_action_callback('definirImovel') do |_c, txt|
          Pontos.definir_imovel(json(txt))
          enviar_estado
        end

        dlg.add_action_callback('localizarImovel') { |_c| Pontos.localizar_imovel }

        dlg.add_action_callback('alternarCorteTrabalho') do |_c|
          Pontos.alternar_corte_trabalho
          enviar_selecao
        end

        dlg.add_action_callback('gerarCenaPlanta') do |_c, cat|
          m = Sketchup.active_model
          m.start_operation("MAVIC - Planta #{cat}", true)
          nomes = PontosCenas.criar(cat.to_s, false, Prancha.config['inverter_cortes'])
          m.commit_operation
          if nomes.any? && m.pages[nomes.first]
            m.pages.selected_page = m.pages[nomes.first]
          end
          enviar_estado
        end

        # ---- marcenaria ----
        dlg.add_action_callback('selecao') { |_c| observar_selecao; enviar_selecao }

        dlg.add_action_callback('definirMovel') do |_c, txt|
          Marcenaria.definir_movel(json(txt))
          enviar_estado
        end

        dlg.add_action_callback('configMovel') do |_c, txt|
          Marcenaria.configurar_movel(json(txt))
          enviar_estado
        end

        dlg.add_action_callback('localizarMovel') do |_c, pid|
          Marcenaria.localizar_movel(pid)
          enviar_selecao
        end

        dlg.add_action_callback('marcar') do |_c, funcao|
          Marcenaria.marcar(funcao.to_s)
          Bolinhas.sujar(Sketchup.active_model) if defined?(Bolinhas)
          enviar_selecao
        end

        dlg.add_action_callback('pincelMarcar') do |_c, funcao|
          Sketchup.active_model.select_tool(FerramentaMarcar.new(funcao.to_s))
        end

        dlg.add_action_callback('pedirLimpeza') do |_c|
          enviar('receberLimpeza', Limpeza.resumo) if defined?(Limpeza)
        end

        # Placa "FRENTE" no 3D enquanto escolhe o lado da frente ({pid, frente}; vazio limpa)
        dlg.add_action_callback('previaFrente') do |_c, txt|
          d = (json(txt) rescue {}) || {}
          m = Sketchup.active_model
          ent = nil
          if d['frente']
            ent = (d['pid'] && !d['pid'].to_s.empty?) ? Marcenaria.por_pid(d['pid']) : nil
            ent ||= m.selection.to_a.find { |e| Marcenaria.inst?(e) }
          end
          Bolinhas.previa_frente(m, ent, d['frente']) if defined?(Bolinhas) && Bolinhas.disponivel?
        end

        dlg.add_action_callback('definirFrente3d') do |_c, pid|
          mv = (pid && !pid.to_s.empty?) ? Marcenaria.por_pid(pid) : nil
          Sketchup.active_model.select_tool(FerramentaFrente.new(mv))
        end

        dlg.add_action_callback('posicionarCorte3d') do |_c, txt|
          d = json(txt) rescue {}
          mv = (d['pid'] && !d['pid'].to_s.empty?) ? Marcenaria.por_pid(d['pid']) : Marcenaria.movel_da_selecao
          qual = d['qual'].to_s.downcase == 'b' ? 'b' : 'a'
          if mv
            Sketchup.active_model.select_tool(FerramentaCorte.new(mv, qual, d['dir']))
          else
            UI.messagebox('Selecione um móvel primeiro para posicionar o corte.')
          end
        end

        dlg.add_action_callback('salvarLayoutCustom') do |_c, txt|
          Prancha.salvar_config('layout_custom' => json(txt))
        end

        dlg.add_action_callback('lerMateriais') do |_c, txt|
          opts = (txt && !txt.to_s.empty?) ? (json(txt) rescue {}) : {}
          so_marcadas = opts.key?('so_marcadas') ? (opts['so_marcadas'] ? true : false) : true
          lista = Marcenaria.lista_materiais(Marcenaria.movel_da_selecao, so_marcadas: so_marcadas)
          if lista
            enviar('receberMateriais', lista)
          elsif !opts['auto']
            UI.messagebox('Selecione o móvel ou entre nele para ler os materiais.')
          end
        end

        dlg.add_action_callback('salvarMateriais') do |_c, txt|
          Marcenaria.salvar_materiais(json(txt))
        end

        dlg.add_action_callback('gerar') do |_c, txt|
          d = json(txt)
          Marcenaria.salvar_opcoes_geracao(d)
          AutoCenas.pausar { Marcenaria.gerar(d) }
          enviar_estado
        end

        dlg.add_action_callback('salvarOpcoesGer') do |_c, txt|
          Marcenaria.salvar_opcoes_geracao(json(txt))
        end

        # liga/desliga a atualização automática das cenas
        dlg.add_action_callback('autoCenas') do |_c, valor|
          AutoCenas.ligar(valor.to_s == 'true')
          enviar_estado
        end

        # "Gerar tudo": cenas e cortes de todos os móveis (e plantas de pontos) de uma vez
        dlg.add_action_callback('gerarTudo') do |_c, txt|
          opts = (txt && !txt.to_s.empty?) ? (json(txt) rescue {}) : {}
          res = Prancha.gerar_tudo(opts)
          enviar_estado
          enviar('receberGerarTudo', res)
        end

        # ---- limpeza ----
        dlg.add_action_callback('limpar') do |_c, modo|
          Limpeza.executar(modo.to_s)
          enviar_estado
        end

        dlg.add_action_callback('limparMovel') do |_c, txt|
          d = json(txt) rescue {}
          mv = d['pid'] ? Marcenaria.por_pid(d['pid']) : Marcenaria.movel_da_selecao
          Limpeza.limpar_movel(mv, desmarcar: d['desmarcar'] ? true : false)
          enviar_estado
        end

        # ---- caderno ----
        dlg.add_action_callback('gerarPrancha') do |_c, txt|
          Prancha.gerar(json(txt))
          enviar_estado
        end

        # grava os campos do caderno (capa, renders…) sem gerar nada
        dlg.add_action_callback('salvarCaderno') do |_c, txt|
          Prancha.salvar_config(json(txt))
        end

        # renders: 'arquivo' (uma imagem) ou 'pasta' (todas as imagens da pasta)
        dlg.add_action_callback('adicionarRenders') do |_c, modo|
          lista = Prancha.adicionar_renders(modo)
          enviar('receberRenders', lista)
        end

        dlg.add_action_callback('escolherFotoCapa') do |_c|
          Prancha.escolher_foto_capa
          enviar('receberCaderno', Prancha.config)
        end

        # imagem colada (Ctrl+V) ou arrastada: chega em pedaços {id, i, n, alvo, nome, dados}
        dlg.add_action_callback('imagemParte') do |_c, txt|
          d = json(txt)
          @partes ||= {}
          pc = (@partes[d['id']] ||= [])
          pc[d['i'].to_i] = d['dados'].to_s
          next unless pc.compact.size == d['n'].to_i
          @partes.delete(d['id'])
          res = Prancha.receber_imagem(d['alvo'], d['nome'], pc.join)
          enviar('receberImagemSalva', res.merge('alvo' => d['alvo'], 'cfg' => Prancha.config))
        end

        dlg.add_action_callback('previa') do |_c, txt|
          @previa_ocupada = true
          begin
            res = nil
            AutoCenas.pausar { res = Prancha.previa(json(txt)) }
          ensure
            # as trocas de cena da captura só terminam depois; espera um pouco antes de voltar a vigiar
            UI.start_timer(1.0, false) { @previa_ocupada = false; @previa_mostrada = true }
          end
          enviar('receberPrevia', res)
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
