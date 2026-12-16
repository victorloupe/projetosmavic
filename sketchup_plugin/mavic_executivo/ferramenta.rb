# encoding: UTF-8

module MAVIC
  module Executivo
    # Ferramenta: clique numa parede para posicionar o ponto na altura definida.
    class FerramentaPonto
      TOLERANCIA_VERTICAL = 0.15

      def initialize(preset)
        @preset = Pontos.limpar(preset)
        @ip = Sketchup::InputPoint.new
        @valido = false
      end

      def activate
        @cfg = Pontos.config
        @bb_imovel = Pontos.limites_imovel
        atualizar_vcb
        status
        Painel.ferramenta(@preset['nome'])
      end

      def deactivate(view)
        view.invalidate
        Painel.ferramenta(nil)
      end

      def resume(view)
        @cfg = Pontos.config
        @bb_imovel = Pontos.limites_imovel
        atualizar_vcb
        status
        view.invalidate
      end

      def onCancel(_reason, _view)
        Sketchup.active_model.select_tool(nil)
      end

      def status
        Sketchup.status_text = "#{@preset['nome']}: clique numa parede para posicionar. " \
                               'Digite a altura (m ou cm) e Enter para alterar. Esc para sair.'
      end

      def atualizar_vcb
        Sketchup.vcb_label = 'Altura (m)'
        Sketchup.vcb_value = Biblioteca.fmt(@preset['itens'][0]['h'])
      end

      def onMouseMove(_flags, x, y, view)
        @ip.pick(view, x, y)
        calcular(view)
        view.tooltip = @valido ? @preset['nome'] : 'Aponte para uma parede'
        view.invalidate
      end

      def calcular(view)
        @valido = false
        face = @ip.face
        return unless face

        tr = @ip.transformation
        n = face.normal.transform(tr)
        return if n.length.zero?
        n.normalize!
        return if n.z.abs > TOLERANCIA_VERTICAL

        n = Geom::Vector3d.new(n.x, n.y, 0)
        n.normalize!
        pos = @ip.position
        n.reverse! if (view.camera.eye - pos) % n < 0

        cfg = @cfg || Pontos.config
        face_zmin = face.vertices.map { |v| v.position.transform(tr).z }.min
        zpiso =
          if cfg['ref'] == 'fixo'
            cfg['piso'].to_f.m
          else
            bb_im = @bb_imovel
            if bb_im && (face_zmin - bb_im.min.z).abs <= 0.35.m
              bb_im.min.z
            else
              face_zmin
            end
          end

        @normal = n
        @eixo_x = Z_AXIS * n
        @eixo_x.normalize!
        @origem = Geom::Point3d.new(pos.x, pos.y, zpiso)
        # Extensão horizontal da face da parede (cantos esquerdo e direito) para cotagem automática
        projs = face.vertices.map { |v| ((v.position.transform(tr) - @origem) % @eixo_x) * Pontos::POL_M }
        @parede_s0 = projs.min
        @parede_s1 = projs.max
        @valido = true
      end

      def vec(v, comp)
        Geom::Vector3d.new(v.x * comp, v.y * comp, v.z * comp)
      end

      def centro(it)
        @origem + vec(@eixo_x, it['dx'].to_f.m) + vec(Z_AXIS, it['h'].to_f.m) + vec(@normal, 1.cm)
      end

      def draw(view)
        @ip.draw(view) if @ip.display?
        return unless @valido

        hmax = @preset['itens'].map { |it| it['h'].to_f }.max.m
        view.line_width = 1
        view.line_stipple = '-'
        view.drawing_color = Sketchup::Color.new(120, 120, 120)
        view.draw(GL_LINES, [@origem, @origem + vec(Z_AXIS, hmax)])
        view.line_stipple = ''

        @preset['itens'].each do |it|
          t = Biblioteca::TIPOS[it['tipo']] || Biblioteca::TIPOS['tug']
          c = centro(it)
          a = vec(@eixo_x, 4.cm)
          b = vec(Z_AXIS, 4.cm)
          pts = [c - a - b, c + a - b, c + a + b, c - a + b]
          view.line_width = 2
          view.drawing_color = Sketchup::Color.new(*t['cor'])
          view.draw(GL_LINE_LOOP, pts)
          sp = view.screen_coords(c)
          rotulo = [t['sigla'], it['obs']].compact.reject { |s| s.to_s.empty? }.join(' ')
          view.draw_text(Geom::Point3d.new(sp.x + 14, sp.y - 8, 0),
                         "#{rotulo}  H=#{Biblioteca.fmt(it['h'])}m",
                         color: Sketchup::Color.new(*t['cor']), size: 11)
        end

        if @parede_s0 && @parede_s1 && (@parede_s1 - @parede_s0) >= 0.3
          d_esq = (-@parede_s0).abs
          d_dir = @parede_s1.abs
          sp0 = view.screen_coords(@origem + vec(Z_AXIS, 12.cm))
          view.draw_text(Geom::Point3d.new(sp0.x + 12, sp0.y + 8, 0),
                         "← #{Biblioteca.fmt(d_esq)}m | #{Biblioteca.fmt(d_dir)}m →",
                         color: Sketchup::Color.new(117, 78, 46), size: 10)
        end
      end

      def getExtents
        bb = Geom::BoundingBox.new
        if @valido
          hmax = @preset['itens'].map { |it| it['h'].to_f }.max.m
          bb.add(@origem)
          bb.add(@origem + vec(Z_AXIS, hmax + 0.2.m))
        end
        bb
      end

      def onLButtonDown(_flags, x, y, view)
        @ip.pick(view, x, y)
        calcular(view)
        unless @valido
          UI.beep
          return
        end
        Pontos.inserir(@preset, @origem, @eixo_x, @normal, @parede_s0, @parede_s1)
        Painel.enviar_pontos
        view.invalidate
      end

      # Digitar altura: 1,10 ou 1.10 (m), 110 ou 8cm (cm), ou 0 (piso). Os demais itens acompanham.
      def onUserText(texto, view)
        s = texto.to_s.strip.tr(',', '.')
        em_cm = s =~ /cm\z/i ? true : false
        em_m  = !em_cm && (s =~ /m\z/i ? true : false)
        num_txt = s.sub(/(cm|m)\z/i, '').strip
        unless num_txt =~ /\A\d+(\.\d+)?\z/
          UI.beep
          return
        end
        v = num_txt.to_f
        v /= 100.0 if em_cm || (!em_m && v > 10)
        delta = v - @preset['itens'][0]['h'].to_f
        @preset['itens'].each { |it| it['h'] = [(it['h'].to_f + delta).round(3), 0.0].max }
        atualizar_vcb
        view.invalidate
      end
    end
  end
end
