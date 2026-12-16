# encoding: UTF-8
# Bolinhas no modelo: mostra em cima de cada peça do móvel o que ela foi marcada
# (gaveta, porta, basculante...). Nas portas destaca a borda das dobradiças,
# para ver para que lado abre. Peças sem marcação ganham um círculo cinza vazio.
# Usa Sketchup::Overlay (SketchUp 2023 ou mais novo).
module MAVIC
  module Executivo
    module Bolinhas
      PREF = 'MAVIC_Executivo'.freeze
      ID   = 'mavic.executivo.bolinhas'.freeze

      # cor e letra de cada marcação (as mesmas cores do painel)
      ESTILO = {
        'caixaria'     => [[120, 113, 100], 'C',  'Caixaria'],
        'porta_esq'    => [[37, 99, 235],   'P',  'Porta · dobr. esq.'],
        'porta_dir'    => [[124, 58, 237],  'P',  'Porta · dobr. dir.'],
        'basculante'   => [[13, 148, 136],  'B',  'Basculante'],
        'correr'       => [[22, 163, 74],   'CR', 'Porta de correr'],
        'gaveta'       => [[234, 88, 12],   'G',  'Gaveta'],
        'gavetao'      => [[180, 83, 9],    'GV', 'Gavetão'],
        'prateleira'   => [[202, 138, 4],   'PR', 'Prateleira'],
        'fundo'        => [[100, 116, 139], 'F',  'Fundo'],
        'tamponamento' => [[190, 24, 93],   'T',  'Tamponamento'],
        'painel'       => [[146, 98, 58],   'PN', 'Painel / Ripado']
      }.freeze

      def self.disponivel?
        defined?(Sketchup::Overlay) ? true : false
      end

      def self.cfg
        @cfg ||= {
          'ligado'    => Sketchup.read_default(PREF, 'bol_ligado', true) != false,
          'nomes'     => Sketchup.read_default(PREF, 'bol_nomes', true) != false,
          'sem_marca' => Sketchup.read_default(PREF, 'bol_sem_marca', true) != false
        }
      end

      def self.salvar_cfg(d)
        Sketchup.write_default(PREF, 'bol_ligado', d['ligado'] ? true : false)
        Sketchup.write_default(PREF, 'bol_nomes', d['nomes'] ? true : false)
        Sketchup.write_default(PREF, 'bol_sem_marca', d['sem_marca'] ? true : false)
        @cfg = nil
        aplicar(Sketchup.active_model)
      end

      # ---------- coleta das peças (com posição no mundo) ----------
      def self.inst?(e)
        e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
      end

      # Percorre o modelo achando os móveis. Dentro do grupo que está aberto para edição,
      # o SketchUp já informa as transformações das peças em coordenadas do mundo:
      # por isso a transformação acumulada volta a ser a identidade nesse ponto.
      def self.coletar(model)
        ativo = model.active_path ? model.active_path.last : nil
        out = []
        @sem_movel = {} # definições já percorridas sem nenhum móvel dentro (componentes repetidos)
        andar(model.entities, Geom::Transformation.new, ativo, out, 0)
        out
      end

      def self.andar(ents, tr, ativo, out, nivel)
        return false if nivel > 10
        achou = false
        ents.each do |e|
          next unless inst?(e)
          next if e.hidden? || (e.layer && !e.layer.visible?)
          te = tr * e.transformation
          filhos = e.equal?(ativo) ? Geom::Transformation.new : te
          if e.get_attribute(Marcenaria::DICT_MOVEL, 'nome')
            dados_movel(e, te, filhos, ativo, out)
            achou = true
          elsif !@sem_movel[e.definition]
            if andar(e.definition.entities, filhos, ativo, out, nivel + 1)
              achou = true
            else
              @sem_movel[e.definition] = true
            end
          end
        end
        achou
      end

      # Peça = instância marcada ou sem sub-instâncias (mesma regra da Marcenaria.pecas),
      # respeitando o grupo aberto para edição.
      def self.pecas_mundo(ents, tr, ativo, out = [], nivel = 0)
        return out if nivel > 10
        ents.each do |e|
          next unless inst?(e)
          next if Marcenaria.gerado?(e) || e.hidden?
          fn = e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
          next if fn == 'ignorar'
          t = tr * e.transformation
          if fn || !Marcenaria.tem_filhos?(e)
            out << [e, t]
          else
            pecas_mundo(e.definition.entities, e.equal?(ativo) ? Geom::Transformation.new : t, ativo, out, nivel + 1)
          end
        end
        out
      end

      def self.dados_movel(movel, tm, filhos, ativo, out)
        frente = movel.get_attribute(Marcenaria::DICT_MOVEL, 'frente') || '-y'
        q = tm * Marcenaria.quadro(frente)    # quadro do móvel no mundo (x = direita de quem olha, y = para dentro)
        qi = q.inverse
        pecas_mundo(movel.definition.entities, filhos, ativo).each do |e, t|
          f = e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
          bb = Marcenaria.caixa(e, qi * t)
          # Não polui com bolinhas cinzas em mini peças não-marcadas (parafusos, botões de aparelho, etc.)
          next if f.nil? && bb.diagonal.to_f < 60.mm.to_f
          x0, x1 = bb.min.x, bb.max.x
          y0 = bb.min.y
          z0, z1 = bb.min.z, bb.max.z
          xm = (x0 + x1) / 2.0
          zm = (z0 + z1) / 2.0
          ym = (bb.min.y + bb.max.y) / 2.0
          w = ->(x, y, z) { Geom::Point3d.new(x, y, z).transform(q) }
          item = { e: e, f: f, centro: w.call(xm, f && Marcenaria::FUNCOES[f] && Marcenaria::FUNCOES[f]['frente'] ? y0 : ym, zm) }
          case f
          when 'porta_esq' then item[:borda] = [w.call(x0, y0, z0), w.call(x0, y0, z1)]
          when 'porta_dir' then item[:borda] = [w.call(x1, y0, z0), w.call(x1, y0, z1)]
          when 'basculante' then item[:borda] = [w.call(x0, y0, z1), w.call(x1, y0, z1)]
          when 'correr' then item[:seta] = [w.call(x0 + (x1 - x0) * 0.2, y0, zm), w.call(x1 - (x1 - x0) * 0.2, y0, zm)]
          end
          out << item
        end
      end

      # ---------- painel: contagem e seleção ----------
      def self.contagem(movel)
        c = Hash.new(0)
        moveis = movel ? [movel] : Marcenaria.buscar_moveis(Sketchup.active_model.entities)
        moveis.each do |m|
          Marcenaria.pecas(m.definition.entities, Geom::Transformation.new).each do |e, _t|
            c[e.get_attribute(Marcenaria::DICT_PECA, 'funcao') || ''] += 1
          end
        end
        c
      rescue StandardError
        {}
      end

      # peças do móvel com o caminho de grupos até elas (a partir do móvel)
      def self.pecas_caminho(ents, caminho, out, nivel = 0)
        return out if nivel > 10
        ents.each do |e|
          next unless inst?(e)
          next if Marcenaria.gerado?(e) || e.hidden?
          if e.get_attribute(Marcenaria::DICT_PECA, 'funcao') || !Marcenaria.tem_filhos?(e)
            out << [e, caminho]
          else
            pecas_caminho(e.definition.entities, caminho + [e], out, nivel + 1)
          end
        end
        out
      end

      # Seleciona no modelo todas as peças de uma marcação ('' = sem marcação).
      # Se preciso, abre o móvel para edição (seleção só vale no grupo aberto).
      def self.selecionar(funcao)
        model = Sketchup.active_model
        movel = Marcenaria.movel_da_selecao
        unless movel
          UI.messagebox('Selecione o móvel (ou entre nele) para selecionar as peças.')
          return
        end
        alvo = funcao.to_s.empty? ? nil : funcao.to_s
        lista = pecas_caminho(movel.definition.entities, [], []).select { |e, _c| e.get_attribute(Marcenaria::DICT_PECA, 'funcao') == alvo }
        if lista.empty?
          UI.messagebox('Nenhuma peça com essa marcação neste móvel.')
          return
        end
        grupos = lista.group_by { |_e, c| c }
        caminho, itens = grupos.max_by { |_c, l| l.size }
        ate_movel = Marcenaria.encontrar_caminho(model.entities, movel) || [movel]
        novo = ate_movel + caminho
        if model.respond_to?(:active_path=) && (model.active_path || []) != novo
          begin
            model.active_path = novo
          rescue StandardError
            UI.messagebox('Entre no móvel (duplo clique) e tente de novo.')
            return
          end
        end
        model.selection.clear
        model.selection.add(itens.map(&:first))
        if grupos.size > 1
          Sketchup.status_text = "MAVIC Executivo: #{itens.size} de #{lista.size} peças selecionadas (as outras estão em outro subgrupo)."
        end
        model.active_view.invalidate
      end

      # ---------- overlay ----------
      def self.aplicar(model)
        return unless disponivel? && model
        @overlays ||= {}
        ov = @overlays[model]
        unless ov && ov.valid?
          ov = Desenho.new
          return unless model.overlays.add(ov)
          @overlays[model] = ov
          model.add_observer(Observador.instancia)
        end
        ov.enabled = cfg['ligado']
        ov.sujo!
        model.active_view.invalidate
      rescue StandardError => e
        puts "[MAVIC Executivo] Bolinhas: #{e.message}"
      end

      def self.sujar(model)
        ov = (@overlays || {})[model]
        ov.sujo! if ov && ov.valid?
      end

      def self.temporario(model, ativo)
        ov = (@overlays || {})[model]
        return nil unless ov && ov.valid?
        ant = ov.enabled?
        ov.enabled = ativo
        ant
      rescue StandardError
        nil
      end

      if disponivel?
        class Desenho < Sketchup::Overlay
          def initialize
            super(ID, 'MAVIC - Marcações da marcenaria',
                  description: 'Bolinhas que mostram o que cada peça do móvel é (porta, gaveta...) e o lado das dobradiças.')
            @sujo = true
            @itens = []
          end

          def sujo!
            @sujo = true
          end

          def start
            @sujo = true
          end

          def draw(view)
            if @sujo
              @itens = Bolinhas.coletar(view.model) rescue []
              @sujo = false
            end
            return if @itens.empty?
            c = Bolinhas.cfg
            sel = view.model.selection
            cam = view.camera
            frente = ->(pt) { (pt - cam.eye) % cam.direction > 0 }
            @itens.each do |it|
              next if it[:f].nil? && !c['sem_marca']
              next unless it[:e].valid? && frente.call(it[:centro])
              p = view.screen_coords(it[:centro])
              if it[:f].nil?
                circulo(view, p, 5, nil, Sketchup::Color.new(150, 150, 140), 1.5)
                next
              end
              cor_rgb, letra, nome = Bolinhas::ESTILO[it[:f]] || [[80, 80, 80], '?', it[:f]]
              cor = Sketchup::Color.new(*cor_rgb)
              if it[:borda] && it[:borda].all?(&frente)
                a = view.screen_coords(it[:borda][0])
                b = view.screen_coords(it[:borda][1])
                view.line_stipple = '-'
                view.line_width = 1.5
                view.drawing_color = cor
                meio = Geom::Point3d.new((a.x + b.x) / 2.0, (a.y + b.y) / 2.0, 0)
                view.draw2d(GL_LINES, [p, meio])
                view.line_stipple = ''
                view.line_width = 5
                view.draw2d(GL_LINES, [a, b])
              end
              if it[:seta] && it[:seta].all?(&frente)
                a = view.screen_coords(it[:seta][0])
                b = view.screen_coords(it[:seta][1])
                seta(view, a, b, cor)
                seta(view, b, a, cor)
              end
              r = letra.size > 1 ? 12 : 10
              circulo(view, p, r + 3, Sketchup::Color.new(255, 255, 255), nil, 0) if sel.include?(it[:e])
              circulo(view, p, r, cor, Sketchup::Color.new(255, 255, 255), 2)
              view.draw_text(Geom::Point3d.new(p.x, p.y - 7, 0), letra,
                             size: 9, bold: true, color: Sketchup::Color.new(255, 255, 255),
                             align: TextAlignCenter)
              rotulo(view, p, r, nome, cor) if c['nomes']
            end
          end

          def circulo(view, p, r, preench, contorno, larg)
            pts = (0..20).map { |i| a = i * Math::PI / 10; Geom::Point3d.new(p.x + r * Math.cos(a), p.y + r * Math.sin(a), 0) }
            if preench
              view.drawing_color = preench
              view.draw2d(GL_POLYGON, pts)
            end
            return unless contorno
            view.line_stipple = ''
            view.line_width = larg
            view.drawing_color = contorno
            view.draw2d(GL_LINE_LOOP, pts)
          end

          def seta(view, de, para, cor)
            view.line_stipple = ''
            view.line_width = 2.5
            view.drawing_color = cor
            view.draw2d(GL_LINES, [de, para])
            v = para - de
            return if v.length < 1
            v.normalize!
            n = Geom::Vector3d.new(-v.y, v.x, 0)
            t = 7
            b1 = para.offset(Geom::Vector3d.new(-v.x * t + n.x * t * 0.6, -v.y * t + n.y * t * 0.6, 0))
            b2 = para.offset(Geom::Vector3d.new(-v.x * t - n.x * t * 0.6, -v.y * t - n.y * t * 0.6, 0))
            view.draw2d(GL_TRIANGLES, [para, b1, b2])
          end

          def rotulo(view, p, r, texto, cor)
            x = p.x + r + 5
            y = p.y - 7
            larg = texto.size * 6.2 + 8
            fundo = [[x - 3, y - 1], [x + larg, y - 1], [x + larg, y + 15], [x - 3, y + 15]].map { |a, b| Geom::Point3d.new(a, b, 0) }
            view.drawing_color = Sketchup::Color.new(255, 255, 255, 215)
            view.draw2d(GL_QUADS, fundo)
            view.draw_text(Geom::Point3d.new(x + 1, y, 0), texto, size: 9, bold: true, color: cor)
          end
        end

        class Observador < Sketchup::ModelObserver
          def self.instancia
            @instancia ||= new
          end

          def onTransactionCommit(m)
            Bolinhas.sujar(m)
          end

          def onTransactionUndo(m)
            Bolinhas.sujar(m)
          end

          def onTransactionRedo(m)
            Bolinhas.sujar(m)
          end

          def onActivePathChanged(m)
            Bolinhas.sujar(m)
          end
        end

        class ObservadorApp < Sketchup::AppObserver
          def onNewModel(m)
            Bolinhas.aplicar(m)
          end

          def onOpenModel(m)
            Bolinhas.aplicar(m)
          end
        end

        unless @app_observado
          Sketchup.add_observer(ObservadorApp.new)
          @app_observado = true
        end
      end
    end
  end
end
