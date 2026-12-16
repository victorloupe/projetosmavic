# encoding: UTF-8

module MAVIC
  module Executivo
    # Ferramenta Pincel 3D: clique direto nas peças do móvel para marcar o que são
    # (porta, gaveta, painel, ignorar...) sem precisar dar duplo clique para entrar no grupo.
    class FerramentaMarcar
      def initialize(funcao, movel = nil)
        @funcao = funcao.to_s
        @movel_alvo = movel
        @peca = nil
        @tr = nil
        @movel_hit = nil
        @shift = false
      end

      def cor_funcao
        if @funcao == 'limpar'
          Sketchup::Color.new(120, 115, 108)
        elsif @funcao == 'ignorar'
          Sketchup::Color.new(183, 121, 31)
        elsif defined?(Bolinhas) && Bolinhas::ESTILO[@funcao]
          Sketchup::Color.new(*Bolinhas::ESTILO[@funcao][0])
        else
          Sketchup::Color.new(146, 98, 58)
        end
      end

      def rotulo_funcao
        return 'Limpar marcação' if @funcao == 'limpar'
        fn = Marcenaria::FUNCOES[@funcao]
        fn ? fn['nome'] : @funcao
      end

      def activate
        atualizar_status
        Painel.ferramenta("Marcando: #{rotulo_funcao}")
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
          atualizar_status
          view.invalidate
        end
      end

      def onKeyUp(key, _repeat, _flags, view)
        if key == CONSTRAIN_MODIFIER_KEY
          @shift = false
          atualizar_status
          view.invalidate
        end
      end

      def atualizar_status
        dica = @funcao == 'ignorar' ? 'Clique num objeto para ignorar o bloco inteiro (Shift = só subpeça).' : 'Clique direto na peça para marcar (Shift = bloco pai).'
        Sketchup.status_text = "MAVIC Pincel [#{rotulo_funcao}]: #{dica} Esc para sair."
      end

      def escolher_alvo(view, x, y)
        @peca = nil
        @tr = nil
        @movel_hit = nil
        ph = view.pick_helper
        ph.do_pick(x, y)
        return if ph.count.zero?

        ph.count.times do |i|
          path = ph.path_at(i)
          next unless path && !path.empty?
          idx_mv = path.index { |e| Marcenaria.inst?(e) && e.get_attribute(Marcenaria::DICT_MOVEL, 'nome') }
          next unless idx_mv
          mv = path[idx_mv]
          next if @movel_alvo && @movel_alvo.valid? && mv != @movel_alvo

          depois = []
          path[(idx_mv + 1)..-1].each_with_index do |e, offset|
            next unless Marcenaria.inst?(e) && !Marcenaria.gerado?(e)
            depois << [e, idx_mv + 1 + offset]
          end
          next if depois.empty?

          # Para "ignorar", por padrão pega o grupo pai inteiro (ex.: a planta toda ou o aparelho todo).
          # Para demais funções, por padrão pega a peça folha (Shift inverte).
          pegar_pai = (@funcao == 'ignorar') ? !@shift : @shift
          escolhido =
            if pegar_pai
              depois.first
            else
              depois.reverse.find { |e, _| e.get_attribute(Marcenaria::DICT_PECA, 'funcao') || !Marcenaria.tem_filhos?(e) } || depois.last
            end

          @movel_hit = mv
          @peca = escolhido[0]
          idx_p = escolhido[1]
          @tr = path[0..idx_p].inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
          return
        end
      end

      def onMouseMove(flags, x, y, view)
        @shift = (flags & CONSTRAIN_MODIFIER_MASK) != 0 if defined?(CONSTRAIN_MODIFIER_MASK)
        escolher_alvo(view, x, y)
        if @peca
          atual = @peca.get_attribute(Marcenaria::DICT_PECA, 'funcao')
          atual_txt = atual && Marcenaria::FUNCOES[atual] ? " (atual: #{Marcenaria::FUNCOES[atual]['nome']})" : ''
          view.tooltip = "#{rotulo_funcao}#{atual_txt}"
        else
          view.tooltip = 'Aponte para uma peça dentro de um móvel definido'
        end
        view.invalidate
      end

      def onLButtonDown(flags, x, y, view)
        @shift = (flags & CONSTRAIN_MODIFIER_MASK) != 0 if defined?(CONSTRAIN_MODIFIER_MASK)
        escolher_alvo(view, x, y)
        unless @peca && @peca.valid?
          UI.beep
          return
        end
        m = Sketchup.active_model
        m.start_operation("MAVIC - Marcar #{rotulo_funcao}", true)
        tf = Marcenaria.tag(Marcenaria::TAG_FRENTES)
        ti = Marcenaria.tag(Marcenaria::TAG_IGNORAR)
        padrao = m.layers[0]
        if @funcao == 'limpar'
          @peca.delete_attribute(Marcenaria::DICT_PECA)
          @peca.layer = padrao if @peca.layer == tf || @peca.layer == ti
        elsif Marcenaria::FUNCOES[@funcao]
          @peca.set_attribute(Marcenaria::DICT_PECA, 'funcao', @funcao)
          if Marcenaria::FUNCOES[@funcao]['frente']
            @peca.layer = tf
          elsif @funcao == 'ignorar'
            @peca.layer = ti
          elsif @peca.layer == tf || @peca.layer == ti
            @peca.layer = padrao
          end
        end
        m.commit_operation
        Bolinhas.sujar(m) if defined?(Bolinhas)
        Painel.enviar_selecao
        Painel.enviar('receberLimpeza', Limpeza.resumo) if defined?(Limpeza)
        view.invalidate
      end

      def draw(view)
        return unless @peca && @peca.valid? && @tr
        db = @peca.definition.bounds
        return if db.empty?
        pts = (0..7).map { |i| db.corner(i).transform(@tr) }
        c = cor_funcao

        # Preenchimento translúcido na peça sob o cursor
        faces = [
          [0, 1, 3, 2], [4, 5, 7, 6],
          [0, 1, 5, 4], [2, 3, 7, 6],
          [0, 2, 6, 4], [1, 3, 7, 5]
        ]
        view.drawing_color = Sketchup::Color.new(c.red, c.green, c.blue, 55)
        faces.each { |q| view.draw(GL_QUADS, q.map { |k| pts[k] }) }

        # Contorno destacado
        arestas = [
          0, 1, 1, 3, 3, 2, 2, 0,
          4, 5, 5, 7, 7, 6, 6, 4,
          0, 4, 1, 5, 2, 6, 3, 7
        ]
        view.line_width = 3
        view.line_stipple = ''
        view.drawing_color = c
        view.draw(GL_LINES, arestas.map { |k| pts[k] })

        centro = db.center.transform(@tr)
        sp = view.screen_coords(centro)
        txt = rotulo_funcao
        larg = txt.size * 6.5 + 16
        x0 = sp.x - larg / 2.0
        y0 = sp.y - 26
        view.drawing_color = Sketchup::Color.new(c.red, c.green, c.blue, 235)
        view.draw2d(GL_QUADS, [
          Geom::Point3d.new(x0, y0, 0), Geom::Point3d.new(x0 + larg, y0, 0),
          Geom::Point3d.new(x0 + larg, y0 + 20, 0), Geom::Point3d.new(x0, y0 + 20, 0)
        ])
        view.draw_text(Geom::Point3d.new(sp.x, y0 + 3, 0), txt,
                       size: 10, bold: true, color: Sketchup::Color.new(255, 255, 255),
                       align: TextAlignCenter)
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

        # Escolhe o móvel alvo (se especificado), ou um móvel já definido no caminho, ou o grupo principal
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
        # Garante que a normal aponte para o lado de quem está olhando (a frente)
        n_mundo.reverse! if (view.camera.eye - ip.position) % n_mundo < 0

        # Converte para eixos locais do grupo e escolhe o eixo horizontal dominante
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
          view.line_width = 2
          view.drawing_color = Sketchup::Color.new(146, 98, 58)
          view.draw(GL_LINES, arestas.map { |k| pts[k] })
        end
        # Seta saindo da face frontal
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
