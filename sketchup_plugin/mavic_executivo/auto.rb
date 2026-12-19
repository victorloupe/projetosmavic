# encoding: UTF-8

module MAVIC
  module Executivo
    # Atualização automática das cenas e cortes: quando um móvel muda (peça nova, porta remarcada,
    # corte movido, móvel esticado…) o executivo dele é refeito sozinho, sem clicar em "Gerar".
    #
    # Cuidados:
    # - espera o usuário parar de mexer (alguns segundos sem alterações);
    # - não roda com o usuário dentro de um grupo nem com uma ferramenta de desenho no meio do uso;
    # - a atualização entra na mesma operação da edição (Ctrl+Z desfaz as duas juntas);
    # - móveis cujas cenas foram limpas de propósito ficam de fora até gerar de novo.
    module AutoCenas
      CHAVE  = 'MAVIC_Executivo'.freeze
      ATRASO = 1.8   # segundos sem alterações antes de atualizar
      ESPERA = 2.0   # nova tentativa quando o usuário ainda está editando
      SELECAO = 21022
      FERRAMENTAS_LIVRES = /Selection|Camera|Orbit|Pan|Zoom/i.freeze

      def self.ligado?
        Sketchup.read_default(CHAVE, 'auto_cenas', true) ? true : false
      end

      def self.ligar(valor)
        Sketchup.write_default(CHAVE, 'auto_cenas', valor ? true : false)
        @feitos_sem_edicao = nil
        agendar(0.3)
      end

      # Suspende a atualização enquanto o próprio plugin gera o caderno ou "Gerar tudo"
      def self.pausar
        @pausa = (@pausa || 0) + 1
        yield
      ensure
        @pausa = [(@pausa || 1) - 1, 0].max
        @ignorar_ate = Time.now + 0.8
      end

      def self.pausado?
        (@pausa || 0) > 0 || @executando || (@ignorar_ate && Time.now < @ignorar_ate)
      end

      class ObservadorModelo < Sketchup::ModelObserver
        def onTransactionCommit(_m)
          AutoCenas.houve_edicao
        end

        def onActivePathChanged(_m)
          AutoCenas.agendar(0.6)
        end
      end

      class ObservadorApp < Sketchup::AppObserver
        def onNewModel(m)
          AutoCenas.observar(m)
        end

        def onOpenModel(m)
          AutoCenas.observar(m)
        end

        def onActivateModel(m)
          AutoCenas.observar(m)
        end
      end

      def self.iniciar
        return if @app
        @app = ObservadorApp.new
        Sketchup.add_observer(@app)
        observar(Sketchup.active_model)
      end

      def self.observar(m)
        return unless m
        @observados ||= {}
        return if @observados[m.object_id]
        @obs ||= ObservadorModelo.new
        m.add_observer(@obs)
        @observados[m.object_id] = true
      rescue StandardError => e
        puts "[MAVIC Executivo] Atualização automática: #{e.message}"
      end

      def self.houve_edicao
        return if pausado?
        @feitos_sem_edicao = nil
        agendar
      end

      def self.agendar(atraso = ATRASO)
        return if pausado?
        @seq = (@seq || 0) + 1
        seq = @seq
        UI.start_timer(atraso, false) { verificar if seq == @seq }
      end

      # Usuário no meio de uma edição: dentro de um grupo ou com ferramenta de desenho / do plugin ativa
      def self.editando?(m)
        return true if m.active_path && !m.active_path.empty?
        t = m.tools
        return false if t.active_tool_id == SELECAO
        nome = t.active_tool_name.to_s
        !(nome =~ FERRAMENTAS_LIVRES)
      rescue StandardError
        false
      end

      def self.nome(mv)
        mv.get_attribute(Marcenaria::DICT_MOVEL, 'nome').to_s
      end

      # Móveis com cenas faltando ou desatualizadas (nomes repetidos ficam de fora: as cenas colidiriam)
      def self.pendentes(m)
        moveis = Marcenaria.buscar_moveis(m.entities)
        nomes = moveis.map { |mv| nome(mv) }
        repetidos = nomes.select { |n| nomes.count(n) > 1 }.uniq
        pend = moveis.select do |mv|
          next false if repetidos.include?(nome(mv))
          next false unless Marcenaria.auto_elegivel?(mv)
          next false if @feitos_sem_edicao && @feitos_sem_edicao.include?(mv.persistent_id)
          Marcenaria.desatualizado?(mv)
        end
        [pend, repetidos]
      end

      def self.verificar
        m = Sketchup.active_model
        return unless m && defined?(Sessao) && Sessao.logado?
        return if pausado?
        if ligado? && editando?(m)
          avisar_painel('estado' => 'esperando')
          @seq = (@seq || 0) + 1
          seq = @seq
          UI.start_timer(ESPERA, false) { verificar if seq == @seq }
          return
        end
        pend, repetidos = pendentes(m)
        if pend.empty? || !ligado?
          avisar_painel('estado' => pend.empty? ? 'ok' : 'desligado',
                        'desatualizados' => pend.map(&:persistent_id), 'repetidos' => repetidos)
          return
        end
        executar(m, pend, repetidos)
      rescue StandardError => e
        puts "[MAVIC Executivo] Atualização automática: #{e.message}\n#{(e.backtrace || []).first(4).join("\n")}"
      end

      def self.executar(m, pend, repetidos)
        @executando = true
        feitos = []
        avisar_painel('estado' => 'atualizando', 'nomes' => pend.map { |mv| nome(mv) })
        opts = Marcenaria.opcoes_geracao.merge('cenas' => true, 'silencioso' => true, 'auto' => true)
        pend.each do |mv|
          next unless mv.valid?
          feitos << nome(mv) if Marcenaria.gerar(opts, mv)
        end
        # se algo continuar "desatualizado" logo depois de refazer, não tenta de novo até a próxima edição
        @feitos_sem_edicao = pend.select(&:valid?).map(&:persistent_id)
        Sketchup.status_text = "MAVIC Executivo: cenas atualizadas (#{feitos.join(', ')})" unless feitos.empty?
      ensure
        @executando = false
        @ignorar_ate = Time.now + 0.8
        avisar_painel('estado' => 'ok', 'feitos' => feitos || [], 'repetidos' => repetidos || [], 'desatualizados' => [])
        Painel.enviar_estado if defined?(Painel) && Painel.visivel? && feitos && !feitos.empty?
      end

      def self.avisar_painel(d)
        return unless defined?(Painel) && Painel.visivel?
        Painel.enviar('receberAuto', d.merge('ligado' => ligado?))
      rescue StandardError
        nil
      end
    end
  end
end
