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

      def onKeyDown(key, _repeat, _flags, view)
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
        elsif (defined?(COPY_MODIFIER_KEY) && key == COPY_MODIFIER_KEY) ||
              (defined?(VK_LEFT) && key == VK_LEFT) ||
              (defined?(VK_RIGHT) && key == VK_RIGHT) # Ctrl ou ←/→: inverte lado da dobradiça
          inverter_dobradica(view)
          return true
        end
        false
      end

      def onKeyUp(key, _repeat, _flags, view)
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
        m.start_operation("MAVIC - Marcar #{rotulo_curto(fn)}", true)
        peca = desacoplar_ancestrais(idx_alvo) if idx_alvo && idx_alvo > 0 && fn != 'limpar'
        tf = Marcenaria.tag(Marcenaria::TAG_FRENTES)
        ti = Marcenaria.tag(Marcenaria::TAG_IGNORAR)
        padrao = m.layers[0]
        if fn == 'limpar'
          peca.delete_attribute(Marcenaria::DICT_PECA)
          peca.layer = padrao if peca.layer == tf || peca.layer == ti
        elsif Marcenaria::FUNCOES[fn]
          peca.set_attribute(Marcenaria::DICT_PECA, 'funcao', fn)
          if Marcenaria::FUNCOES[fn]['frente']
            peca.layer = tf
          elsif fn == 'ignorar'
            peca.layer = ti
          elsif peca.layer == tf || peca.layer == ti
            peca.layer = padrao
          end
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
        menu.add_separator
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
        return unless %w[porta_esq porta_dir basculante correr gaveta gavetao ignorar].include?(fn)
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
  end
end
