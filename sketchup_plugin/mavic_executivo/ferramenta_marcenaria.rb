# encoding: UTF-8

module MAVIC
  module Executivo
    # Ferramenta Pincel 3D inteligente:
    # - Clique direto nas peças de qualquer móvel definido (sem precisar dar duplo clique).
    # - Modo "porta_auto": detecta automaticamente dobradiça esquerda/direita pela posição do mouse
    #   na face da porta e mostra o triângulo de abertura AO VIVO antes de clicar!
    # - Auto-sobe acima de puxadores/detalhes pequenos para selecionar a porta inteira.
    # - Tab ou ↑/↓ ajusta o nível do grupo (subpeça ↔ porta ↔ módulo).
    # - Espaço (ou R) inverte o lado da dobradiça (esq ↔ dir).
    # - Botão direito abre menu rápido com todos os tipos direto sobre a peça.
    class FerramentaMarcar
      def initialize(funcao, movel = nil)
        @funcao = funcao.to_s
        @movel_alvo = movel
        @peca = nil
        @tr = nil
        @movel_hit = nil
        @tr_movel = nil
        @hit_pt = nil
        @niveis = []
        @idx_nivel = 0
        @offset_nivel = 0
        @path_sig = nil
        @shift = false
        @inverter_lado = false
        @ip = Sketchup::InputPoint.new
      end

      # Função real que será gravada no clique atual (resolve porta_auto → porta_esq / porta_dir)
      def funcao_efetiva
        return @funcao unless @funcao == 'porta_auto'
        lado = detectar_lado_porta
        lado = (lado == 'porta_esq' ? 'porta_dir' : 'porta_esq') if @inverter_lado
        lado
      end

      def detectar_lado_porta
        return 'porta_esq' unless @bb_loc && !@bb_loc.empty? && @qi_mv && @hit_pt
        pt_loc = @hit_pt.transform(@qi_mv)
        xm = (@bb_loc.min.x + @bb_loc.max.x) / 2.0
        pt_loc.x <= xm ? 'porta_esq' : 'porta_dir'
      rescue StandardError
        'porta_esq'
      end

      def cor_funcao(fn = funcao_efetiva)
        if fn == 'limpar'
          Sketchup::Color.new(120, 115, 108)
        elsif fn == 'ignorar'
          Sketchup::Color.new(183, 121, 31)
        elsif defined?(Bolinhas) && Bolinhas::ESTILO[fn]
          Sketchup::Color.new(*Bolinhas::ESTILO[fn][0])
        else
          Sketchup::Color.new(146, 98, 58)
        end
      end

      def rotulo_funcao(fn = funcao_efetiva)
        return 'Limpar marcação' if fn == 'limpar'
        return 'Porta de abrir (auto)' if fn == 'porta_auto'
        return 'Ignorar bloco' if fn == 'ignorar'
        info = Marcenaria::FUNCOES[fn]
        info ? info['nome'] : fn
      end

      def rotulo_curto(fn = funcao_efetiva)
        return 'Limpar' if fn == 'limpar'
        return 'Ignorar bloco' if fn == 'ignorar'
        return Bolinhas::ESTILO[fn][2] if defined?(Bolinhas) && Bolinhas::ESTILO[fn]
        rotulo_funcao(fn)
      end

      def activate
        atualizar_status
        Painel.ferramenta("Marcando: #{rotulo_curto(@funcao == 'porta_auto' ? 'porta_auto' : @funcao)}")
      end

      def deactivate(view)
        view.invalidate
        Painel.ferramenta(nil)
      end

      def resume(view)
        atualizar_status
        view.invalidate
      end

      def onCancel(_reason, _view)
        Sketchup.active_model.select_tool(nil)
      end

      # Ctrl no Windows chega como COPY_MODIFIER_KEY ou VK_CONTROL (17); no Mac é Option
      def self.tecla_ctrl?(key)
        (defined?(COPY_MODIFIER_KEY) && key == COPY_MODIFIER_KEY) || key == 17
      end

      def onKeyDown(key, _repeat, _flags, view)
        # segurar a tecla gera repetições: cada toque vale uma vez só (senão inverte e desinverte em seguida)
        @presas ||= {}
        return true if @presas[key] && key != CONSTRAIN_MODIFIER_KEY
        @presas[key] = true
        if key == CONSTRAIN_MODIFIER_KEY
          @shift = true
          recalcular_nivel
          atualizar_status
          view.invalidate
          return false
        elsif key == 9 || (defined?(VK_UP) && key == VK_UP) # Tab ou Seta Cima: sobe para o grupo pai
          ajustar_nivel(-1, view)
          return true
        elsif defined?(VK_DOWN) && key == VK_DOWN # Seta Baixo: desce para subpeça
          ajustar_nivel(1, view)
          return true
        elsif FerramentaMarcar.tecla_ctrl?(key) ||
              (defined?(VK_LEFT) && key == VK_LEFT) ||
              (defined?(VK_RIGHT) && key == VK_RIGHT) # Ctrl ou ←/→: inverte lado da dobradiça
          inverter_dobradica(view)
          return true
        end
        false
      end

      def onKeyUp(key, _repeat, _flags, view)
        (@presas ||= {}).delete(key)
        if key == CONSTRAIN_MODIFIER_KEY
          @shift = false
          recalcular_nivel
          atualizar_status
          view.invalidate
        end
      end

      def ajustar_nivel(delta, view)
        return if @niveis.size <= 1
        base = indice_padrao
        atual = clamp_idx(base + @offset_nivel)
        novo = atual + delta
        # Tab cicla do topo de volta para a folha
        novo = @niveis.size - 1 if novo < 0
        novo = 0 if novo >= @niveis.size
        @offset_nivel = novo - base
        aplicar_indice(novo)
        atualizar_status
        view.invalidate
      end

      def inverter_dobradica(view)
        if @funcao == 'porta_esq'
          @funcao = 'porta_dir'
          Painel.ferramenta("Marcando: #{rotulo_curto(@funcao)}")
        elsif @funcao == 'porta_dir'
          @funcao = 'porta_esq'
          Painel.ferramenta("Marcando: #{rotulo_curto(@funcao)}")
        elsif @funcao == 'porta_auto'
          @inverter_lado = !@inverter_lado
        else
          return
        end
        atualizar_status
        view.invalidate
      end

      def atualizar_status
        if @funcao == 'porta_auto' || @funcao == 'porta_esq' || @funcao == 'porta_dir'
          Sketchup.status_text = "MAVIC Pincel [#{rotulo_curto}]: Aponte no lado da dobradiça e clique · Ctrl ou ←/→ inverte · Tab ou ↑/↓ ajusta grupo · Botão dir.: menu · Esc sai."
        elsif @funcao == 'ignorar'
          Sketchup.status_text = 'MAVIC Pincel [Ignorar]: Clique no bloco (planta, adega, TV) para ignorar inteiro · Tab/Shift ajusta nível · Esc sai.'
        elsif @funcao == 'eletro'
          Sketchup.status_text = 'MAVIC Pincel [Eletrodoméstico]: Clique no aparelho (geladeira, forno, cooktop...) · escolha se aparece nos desenhos ou só o nome no vão · Tab/↑↓ ajusta · Esc sai.'
        elsif @funcao == 'nomeada'
          Sketchup.status_text = 'MAVIC Pincel [Peça com nome]: Clique na peça e escreva o nome (banco, aparador, nicho...) · Tab/↑↓ ajusta peça/grupo · Esc sai.'
        elsif @funcao == 'decoracao'
          Sketchup.status_text = 'MAVIC Pincel [Decoração]: Clique no objeto (vaso, livro, quadro...) · sai das vistas e cortes, fica só na perspectiva · Tab/↑↓ ajusta peça/grupo · Esc sai.'
        else
          Sketchup.status_text = "MAVIC Pincel [#{rotulo_curto}]: Clique na peça · Tab/↑↓ ajusta peça/grupo · Botão direito: escolher tipo · Esc sai."
        end
      end

      def clamp_idx(i)
        [[i, 0].max, @niveis.size - 1].min
      end

      # Escolhe automaticamente o melhor nível dentro do móvel:
      # - "ignorar" pega o bloco externo (planta/adega/TV inteira).
      # - demais funções sobem acima de puxadores/detalhes pequenos, subgrupos redundantes
      #   e também preferem a instância externa de componentes repetidos (ex.: 2 portas iguais)
      #   para que cada porta possa ter dobradiça para um lado diferente!
      def indice_padrao
        return 0 if @niveis.empty?
        pegar_pai = (@funcao == 'ignorar') ? !@shift : @shift
        return 0 if pegar_pai

        # 1. Se algum nível já estiver marcado, dá prioridade a ele (facilita corrigir)
        idx_marc = @niveis.rindex { |e, _tr| e.get_attribute(Marcenaria::DICT_PECA, 'funcao') }
        return idx_marc if idx_marc

        # 2. Começa da folha mais interna e sobe inteligentemente para a peça real (porta/gaveta)
        idx = @niveis.size - 1
        mv_diag = (@movel_hit && @movel_hit.valid?) ? @movel_hit.definition.bounds.diagonal.to_f : 0.0
        while idx > 0
          e_atual, tr_atual = @niveis[idx]
          e_pai, tr_pai = @niveis[idx - 1]
          d_atual = diag_mundo(e_atual, tr_atual)
          d_pai = diag_mundo(e_pai, tr_pai)
          # Não sobe se o pai for praticamente o móvel inteiro (>= 82% da diagonal do móvel)
          break if mv_diag > 0 && d_pai >= mv_diag * 0.82
          pai_repetido = e_pai.definition && e_pai.definition.count_used_instances > 1
          # Sobe se:
          # - subpeça é detalhe pequeno (puxador, friso, vidro < 18cm ou < 35% do pai), OU
          # - subpeça tem quase o mesmo tamanho do pai (ex.: folha de MDF dentro do componente Porta), OU
          # - pai é um componente/grupo copiado de tamanho de peça (garante marcação independente por porta!)
          if d_atual < 180.mm.to_f ||
             (d_pai > 0 && d_atual < d_pai * 0.35 && d_pai < 1.6.m.to_f) ||
             (d_pai > 0 && d_atual >= d_pai * 0.82) ||
             (pai_repetido && d_pai < 1.8.m.to_f)
            idx -= 1
          else
            break
          end
        end
        idx
      end

      def diag_mundo(e, tr)
        db = e.definition.bounds
        return 0.0 if db.empty?
        bb = Geom::BoundingBox.new
        8.times { |i| bb.add(db.corner(i).transform(tr)) }
        bb.diagonal.to_f
      rescue StandardError
        0.0
      end

      def aplicar_indice(idx)
        return if @niveis.empty?
        @idx_nivel = clamp_idx(idx)
        @peca, @tr = @niveis[@idx_nivel]
        atualizar_cache_peca
      end

      def atualizar_cache_peca
        @q_mv = nil
        @qi_mv = nil
        @bb_loc = nil
        @dims_txt = ''
        return unless @peca && @peca.valid? && @tr && @movel_hit && @movel_hit.valid? && @tr_movel
        frente = @movel_hit.get_attribute(Marcenaria::DICT_MOVEL, 'frente') || '-y'
        @q_mv = @tr_movel * Marcenaria.quadro(frente)
        @qi_mv = @q_mv.inverse
        @bb_loc = Marcenaria.caixa(@peca, @qi_mv * @tr)
        # peça "de lado" (móvel em L): a prévia e a dobradiça usam o lado que a câmera está vendo
        if !@bb_loc.empty? && @bb_loc.width.to_f < @bb_loc.height.to_f * 0.5
          rw = X_AXIS.transform(@q_mv)
          rw.normalize!
          cam_dir = Sketchup.active_model.active_view.camera.direction
          n = (rw % cam_dir) > 0 ? rw.reverse : rw
          @q_mv = Marcenaria.quadro_por_normal(@q_mv, n)
          @qi_mv = @q_mv.inverse
          @bb_loc = Marcenaria.caixa(@peca, @qi_mv * @tr)
        end
        unless @bb_loc.empty?
          l = (@bb_loc.width.to_f * 2.54).round
          a = (@bb_loc.depth.to_f * 2.54).round
          @dims_txt = "#{l}×#{a} cm"
        end
      rescue StandardError
        @dims_txt = ''
      end

      def recalcular_nivel
        return if @niveis.empty?
        aplicar_indice(indice_padrao + @offset_nivel)
      end

      def escolher_alvo(view, x, y)
        ant_peca = @peca
        @peca = nil
        @tr = nil
        @movel_hit = nil
        @tr_movel = nil
        @hit_pt = nil
        @niveis = []

        @ip.pick(view, x, y)
        @hit_pt = @ip.valid? ? @ip.position : nil

        ph = view.pick_helper
        ph.do_pick(x, y)
        if ph.count.zero?
          @bb_loc = nil; @q_mv = nil; @qi_mv = nil; @dims_txt = ''
          return
        end

        ph.count.times do |i|
          path = ph.path_at(i)
          next unless path && !path.empty?
          idx_mv = path.index { |e| Marcenaria.inst?(e) && e.get_attribute(Marcenaria::DICT_MOVEL, 'nome') }
          next unless idx_mv
          mv = path[idx_mv]
          next if @movel_alvo && @movel_alvo.valid? && mv != @movel_alvo

          tr_acc = Geom::Transformation.new
          path[0..idx_mv].each { |e| tr_acc = tr_acc * e.transformation }
          tr_mv = tr_acc

          niveis = []
          tr_cur = tr_mv
          path[(idx_mv + 1)..-1].each do |e|
            next unless Marcenaria.inst?(e) && !Marcenaria.gerado?(e)
            tr_cur = tr_cur * e.transformation
            niveis << [e, tr_cur]
          end
          next if niveis.empty?

          sig = niveis.map { |e, _| e.object_id }
          @offset_nivel = 0 if sig != @path_sig
          @path_sig = sig

          @movel_hit = mv
          @tr_movel = tr_mv
          @niveis = niveis
          @idx_nivel = clamp_idx(indice_padrao + @offset_nivel)
          @peca, @tr = @niveis[@idx_nivel]
          atualizar_cache_peca if @peca != ant_peca || @bb_loc.nil?
          return
        end
        @bb_loc = nil; @q_mv = nil; @qi_mv = nil; @dims_txt = ''
      end

      def onMouseMove(flags, x, y, view)
        @shift = (flags & CONSTRAIN_MODIFIER_MASK) != 0 if defined?(CONSTRAIN_MODIFIER_MASK)
        escolher_alvo(view, x, y)
        if @peca
          fn_ef = funcao_efetiva
          atual = @peca.get_attribute(Marcenaria::DICT_PECA, 'funcao')
          atual_txt = atual && Marcenaria::FUNCOES[atual] ? " · atual: #{Marcenaria::FUNCOES[atual]['nome']}" : ''
          niv_txt = @niveis.size > 1 ? " · Nível #{@idx_nivel + 1}/#{@niveis.size} (Tab)" : ''
          view.tooltip = "#{rotulo_curto(fn_ef)}#{atual_txt}#{niv_txt}"
        else
          view.tooltip = 'Aponte para uma peça dentro de um móvel definido'
        end
        view.invalidate
      end

      # Garante que ancestrais compartilhados entre o móvel e a peça virem únicos antes de marcar
      # uma subpeça interna — assim marcar 1 porta NUNCA altera outras cópias do mesmo grupo/componente.
      def desacoplar_ancestrais(idx_alvo)
        return @peca unless idx_alvo && idx_alvo > 0 && @niveis.size > idx_alvo
        caminho = @niveis[0..idx_alvo].map(&:first)
        return @peca unless caminho[0...-1].any? { |a| a.valid? && a.definition && a.definition.count_used_instances > 1 }

        indices = []
        (0...(caminho.size - 1)).each do |i|
          pos = caminho[i].definition.entities.to_a.index(caminho[i + 1])
          return @peca unless pos
          indices << pos
        end

        atual = caminho[0]
        indices.each do |pos|
          if atual.respond_to?(:make_unique) && atual.definition && atual.definition.count_used_instances > 1
            atual.make_unique
          end
          atual = atual.definition.entities.to_a[pos]
          return @peca unless atual && atual.valid?
        end
        atual
      rescue StandardError
        @peca
      end

      def aplicar_marcacao(peca, fn, view, idx_alvo = nil)
        return unless peca && peca.valid?
        m = Sketchup.active_model
        tr_alvo = @tr
        q_movel = nil
        if @tr_movel
          frente = (@movel_hit && @movel_hit.valid? ? @movel_hit.get_attribute(Marcenaria::DICT_MOVEL, 'frente') : nil) || '-y'
          q_movel = @tr_movel * Marcenaria.quadro(frente)
        end
        extra = Marcenaria.perguntar_extra(fn, peca)
        return unless extra
        m.start_operation("MAVIC - Marcar #{rotulo_curto(fn)}", true)
        peca = desacoplar_ancestrais(idx_alvo) if idx_alvo && idx_alvo > 0 && fn != 'limpar'
        Marcenaria.aplicar_funcao(peca, fn, extra)
        # guarda para onde a frente olha (o lado que você está vendo ao marcar)
        if Marcenaria::FUNCOES[fn] && Marcenaria::FUNCOES[fn]['frente'] && tr_alvo && q_movel && view
          Marcenaria.gravar_normal_frente(peca, tr_alvo, q_movel, view.camera.direction)
        end
        m.commit_operation
        Bolinhas.sujar(m) if defined?(Bolinhas)
        Painel.enviar_selecao
        view.invalidate if view
      end

      def onLButtonDown(flags, x, y, view)
        @shift = (flags & CONSTRAIN_MODIFIER_MASK) != 0 if defined?(CONSTRAIN_MODIFIER_MASK)
        escolher_alvo(view, x, y)
        unless @peca && @peca.valid?
          UI.beep
          return
        end
        aplicar_marcacao(@peca, funcao_efetiva, view, @idx_nivel)
      end

      # Menu rápido no botão direito direto sobre a peça no 3D!
      def getMenu(menu, _flags = 0, x = nil, y = nil, view = nil)
        view ||= Sketchup.active_model.active_view
        escolher_alvo(view, x, y) if x && y && view
        return unless @peca && @peca.valid?

        peca_alvo = @peca
        idx_alvo = @idx_nivel
        bloco_pai = @niveis.first ? @niveis.first[0] : @peca

        menu.add_item('Porta · dobradiça esq.') { aplicar_marcacao(peca_alvo, 'porta_esq', view, idx_alvo) }
        menu.add_item('Porta · dobradiça dir.') { aplicar_marcacao(peca_alvo, 'porta_dir', view, idx_alvo) }
        menu.add_item('Porta basculante')       { aplicar_marcacao(peca_alvo, 'basculante', view, idx_alvo) }
        menu.add_item('Porta de correr')        { aplicar_marcacao(peca_alvo, 'correr', view, idx_alvo) }
        menu.add_separator
        menu.add_item('Gaveta')                 { aplicar_marcacao(peca_alvo, 'gaveta', view, idx_alvo) }
        menu.add_item('Gavetão')                { aplicar_marcacao(peca_alvo, 'gavetao', view, idx_alvo) }
        menu.add_separator
        menu.add_item('Caixaria')               { aplicar_marcacao(peca_alvo, 'caixaria', view, idx_alvo) }
        menu.add_item('Prateleira')             { aplicar_marcacao(peca_alvo, 'prateleira', view, idx_alvo) }
        menu.add_item('Painel / Ripado')        { aplicar_marcacao(peca_alvo, 'painel', view, idx_alvo) }
        menu.add_item('Tamponamento')           { aplicar_marcacao(peca_alvo, 'tamponamento', view, idx_alvo) }
        menu.add_item('Fundo')                  { aplicar_marcacao(peca_alvo, 'fundo', view, idx_alvo) }
        menu.add_item('Mesa / Tampo de mesa')   { aplicar_marcacao(peca_alvo, 'mesa', view, idx_alvo) }
        menu.add_item('Peça com nome…')         { aplicar_marcacao(peca_alvo, 'nomeada', view, idx_alvo) }
        menu.add_separator
        menu.add_item('Decoração (só na perspectiva)') { aplicar_marcacao(peca_alvo, 'decoracao', view, idx_alvo) }
        menu.add_item('Eletrodoméstico (aparece ou não)') { aplicar_marcacao(peca_alvo, 'eletro', view, idx_alvo) }
        menu.add_item('Ignorar bloco inteiro (decoração/aparelho)') { aplicar_marcacao(bloco_pai, 'ignorar', view, 0) }
        menu.add_item('Limpar marcação') { aplicar_marcacao(peca_alvo, 'limpar', view, idx_alvo) }

        if @niveis.size > 1
          menu.add_separator
          menu.add_item("Ajustar seleção: grupo pai (Tab) [#{@idx_nivel + 1}/#{@niveis.size}]") { ajustar_nivel(-1, view) }
        end
      end

      def dimensoes_peca_txt
        @dims_txt || ''
      end

      def desenhar_previa_abertura(view, fn, cor)
        return unless %w[porta_esq porta_dir basculante correr gaveta gavetao ignorar decoracao eletro].include?(fn)
        return unless @q_mv && @bb_loc && !@bb_loc.empty?
        q = @q_mv
        bb = @bb_loc

        x0, x1 = bb.min.x, bb.max.x
        y0 = bb.min.y - 3.mm.to_f
        z0, z1 = bb.min.z, bb.max.z
        xm = (x0 + x1) / 2.0
        zm = (z0 + z1) / 2.0
        w = ->(u, v, z) { Geom::Point3d.new(u, v, z).transform(q) }

        case fn
        when 'porta_esq'
          # Barra grossa na borda da dobradiça (esquerda) + triângulo de abertura
          view.line_stipple = ''
          view.line_width = 6
          view.drawing_color = cor
          view.draw(GL_LINES, [w.call(x0, y0, z0), w.call(x0, y0, z1)])
          view.line_stipple = '-'
          view.line_width = 2.5
          view.draw(GL_LINES, [
            w.call(x1, y0, z1), w.call(x0, y0, zm),
            w.call(x1, y0, z0), w.call(x0, y0, zm)
          ])
        when 'porta_dir'
          view.line_stipple = ''
          view.line_width = 6
          view.drawing_color = cor
          view.draw(GL_LINES, [w.call(x1, y0, z0), w.call(x1, y0, z1)])
          view.line_stipple = '-'
          view.line_width = 2.5
          view.draw(GL_LINES, [
            w.call(x0, y0, z1), w.call(x1, y0, zm),
            w.call(x0, y0, z0), w.call(x1, y0, zm)
          ])
        when 'basculante'
          view.line_stipple = ''
          view.line_width = 6
          view.drawing_color = cor
          view.draw(GL_LINES, [w.call(x0, y0, z1), w.call(x1, y0, z1)])
          view.line_stipple = '-'
          view.line_width = 2.5
          view.draw(GL_LINES, [
            w.call(x0, y0, z0), w.call(xm, y0, z1),
            w.call(x1, y0, z0), w.call(xm, y0, z1)
          ])
        when 'correr'
          a = (x1 - x0) * 0.28
          s = [(x1 - x0) * 0.08, 45.mm.to_f].min
          view.line_stipple = ''
          view.line_width = 3
          view.drawing_color = cor
          view.draw(GL_LINES, [
            w.call(xm - a, y0, zm), w.call(xm + a, y0, zm),
            w.call(xm + a, y0, zm), w.call(xm + a - s, y0, zm + s * 0.6),
            w.call(xm + a, y0, zm), w.call(xm + a - s, y0, zm - s * 0.6),
            w.call(xm - a, y0, zm), w.call(xm - a + s, y0, zm + s * 0.6),
            w.call(xm - a, y0, zm), w.call(xm - a + s, y0, zm - s * 0.6)
          ])
        when 'gaveta', 'gavetao'
          a = [(x1 - x0) * 0.22, 90.mm.to_f].min
          view.line_stipple = ''
          view.line_width = 4
          view.drawing_color = cor
          view.draw(GL_LINES, [w.call(xm - a, y0, zm), w.call(xm + a, y0, zm)])
        when 'decoracao', 'eletro'
          # contorno tracejado: "aparece só na perspectiva, fora das vistas e cortes"
          view.line_stipple = '-'
          view.line_width = 2
          view.drawing_color = cor
          view.draw(GL_LINE_LOOP, [w.call(x0, y0, z0), w.call(x1, y0, z0), w.call(x1, y0, z1), w.call(x0, y0, z1)])
        when 'ignorar'
          view.line_stipple = ''
          view.line_width = 3
          view.drawing_color = cor
          view.draw(GL_LINES, [
            w.call(x0, y0, z0), w.call(x1, y0, z1),
            w.call(x0, y0, z1), w.call(x1, y0, z0)
          ])
        end
      rescue StandardError
        nil
      end

      def desenhar_barra_dicas(view)
        w = view.vpwidth.to_f
        h = view.vpheight.to_f
        return if w < 300 || h < 200
        dica =
          if @funcao == 'porta_auto' || @funcao == 'porta_esq' || @funcao == 'porta_dir'
            'Clique: marcar porta   ·   Ctrl / ←→: inverter dobradiça   ·   Tab / ↑↓: ajustar grupo   ·   Botão dir.: menu   ·   Esc: sair'
          else
            'Clique: marcar   ·   Tab / ↑↓: ajustar peça/grupo   ·   Shift: bloco inteiro   ·   Botão dir.: menu   ·   Esc: sair'
          end
        larg = [dica.size * 6.0 + 28, w - 24].min
        x0 = (w - larg) / 2.0
        y0 = h - 34.0
        view.drawing_color = Sketchup::Color.new(28, 27, 25, 210)
        view.draw2d(GL_QUADS, [
          Geom::Point3d.new(x0, y0, 0), Geom::Point3d.new(x0 + larg, y0, 0),
          Geom::Point3d.new(x0 + larg, y0 + 24, 0), Geom::Point3d.new(x0, y0 + 24, 0)
        ])
        view.draw_text(Geom::Point3d.new(w / 2.0, y0 + 5, 0), dica,
                       size: 9.5, bold: false, color: Sketchup::Color.new(250, 249, 246),
                       align: TextAlignCenter)
      end

      def draw(view)
        desenhar_barra_dicas(view)
        return unless @peca && @peca.valid? && @tr
        db = @peca.definition.bounds
        return if db.empty?
        pts = (0..7).map { |i| db.corner(i).transform(@tr) }
        fn_ef = funcao_efetiva
        c = cor_funcao(fn_ef)

        # Preenchimento translúcido na peça sob o cursor
        faces = [
          [0, 1, 3, 2], [4, 5, 7, 6],
          [0, 1, 5, 4], [2, 3, 7, 6],
          [0, 2, 6, 4], [1, 3, 7, 5]
        ]
        view.drawing_color = Sketchup::Color.new(c.red, c.green, c.blue, 48)
        faces.each { |q| view.draw(GL_QUADS, q.map { |k| pts[k] }) }

        # Contorno destacado
        arestas = [
          0, 1, 1, 3, 3, 2, 2, 0,
          4, 5, 5, 7, 7, 6, 6, 4,
          0, 4, 1, 5, 2, 6, 3, 7
        ]
        view.line_width = 2.5
        view.line_stipple = ''
        view.drawing_color = c
        view.draw(GL_LINES, arestas.map { |k| pts[k] })

        # Preview ao vivo da simbologia de abertura / dobradiça!
        desenhar_previa_abertura(view, fn_ef, c)

        # Etiqueta HUD flutuante
        centro = db.center.transform(@tr)
        sp = view.screen_coords(centro)
        txt = rotulo_curto(fn_ef)
        dims = dimensoes_peca_txt
        sub_partes = []
        sub_partes << dims unless dims.empty?
        sub_partes << "Nível #{@idx_nivel + 1}/#{@niveis.size} (Tab)" if @niveis.size > 1
        sub = sub_partes.join(' · ')

        larg = [[txt.size * 6.8 + 18, sub.size * 5.6 + 16].max, 110].max
        alt = sub.empty? ? 22 : 36
        x0 = sp.x - larg / 2.0
        y0 = sp.y - alt - 12

        # Faixa superior (cor da função)
        view.drawing_color = Sketchup::Color.new(c.red, c.green, c.blue, 240)
        view.draw2d(GL_QUADS, [
          Geom::Point3d.new(x0, y0, 0), Geom::Point3d.new(x0 + larg, y0, 0),
          Geom::Point3d.new(x0 + larg, y0 + 21, 0), Geom::Point3d.new(x0, y0 + 21, 0)
        ])
        view.draw_text(Geom::Point3d.new(sp.x, y0 + 4, 0), txt,
                       size: 9.5, bold: true, color: Sketchup::Color.new(255, 255, 255),
                       align: TextAlignCenter)

        unless sub.empty?
          view.drawing_color = Sketchup::Color.new(28, 27, 25, 220)
          view.draw2d(GL_QUADS, [
            Geom::Point3d.new(x0, y0 + 21, 0), Geom::Point3d.new(x0 + larg, y0 + 21, 0),
            Geom::Point3d.new(x0 + larg, y0 + alt, 0), Geom::Point3d.new(x0, y0 + alt, 0)
          ])
          view.draw_text(Geom::Point3d.new(sp.x, y0 + 23, 0), sub,
                         size: 8.5, bold: false, color: Sketchup::Color.new(240, 236, 230),
                         align: TextAlignCenter)
        end
      end

      def getExtents
        bb = Geom::BoundingBox.new
        if @peca && @peca.valid? && @tr
          db = @peca.definition.bounds
          8.times { |i| bb.add(db.corner(i).transform(@tr)) } unless db.empty?
        end
        bb
      end
    end

    # Ferramenta: clique na FACE FRONTAL de um móvel no 3D para defini-lo (ou atualizar a frente)
    # automaticamente sem precisar adivinhar -Y / +Y / -X / +X.
    class FerramentaFrente
      def initialize(movel_existente = nil)
        @movel_alvo = movel_existente
        @grupo = nil
        @tr_grupo = nil
        @frente = nil
        @origem = nil
        @normal = nil
      end

      def activate
        msg = @movel_alvo ? 'Clique na face da FRENTE deste móvel.' : 'Clique na face da FRENTE do grupo do móvel.'
        Sketchup.status_text = "MAVIC Definir frente: #{msg} Esc para sair."
        Painel.ferramenta('Clique na face frontal do móvel')
      end

      def deactivate(view)
        view.invalidate
        Painel.ferramenta(nil)
      end

      def onCancel(_reason, _view)
        Sketchup.active_model.select_tool(nil)
      end

      def detectar(view, x, y)
        @grupo = nil
        @tr_grupo = nil
        @frente = nil
        @origem = nil
        @normal = nil

        ip = Sketchup::InputPoint.new
        ip.pick(view, x, y)
        face = ip.face
        return unless face

        ph = view.pick_helper
        ph.do_pick(x, y)
        path = nil
        ph.count.times do |i|
          p_i = ph.path_at(i)
          if p_i && p_i.last == face
            path = p_i
            break
          end
        end
        return unless path

        idx =
          if @movel_alvo && @movel_alvo.valid?
            path.index(@movel_alvo)
          else
            path.index { |e| Marcenaria.inst?(e) && e.get_attribute(Marcenaria::DICT_MOVEL, 'nome') } ||
              path.index { |e| Marcenaria.inst?(e) }
          end
        return unless idx

        grupo = path[idx]
        tr_g = path[0..idx].inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
        tr_f = ip.transformation

        n_mundo = face.normal.transform(tr_f)
        return if n_mundo.length.zero?
        n_mundo.normalize!
        n_mundo.reverse! if (view.camera.eye - ip.position) % n_mundo < 0

        n_loc = n_mundo.transform(tr_g.inverse)
        return if n_loc.x.abs < 0.01 && n_loc.y.abs < 0.01

        frente =
          if n_loc.y.abs >= n_loc.x.abs
            n_loc.y < 0 ? '-y' : '+y'
          else
            n_loc.x < 0 ? '-x' : '+x'
          end

        @grupo = grupo
        @tr_grupo = tr_g
        @frente = frente
        @origem = ip.position
        @normal = n_mundo
      end

      def onMouseMove(_flags, x, y, view)
        detectar(view, x, y)
        if @grupo && @frente
          nm = @grupo.get_attribute(Marcenaria::DICT_MOVEL, 'nome') || @grupo.name.to_s
          nm = 'Móvel' if nm.empty?
          view.tooltip = "#{nm} · Frente #{@frente.upcase} (clique para confirmar)"
        else
          view.tooltip = 'Aponte para a face frontal de um grupo de móvel'
        end
        view.invalidate
      end

      def onLButtonDown(_flags, x, y, view)
        detectar(view, x, y)
        unless @grupo && @grupo.valid? && @frente
          UI.beep
          return
        end
        m = Sketchup.active_model
        20.times { break unless m.active_path; m.close_active }
        ja_definido = @grupo.get_attribute(Marcenaria::DICT_MOVEL, 'nome')
        m.start_operation('MAVIC - Definir móvel e frente', true)
        if !ja_definido && @grupo.respond_to?(:make_unique) && (@grupo.is_a?(Sketchup::Group) || @grupo.definition.count_used_instances > 1)
          @grupo.make_unique
        end
        if ja_definido
          @grupo.set_attribute(Marcenaria::DICT_MOVEL, 'frente', @frente)
        else
          nome = @grupo.name.to_s.strip
          nome = "Móvel #{Marcenaria.listar_moveis.size + 1}" if nome.empty?
          @grupo.set_attribute(Marcenaria::DICT_MOVEL, 'nome', nome)
          @grupo.set_attribute(Marcenaria::DICT_MOVEL, 'frente', @frente)
          @grupo.set_attribute(Marcenaria::DICT_MOVEL, 'inverter', false)
          @grupo.name = nome if @grupo.is_a?(Sketchup::Group)
        end
        m.commit_operation

        m.selection.clear
        m.selection.add(@grupo) if m.entities.include?(@grupo)
        Bolinhas.sujar(m) if defined?(Bolinhas)
        m.select_tool(nil)
        Painel.enviar_estado
      end

      def draw(view)
        return unless @grupo && @grupo.valid? && @tr_grupo && @origem && @normal
        db = @grupo.definition.bounds
        unless db.empty?
          pts = (0..7).map { |i| db.corner(i).transform(@tr_grupo) }
          arestas = [0, 1, 1, 3, 3, 2, 2, 0, 4, 5, 5, 7, 7, 6, 6, 4, 0, 4, 1, 5, 2, 6, 3, 7]
          view.line_width = 2.5
          view.drawing_color = Sketchup::Color.new(146, 98, 58)
          view.draw(GL_LINES, arestas.map { |k| pts[k] })
        end
        p2 = @origem.offset(@normal, 0.5.m)
        view.line_width = 4
        view.drawing_color = Sketchup::Color.new(200, 30, 30)
        view.draw(GL_LINES, [@origem, p2])
        sp = view.screen_coords(p2)
        view.draw_text(Geom::Point3d.new(sp.x, sp.y - 18, 0), "FRENTE (#{@frente.upcase})",
                       size: 11, bold: true, color: Sketchup::Color.new(200, 30, 30), align: TextAlignCenter)
      end

      def getExtents
        bb = Geom::BoundingBox.new
        if @origem && @normal
          bb.add(@origem)
          bb.add(@origem.offset(@normal, 0.6.m))
        end
        bb
      end
    end

    # Ferramenta interativa 3D para posicionar o plano de corte (CORTE AA ou CORTE BB)
    # diretamente sobre o móvel, com visualização ao vivo do plano e da direção de visão.
    class FerramentaCorte
      def initialize(movel, qual = 'a', dir = nil)
        @movel = movel
        @dir_pedida = dir
        @qual = (qual.to_s.downcase == 'b') ? 'b' : 'a'
        @letra = (@qual == 'b') ? 'BB' : 'AA'
        @ip = Sketchup::InputPoint.new
        @valido = false
        preparar_geometria
      end

      def preparar_geometria
        return unless @movel && @movel.valid?
        m = Sketchup.active_model
        # respeita o móvel aberto para edição (conteúdo já em coordenadas do mundo)
        w_tr = Marcenaria.tr_conteudo(@movel)
        cfg = Marcenaria.dados_movel(@movel)
        @tf = Marcenaria.quadro(cfg['frente'])
        @tw = w_tr * @tf
        @twi = @tw.inverse
        @geral = Marcenaria.limites_movel(@movel)
        return if @geral.nil? || @geral.empty?
        @pos = (@qual == 'b') ? cfg['corte_b_pos'] : cfg['corte_pos']
        @inv = (@qual == 'b') ? (cfg['corte_b_inv'] ? true : false) : (cfg['inverter'] ? true : false)
        # só o Corte BB pode ser longitudinal (paralelo à frente)
        dir = %w[long trans].include?(@dir_pedida.to_s) ? @dir_pedida.to_s : cfg['corte_b_dir']
        @long = (@qual == 'b') && dir == 'long'
        @valido = true
      rescue StandardError
        @valido = false
      end

      def activate
        unless @valido
          UI.messagebox('Selecione um móvel válido para posicionar o corte.')
          Sketchup.active_model.select_tool(nil)
          return
        end
        atualizar_status
        Painel.ferramenta("Posicionando CORTE #{@letra}")
      end

      def deactivate(view)
        view.invalidate
        Painel.ferramenta(nil)
      end

      def onCancel(_reason, _view)
        Sketchup.active_model.select_tool(nil)
      end

      def onKeyDown(key, _repeat, _flags, view)
        # segurar a tecla gera repetições: cada toque vale uma vez só
        @presas ||= {}
        return true if @presas[key]
        @presas[key] = true
        if FerramentaMarcar.tecla_ctrl?(key) ||
           (defined?(VK_LEFT) && key == VK_LEFT) ||
           (defined?(VK_RIGHT) && key == VK_RIGHT)
          inverter(view)
          return true
        end
        # Tab troca a direção do Corte BB: longitudinal <-> transversal
        if @qual == 'b' && key == 9
          trocar_direcao(view)
          return true
        end
        false
      end

      def onKeyUp(key, _repeat, _flags, _view)
        (@presas ||= {}).delete(key)
        false
      end

      def inverter(view)
        @inv = !@inv
        atualizar_status
        view.invalidate if view
      end

      def trocar_direcao(view)
        @long = !@long
        @pos = 0.5
        atualizar_status
        view.invalidate if view
      end

      # Botão direito: inverter e (no BB) trocar a direção, para quem preferir o mouse
      def getMenu(menu, _flags = 0, _x = nil, _y = nil, view = nil)
        view ||= Sketchup.active_model.active_view
        menu.add_item("Inverter lado (#{@long ? (@inv ? 'olhar para o fundo' : 'olhar para a frente') : (@inv ? 'olhar para a esquerda' : 'olhar para a direita')})") { inverter(view) }
        if @qual == 'b'
          menu.add_item(@long ? 'Trocar para transversal (como o AA)' : 'Trocar para longitudinal (ao longo)') { trocar_direcao(view) }
        end
        true
      end

      def texto_lado
        if @long
          @inv ? 'olhando para a frente' : 'olhando para o fundo'
        else
          @inv ? 'olhando para a direita →' : 'olhando para a esquerda ←'
        end
      end

      def texto_dir
        return '' unless @qual == 'b'
        @long ? 'longitudinal' : 'transversal'
      end

      def atualizar_status
        tab = @qual == 'b' ? ' · Tab troca longitudinal/transversal' : ''
        Sketchup.status_text = "MAVIC CORTE #{@letra} #{texto_dir} (#{(@pos * 100).round}%, #{texto_lado}): Clique onde o corte deve passar · Ctrl ou ←/→ inverte#{tab} · Esc cancela."
      end

      # eixo em que o corte anda: X (transversal) ou Y (longitudinal, profundidade)
      def faixa
        @long ? [@geral.min.y.to_f, @geral.max.y.to_f] : [@geral.min.x.to_f, @geral.max.x.to_f]
      end

      def atualizar_pos_por_cursor(view, x, y)
        return unless @valido
        a0, a1 = faixa
        span = a1 - a0
        return if span < 10.mm.to_f

        pt_loc = nil
        @ip.pick(view, x, y)
        if @ip.valid?
          cand = @ip.position.transform(@twi)
          marg = 0.6.m.to_f
          if cand.x >= @geral.min.x.to_f - marg && cand.x <= @geral.max.x.to_f + marg &&
             cand.y >= @geral.min.y.to_f - marg && cand.y <= @geral.max.y.to_f + marg &&
             cand.z >= @geral.min.z.to_f - marg && cand.z <= @geral.max.z.to_f + marg
            pt_loc = cand
          end
        end

        unless pt_loc
          ray = view.pickray(x, y)
          cw = @geral.center.transform(@tw)
          fw = Y_AXIS.transform(@tw).normalize
          rw = X_AXIS.transform(@tw).normalize
          up = Z_AXIS.transform(@tw).normalize
          # Escolhe o plano menos rasante à câmera (frente/lado em vista 3D, horizontal em planta)
          cam_dir = view.camera.direction
          lateral = @long ? rw : fw
          plano = (cam_dir % lateral).abs >= (cam_dir % up).abs ? [cw, lateral] : [cw, up]
          hit = Geom.intersect_line_plane(ray, plano)
          pt_loc = hit.transform(@twi) if hit
        end

        return unless pt_loc
        val = @long ? pt_loc.y.to_f : pt_loc.x.to_f
        @pos = Marcenaria.clamp_corte((val - a0) / span, 0.5)
      end

      def onMouseMove(_flags, x, y, view)
        atualizar_pos_por_cursor(view, x, y)
        view.tooltip = "CORTE #{@letra} #{texto_dir} · #{(@pos * 100).round}% · #{texto_lado} (Ctrl inverte)"
        atualizar_status
        view.invalidate
      end

      def onLButtonDown(_flags, x, y, view)
        return unless @valido && @movel && @movel.valid?
        atualizar_pos_por_cursor(view, x, y)
        m = Sketchup.active_model
        m.start_operation("MAVIC - Posicionar Corte #{@letra}", true)
        if @qual == 'b'
          @movel.set_attribute(Marcenaria::DICT_MOVEL, 'corte_b', true)
          @movel.set_attribute(Marcenaria::DICT_MOVEL, 'corte_b_pos', @pos)
          @movel.set_attribute(Marcenaria::DICT_MOVEL, 'corte_b_inv', @inv ? true : false)
          @movel.set_attribute(Marcenaria::DICT_MOVEL, 'corte_b_dir', @long ? 'long' : 'trans')
        else
          @movel.set_attribute(Marcenaria::DICT_MOVEL, 'corte_pos', @pos)
          @movel.set_attribute(Marcenaria::DICT_MOVEL, 'inverter', @inv ? true : false)
        end
        m.commit_operation
        m.select_tool(nil)
        Painel.enviar_estado
      end

      def draw(view)
        return unless @valido
        a0, a1 = faixa
        ac = a0 + (a1 - a0) * @pos
        pad_b = 110.mm.to_f
        pad_w = 90.mm.to_f
        # b = eixo horizontal que o plano ocupa (profundidade no transversal, comprimento no longitudinal)
        b0, b1 = @long ? [@geral.min.x.to_f, @geral.max.x.to_f] : [@geral.min.y.to_f, @geral.max.y.to_f]
        b0 -= pad_b
        b1 += pad_b
        w0 = @geral.min.z.to_f - pad_w
        w1 = @geral.max.z.to_f + pad_w

        # (a, b, z) -> ponto do mundo
        w = if @long
              ->(a, b, z) { Geom::Point3d.new(b, a, z).transform(@tw) }
            else
              ->(a, b, z) { Geom::Point3d.new(a, b, z).transform(@tw) }
            end
        p1 = w.call(ac, b0, w0)
        p2 = w.call(ac, b1, w0)
        p3 = w.call(ac, b1, w1)
        p4 = w.call(ac, b0, w1)

        cor = (@qual == 'b') ? Sketchup::Color.new(26, 125, 148) : Sketchup::Color.new(186, 68, 40)

        # Plano translúcido vertical do corte
        view.drawing_color = Sketchup::Color.new(cor.red, cor.green, cor.blue, 55)
        view.draw(GL_QUADS, [p1, p2, p3, p4])

        # Contorno forte do plano
        view.line_stipple = ''
        view.line_width = 3
        view.drawing_color = cor
        view.draw(GL_LINE_LOOP, [p1, p2, p3, p4])

        # Setas 3D indicando para qual lado o corte olha (sincronizado com a câmera do corte)
        dir_a = @long ? (@inv ? -1.0 : 1.0) : (@inv ? 1.0 : -1.0)
        comp = [(a1 - a0) * 0.16, 180.mm.to_f].min
        comp = [comp, 70.mm.to_f].max
        asa = comp * 0.36
        [[b0, w1], [b0, w0], [b1, w1]].each do |bb, ww|
          base = w.call(ac, bb, ww)
          ponta = w.call(ac + dir_a * comp, bb, ww)
          q1 = w.call(ac + dir_a * (comp - asa), bb - asa * 0.65, ww)
          q2 = w.call(ac + dir_a * (comp - asa), bb + asa * 0.65, ww)
          q3 = w.call(ac + dir_a * (comp - asa), bb, ww + asa * 0.65)
          q4 = w.call(ac + dir_a * (comp - asa), bb, ww - asa * 0.65)
          view.line_width = 3.5
          view.draw(GL_LINES, [base, ponta, ponta, q1, ponta, q2, ponta, q3, ponta, q4])
        end

        # Etiqueta HUD flutuante no topo do plano
        topo_pt = w.call(ac, (b0 + b1) / 2.0, w1)
        sp = view.screen_coords(topo_pt)
        txt = "CORTE #{@letra}#{@qual == 'b' ? ' ' + texto_dir.upcase : ''} · #{(@pos * 100).round}%"
        sub = "#{texto_lado.capitalize} (Ctrl inverte#{@qual == 'b' ? ' · Tab direção' : ''})"
        larg = [[txt.size * 7.2 + 20, sub.size * 5.6 + 18].max, 150].max
        x0 = sp.x - larg / 2.0
        y0 = sp.y - 44

        view.drawing_color = Sketchup::Color.new(cor.red, cor.green, cor.blue, 242)
        view.draw2d(GL_QUADS, [
          Geom::Point3d.new(x0, y0, 0), Geom::Point3d.new(x0 + larg, y0, 0),
          Geom::Point3d.new(x0 + larg, y0 + 21, 0), Geom::Point3d.new(x0, y0 + 21, 0)
        ])
        view.draw_text(Geom::Point3d.new(sp.x, y0 + 4, 0), txt,
                       size: 9.5, bold: true, color: Sketchup::Color.new(255, 255, 255),
                       align: TextAlignCenter)

        view.drawing_color = Sketchup::Color.new(28, 27, 25, 224)
        view.draw2d(GL_QUADS, [
          Geom::Point3d.new(x0, y0 + 21, 0), Geom::Point3d.new(x0 + larg, y0 + 21, 0),
          Geom::Point3d.new(x0 + larg, y0 + 37, 0), Geom::Point3d.new(x0, y0 + 37, 0)
        ])
        view.draw_text(Geom::Point3d.new(sp.x, y0 + 23, 0), sub,
                       size: 8.5, bold: false, color: Sketchup::Color.new(240, 236, 230),
                       align: TextAlignCenter)

        # Barra de dicas inferior
        vw = view.vpwidth.to_f
        vh = view.vpheight.to_f
        if vw >= 300 && vh >= 200
          dica = "Clique: fixar CORTE #{@letra}   ·   Ctrl / ←→: inverter lado#{@qual == 'b' ? '   ·   Tab: longitudinal / transversal' : ''}   ·   Botão dir.: menu   ·   Esc: cancelar"
          dl = [dica.size * 6.0 + 28, vw - 24].min
          dx0 = (vw - dl) / 2.0
          dy0 = vh - 34.0
          view.drawing_color = Sketchup::Color.new(28, 27, 25, 210)
          view.draw2d(GL_QUADS, [
            Geom::Point3d.new(dx0, dy0, 0), Geom::Point3d.new(dx0 + dl, dy0, 0),
            Geom::Point3d.new(dx0 + dl, dy0 + 24, 0), Geom::Point3d.new(dx0, dy0 + 24, 0)
          ])
          view.draw_text(Geom::Point3d.new(vw / 2.0, dy0 + 5, 0), dica,
                         size: 9.5, bold: false, color: Sketchup::Color.new(250, 249, 246),
                         align: TextAlignCenter)
        end
      end

      def getExtents
        bb = Geom::BoundingBox.new
        if @valido && @geral && @tw
          8.times { |i| bb.add(@geral.corner(i).transform(@tw)) }
        end
        bb
      end
    end
  end
end
