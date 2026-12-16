# encoding: UTF-8
# Bolinhas no modelo: mostra em cima de cada peça marcada o que ela é
# (gaveta, porta, basculante...) e destaca a borda das dobradiças.
# Otimizado para não travar com plantas/decoração do 3D Warehouse.
# Usa Sketchup::Overlay (SketchUp 2023 ou mais novo).
module MAVIC
  module Executivo
    module Bolinhas
      PREF = 'MAVIC_Executivo'.freeze
      ID   = 'mavic.executivo.bolinhas'.freeze
      MAX_SEM_MARCA = 50

      # Círculo unitário pré-calculado (evita Math.cos/sin a cada frame)
      CIRCULO_UNIT = (0...14).map do |i|
        a = i * 2.0 * Math::PI / 14.0
        [Math.cos(a), Math.sin(a)]
      end.freeze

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
          'ligado'         => Sketchup.read_default(PREF, 'bol_ligado', true) != false,
          'nomes'          => Sketchup.read_default(PREF, 'bol_nomes', true) != false,
          'sem_marca'      => Sketchup.read_default(PREF, 'bol_sem_marca_v2', false) == true,
          'so_selecionado' => Sketchup.read_default(PREF, 'bol_so_sel', false) == true
        }
      end

      def self.salvar_cfg(d)
        Sketchup.write_default(PREF, 'bol_ligado', d['ligado'] ? true : false)
        Sketchup.write_default(PREF, 'bol_nomes', d['nomes'] ? true : false)
        Sketchup.write_default(PREF, 'bol_sem_marca_v2', d['sem_marca'] ? true : false)
        Sketchup.write_default(PREF, 'bol_so_sel', d['so_selecionado'] ? true : false) if d.key?('so_selecionado')
        @cfg = nil
        aplicar(Sketchup.active_model)
      end

      # ---------- coleta das peças (com posição no mundo) ----------
      def self.inst?(e)
        e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
      end

      # Percorre o modelo achando os móveis (com cache de definições sem móvel).
      # Quando sem_marca está desligado (padrão), só lê peças marcadas — instantâneo
      # mesmo em modelos pesados com plantas, adegas e decoração.
      def self.coletar(model)
        c = cfg
        ativo = model.active_path ? model.active_path.last : nil
        alvo_sel = c['so_selecionado'] ? Marcenaria.movel_da_selecao : nil
        out = []
        @sem_movel = {}
        andar(model.entities, Geom::Transformation.new, ativo, alvo_sel, c['sem_marca'], out, 0)
        out
      end

      def self.andar(ents, tr, ativo, alvo_sel, incluir_sem_marca, out, nivel)
        return false if nivel > 8
        achou = false
        ents.each do |e|
          next unless inst?(e)
          next if e.hidden? || (e.layer && !e.layer.visible?)
          te = tr * e.transformation
          filhos = e.equal?(ativo) ? Geom::Transformation.new : te
          if e.get_attribute(Marcenaria::DICT_MOVEL, 'nome')
            if alvo_sel.nil? || e.equal?(alvo_sel)
              dados_movel(e, te, filhos, ativo, incluir_sem_marca, out)
            end
            achou = true
          else
            d = e.definition
            next if d.nil? || @sem_movel[d.object_id]
            if andar(d.entities, filhos, ativo, alvo_sel, incluir_sem_marca, out, nivel + 1)
              achou = true
            else
              @sem_movel[d.object_id] = true
            end
          end
        end
        achou
      end

      # Coleta peças do móvel respeitando o grupo aberto para edição.
      # Se incluir_sem_marca == false, pula definições inteiras que não têm nenhuma marcação.
      def self.pecas_mundo(ents, tr, ativo, incluir_sem_marca, out = [], nivel = 0, sem_marc = nil)
        return out if nivel > 10
        sem_marc ||= {}
        ents.each do |e|
          next unless inst?(e)
          next if Marcenaria.gerado?(e) || e.hidden?
          fn = e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
          next if fn == 'ignorar'
          t = tr * e.transformation
          prox_tr = e.equal?(ativo) ? Geom::Transformation.new : t
          if !incluir_sem_marca
            if fn
              out << [e, t, fn]
            else
              d = e.definition
              next if d.nil? || sem_marc[d.object_id]
              antes = out.size
              pecas_mundo(d.entities, prox_tr, ativo, false, out, nivel + 1, sem_marc)
              sem_marc[d.object_id] = true if out.size == antes
            end
          elsif fn
            out << [e, t, fn]
          elsif !Marcenaria.tem_filhos?(e)
            out << [e, t, nil]
          elsif Marcenaria.bloco_decorativo?(e) && !Marcenaria.contem_marcadas?(e, sem_marc, nivel + 1)
            # Bloco denso (planta, adega, taças): não explode em centenas de bolinhas
            next
          else
            pecas_mundo(e.definition.entities, prox_tr, ativo, true, out, nivel + 1, sem_marc)
          end
        end
        out
      end

      def self.dados_movel(movel, tm, filhos, ativo, incluir_sem_marca, out)
        frente = movel.get_attribute(Marcenaria::DICT_MOVEL, 'frente') || '-y'
        q = tm * Marcenaria.quadro(frente)
        qi = q.inverse
        sem_marca_n = 0
        pecas_mundo(movel.definition.entities, filhos, ativo, incluir_sem_marca).each do |e, t, f|
          if f.nil?
            next if sem_marca_n >= MAX_SEM_MARCA
          end
          bb = Marcenaria.caixa(e, qi * t)
          if f.nil?
            next if bb.diagonal.to_f < 100.mm.to_f
            sem_marca_n += 1
          end
          x0, x1 = bb.min.x, bb.max.x
          y0 = bb.min.y
          z0, z1 = bb.min.z, bb.max.z
          xm = (x0 + x1) / 2.0
          zm = (z0 + z1) / 2.0
          ym = (bb.min.y + bb.max.y) / 2.0
          w = ->(x, y, z) { Geom::Point3d.new(x, y, z).transform(q) }
          eh_frente = f && Marcenaria::FUNCOES[f] && Marcenaria::FUNCOES[f]['frente']
          item = { e: e, f: f, centro: w.call(xm, eh_frente ? y0 : ym, zm) }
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
      # Conta peças marcadas (incluindo ignorados) rapidamente com cache de definições.
      def self.contar_marcadas(ents, c, sem_marc = {}, nivel = 0)
        return if nivel > 10
        ents.each do |e|
          next unless inst?(e)
          next if Marcenaria.gerado?(e) || e.hidden?
          fn = e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
          if fn
            c[fn] += 1
          else
            d = e.definition
            next if d.nil? || sem_marc[d.object_id]
            antes = c.values.inject(0, :+)
            contar_marcadas(d.entities, c, sem_marc, nivel + 1)
            sem_marc[d.object_id] = true if c.values.inject(0, :+) == antes
          end
        end
      end

      def self.contagem(movel, moveis_cache = nil)
        c = Hash.new(0)
        moveis = movel ? [movel] : (moveis_cache || Marcenaria.buscar_moveis(Sketchup.active_model.entities))
        sem_marc = {}
        moveis.each do |m|
          next unless m && m.valid?
          contar_marcadas(m.definition.entities, c, sem_marc, 0)
        end
        c
      rescue StandardError
        {}
      end

      # peças do móvel com o caminho de grupos até elas (a partir do móvel)
      def self.pecas_caminho(ents, caminho, out, nivel = 0, alvo = nil, sem_marc = nil)
        return out if nivel > 10
        sem_marc ||= {}
        ents.each do |e|
          next unless inst?(e)
          next if Marcenaria.gerado?(e) || e.hidden?
          fn = e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
          if alvo
            if fn == alvo
              out << [e, caminho]
            elsif fn.nil?
              d = e.definition
              next if d.nil? || sem_marc[d.object_id]
              antes = out.size
              pecas_caminho(d.entities, caminho + [e], out, nivel + 1, alvo, sem_marc)
              sem_marc[d.object_id] = true if out.size == antes
            end
          elsif fn || !Marcenaria.tem_filhos?(e)
            out << [e, caminho]
          elsif Marcenaria.bloco_decorativo?(e)
            next
          else
            pecas_caminho(e.definition.entities, caminho + [e], out, nivel + 1, nil, sem_marc)
          end
        end
        out
      end

      # Seleciona no modelo todas as peças de uma marcação ('' = sem marcação).
      def self.selecionar(funcao)
        model = Sketchup.active_model
        movel = Marcenaria.movel_da_selecao
        unless movel
          UI.messagebox('Selecione o móvel (ou entre nele) para selecionar as peças.')
          return
        end
        alvo = funcao.to_s.empty? ? nil : funcao.to_s
        lista = pecas_caminho(movel.definition.entities, [], [], 0, alvo).select { |e, _c| e.get_attribute(Marcenaria::DICT_PECA, 'funcao') == alvo }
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
        ov.sujo! if ov && ov.valid? && ov.enabled?
      end

      def self.ao_mudar_selecao(model)
        return unless model && cfg['so_selecionado']
        ov = (@overlays || {})[model]
        return unless ov && ov.valid? && ov.enabled?
        mv = Marcenaria.movel_da_selecao
        pid = mv ? mv.persistent_id : nil
        return if @ultimo_movel_sel == pid
        @ultimo_movel_sel = pid
        ov.sujo!
        model.active_view.invalidate
      rescue StandardError
        nil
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
          COR_BRANCO = Sketchup::Color.new(255, 255, 255)
          COR_CINZA  = Sketchup::Color.new(150, 146, 138)
          COR_FUNDO  = Sketchup::Color.new(255, 255, 255, 225)

          def initialize
            super(ID, 'MAVIC - Marcações da marcenaria',
                  description: 'Mostra nas peças marcadas o que cada peça é (porta, gaveta...) e o lado das dobradiças.')
            @sujo = true
            @itens = []
            @cores = {}
          end

          def sujo!
            @sujo = true
          end

          def start
            @sujo = true
          end

          def cor_cache(rgb)
            @cores[rgb] ||= Sketchup::Color.new(*rgb)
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
            eye = cam.eye
            dir = cam.direction
            @itens.each do |it|
              next if it[:f].nil? && !c['sem_marca']
              next unless it[:e].valid?
              centro = it[:centro]
              next unless (centro - eye) % dir > 0
              p = view.screen_coords(centro)
              if it[:f].nil?
                circulo(view, p, 4.5, nil, COR_CINZA, 1.4)
                next
              end
              cor_rgb, letra, nome = Bolinhas::ESTILO[it[:f]] || [[80, 80, 80], '?', it[:f]]
              cor = cor_cache(cor_rgb)
              if it[:borda] && (it[:borda][0] - eye) % dir > 0 && (it[:borda][1] - eye) % dir > 0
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
              if it[:seta] && (it[:seta][0] - eye) % dir > 0 && (it[:seta][1] - eye) % dir > 0
                a = view.screen_coords(it[:seta][0])
                b = view.screen_coords(it[:seta][1])
                seta(view, a, b, cor)
                seta(view, b, a, cor)
              end
              r = letra.size > 1 ? 11.5 : 10.0
              circulo(view, p, r + 3, COR_BRANCO, nil, 0) if sel.include?(it[:e])
              circulo(view, p, r, cor, COR_BRANCO, 2)
              view.draw_text(Geom::Point3d.new(p.x, p.y - 7, 0), letra,
                             size: 9, bold: true, color: COR_BRANCO,
                             align: TextAlignCenter)
              rotulo(view, p, r, nome, cor) if c['nomes']
            end
          end

          def circulo(view, p, r, preench, contorno, larg)
            px = p.x
            py = p.y
            pts = Bolinhas::CIRCULO_UNIT.map { |cx, cy| Geom::Point3d.new(px + r * cx, py + r * cy, 0) }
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
            fundo = [
              Geom::Point3d.new(x - 3, y - 1, 0),
              Geom::Point3d.new(x + larg, y - 1, 0),
              Geom::Point3d.new(x + larg, y + 15, 0),
              Geom::Point3d.new(x - 3, y + 15, 0)
            ]
            view.drawing_color = COR_FUNDO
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
