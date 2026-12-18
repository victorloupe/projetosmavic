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
        'painel'       => [[146, 98, 58],   'PN', 'Painel / Ripado'],
        'mesa'         => [[133, 77, 14],   'M',  'Mesa'],
        'nomeada'      => [[8, 145, 178],   'N',  'Peça com nome'],
        'decoracao'    => [[192, 38, 211],  'D',  'Decoração'],
        'eletro'       => [[41, 37, 36],    'EL', 'Eletrodoméstico']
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
          eh_frente = f && Marcenaria::FUNCOES[f] && Marcenaria::FUNCOES[f]['frente']
          # cada porta/gaveta usa a própria orientação (móvel em L: o lado de lá também ganha o triângulo)
          qp = eh_frente ? Marcenaria.quadro_peca(e, t, q) : q
          bb = Marcenaria.caixa(e, qp.equal?(q) ? qi * t : qp.inverse * t)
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
          w = ->(x, y, z) { Geom::Point3d.new(x, y, z).transform(qp) }
          item = {
            e: e,
            f: f,
            centro: w.call(xm, eh_frente ? y0 : ym, zm),
            cantos: f ? [
              w.call(x0, y0, z0), w.call(x1, y0, z0), w.call(x1, y0, z1), w.call(x0, y0, z1)
            ] : nil
          }
          item[:nome] = e.get_attribute(Marcenaria::DICT_PECA, 'nome_peca').to_s if f == 'nomeada'
          case f
          when 'porta_esq'
            item[:borda] = [w.call(x0, y0, z0), w.call(x0, y0, z1)]
            item[:tri]   = [w.call(x1, y0, z1), w.call(x0, y0, zm), w.call(x1, y0, z0)]
          when 'porta_dir'
            item[:borda] = [w.call(x1, y0, z0), w.call(x1, y0, z1)]
            item[:tri]   = [w.call(x0, y0, z1), w.call(x1, y0, zm), w.call(x0, y0, z0)]
          when 'basculante'
            item[:borda] = [w.call(x0, y0, z1), w.call(x1, y0, z1)]
            item[:tri]   = [w.call(x0, y0, z0), w.call(xm, y0, z1), w.call(x1, y0, z0)]
          when 'correr'
            item[:seta] = [w.call(x0 + (x1 - x0) * 0.2, y0, zm), w.call(x1 - (x1 - x0) * 0.2, y0, zm)]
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

      # Lista detalhada de cada peça marcada do móvel (para inspecionar, selecionar, inverter ou desmarcar no painel)
      def self.listar_marcadas(movel)
        return [] unless movel && movel.valid?
        m = Sketchup.active_model
        sel = m.selection
        frente = movel.get_attribute(Marcenaria::DICT_MOVEL, 'frente') || '-y'
        inv = Marcenaria.quadro(frente).inverse
        itens = []
        sem_marc = {}
        coletar = lambda do |ents, tr, nivel|
          return if nivel > 10
          ents.each do |e|
            next unless inst?(e) && !Marcenaria.gerado?(e) && !e.hidden?
            t = tr * e.transformation
            fn = e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
            if fn
              bb = Marcenaria.caixa(e, inv * t)
              larg = bb.width.to_f
              # frente "de lado" (móvel em L): a largura real está no outro eixo
              larg = bb.height.to_f if Marcenaria::FUNCOES[fn] && Marcenaria::FUNCOES[fn]['frente'] && larg < bb.height.to_f * 0.5
              l = (larg * 2.54).round
              a = (bb.depth.to_f * 2.54).round
              nm = e.name.to_s.strip
              nm = '' if nm =~ /\AGroup#\d+\z/i
              if fn == 'nomeada'
                pn = e.get_attribute(Marcenaria::DICT_PECA, 'nome_peca').to_s
                nm = pn unless pn.empty?
              end
              if fn == 'eletro'
                en = e.get_attribute(Marcenaria::DICT_PECA, 'eletro_nome').to_s
                nm = en unless en.empty?
                nm = [nm, e.get_attribute(Marcenaria::DICT_PECA, 'eletro_mostrar') == false ? 'oculto (nome no vão)' : 'aparece'].reject(&:empty?).join(' · ')
              end
              itens << {
                'pid'  => e.persistent_id,
                'f'    => fn,
                'nome' => nm,
                'dims' => (l > 0 || a > 0) ? "#{l}×#{a} cm" : '',
                'sel'  => sel.include?(e)
              }
            else
              d = e.definition
              next if d.nil? || sem_marc[d.object_id]
              antes = itens.size
              coletar.call(d.entities, t, nivel + 1)
              sem_marc[d.object_id] = true if itens.size == antes
            end
          end
        end
        coletar.call(movel.definition.entities, Geom::Transformation.new, 0)
        itens
      rescue StandardError
        []
      end

      # Seleciona uma peça específica pelo persistent_id (se já for a única selecionada, tira a seleção)
      def self.selecionar_peca(pid)
        m = Sketchup.active_model
        e = m.find_entity_by_persistent_id(pid.to_i)
        return unless e && e.valid?
        if m.selection.size == 1 && m.selection.include?(e)
          limpar_selecao
          return
        end
        cam = Marcenaria.encontrar_caminho(m.entities, e)
        return unless cam && !cam.empty?
        pais = cam[0...-1]
        if m.respond_to?(:active_path=) && (m.active_path || []) != pais
          m.active_path = pais rescue nil
        end
        m.selection.clear
        m.selection.add(e)
        m.active_view.invalidate
      rescue StandardError => err
        puts "[MAVIC Executivo] selecionar_peca: #{err.message}"
      end

      # Tira a seleção atual no SketchUp (mantém o móvel ativo se estiver aberto)
      def self.limpar_selecao
        m = Sketchup.active_model
        return unless m
        m.selection.clear
        m.active_view.invalidate
      rescue StandardError
        nil
      end

      # Remove a marcação de uma única peça pelo persistent_id
      def self.desmarcar_peca(pid)
        m = Sketchup.active_model
        e = m.find_entity_by_persistent_id(pid.to_i)
        return unless e && e.valid?
        m.start_operation('MAVIC - Remover marcação', true)
        Marcenaria.aplicar_funcao(e, 'limpar')
        m.commit_operation
        sujar(m)
        m.active_view.invalidate
      end

      # Inverte dobradiça esquerda ↔ direita em uma porta já marcada
      def self.inverter_porta(pid)
        m = Sketchup.active_model
        e = m.find_entity_by_persistent_id(pid.to_i)
        return unless e && e.valid?
        atual = e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
        novo = atual == 'porta_esq' ? 'porta_dir' : (atual == 'porta_dir' ? 'porta_esq' : nil)
        return unless novo
        m.start_operation('MAVIC - Inverter dobradiça', true)
        e.set_attribute(Marcenaria::DICT_PECA, 'funcao', novo)
        m.commit_operation
        sujar(m)
        m.active_view.invalidate
      end

      # Remove todas as marcações de peças dentro do móvel (mantendo o móvel definido)
      def self.desmarcar_todas(movel)
        return unless movel && movel.valid?
        m = Sketchup.active_model
        m.start_operation('MAVIC - Desmarcar peças do móvel', true)
        tf = m.layers[Marcenaria::TAG_FRENTES]
        ti = m.layers[Marcenaria::TAG_IGNORAR]
        padrao = m.layers[0]
        sem_marc = {}
        limpar = lambda do |ents, nivel|
          return if nivel > 10
          ents.each do |e|
            next unless inst?(e) && !Marcenaria.gerado?(e)
            if e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
              e.delete_attribute(Marcenaria::DICT_PECA)
              e.layer = padrao if Marcenaria.tag_de_peca?(e.layer)
            else
              d = e.definition
              next if d.nil? || sem_marc[d.object_id]
              limpar.call(d.entities, nivel + 1)
            end
          end
        end
        limpar.call(movel.definition.entities, 0)
        m.commit_operation
        sujar(m)
        m.active_view.invalidate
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

      # ---------- prévia da frente do móvel (placa "FRENTE" no 3D enquanto edita) ----------
      # ent = móvel (ou grupo selecionado ainda sem definir), frente = '-y' | '+y' | '-x' | '+x'; nil limpa
      def self.previa_frente(model, ent, frente)
        @previa = nil
        @ent_tela = nil
        if ent && ent.valid? && Marcenaria::FRENTES.key?(frente)
          w = Marcenaria.tr_conteudo(ent)
          q = Marcenaria.quadro(frente)
          bb = Geom::BoundingBox.new
          db = Marcenaria.caixa_conteudo(ent)
          8.times { |i| bb.add(db.corner(i).transform(q.inverse)) } unless db.empty?
          @previa = { tw: w * q, bb: bb } unless bb.empty?
          novo = !@ent_tela_ant.equal?(ent)
          @ent_tela = ent
          @ent_tela_ant = ent
          enviar_lados_tela(model.active_view, novo)
          observar_camera(model.active_view)
        end
        # a placa aparece mesmo com as Etiquetas 3D desligadas (liga o desenho só para ela)
        aplicar(model) unless (@overlays || {})[model]
        ov = (@overlays || {})[model]
        ov.enabled = (@previa ? true : cfg['ligado']) if ov && ov.valid?
        model.active_view.invalidate
      rescue StandardError => e
        puts "[MAVIC Executivo] Prévia frente: #{e.message}"
      end

      # Manda ao painel onde cada lado do móvel está na tela (só quando muda)
      def self.enviar_lados_tela(view, forcar = false)
        return unless @ent_tela && @ent_tela.valid?
        mapa = Marcenaria.lados_na_tela(@ent_tela, view)
        return unless mapa
        return if !forcar && mapa == @ultimo_mapa
        @ultimo_mapa = mapa
        Painel.enviar('receberLadosTela', mapa.merge('pid' => @ent_tela.persistent_id))
      rescue StandardError
        nil
      end

      class ObservadorCamera < Sketchup::ViewObserver
        def onViewChanged(view)
          Bolinhas.enviar_lados_tela(view)
        end
      end

      def self.observar_camera(view)
        return if @obs_camera
        @obs_camera = ObservadorCamera.new
        view.add_observer(@obs_camera)
      rescue StandardError
        @obs_camera = nil
      end

      def self.previa
        @previa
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
            (@cores ||= {})[rgb] ||= Sketchup::Color.new(*rgb)
          end

          def draw(view)
            desenhar_previa_frente(view)
            return unless Bolinhas.cfg['ligado']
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
              nome = it[:nome].capitalize if it[:nome] && !it[:nome].empty?
              cor = cor_cache(cor_rgb)
              selecionada = sel.include?(it[:e])

              # Destaca o contorno e preenchimento suave da peça quando ela está selecionada!
              if selecionada && it[:cantos] && it[:cantos].all? { |pt| (pt - eye) % dir > 0 }
                pts2 = it[:cantos].map { |pt| view.screen_coords(pt) }
                view.drawing_color = Sketchup::Color.new(cor_rgb[0], cor_rgb[1], cor_rgb[2], 65)
                view.draw2d(GL_QUADS, pts2)
                view.line_stipple = ''
                view.line_width = 3
                view.drawing_color = cor
                view.draw2d(GL_LINE_LOOP, pts2)
              end

              # Triângulo completo de abertura + barra grossa na borda da dobradiça
              if it[:tri] && it[:tri].all? { |pt| (pt - eye) % dir > 0 }
                t0 = view.screen_coords(it[:tri][0])
                t1 = view.screen_coords(it[:tri][1])
                t2 = view.screen_coords(it[:tri][2])
                view.line_stipple = '-'
                view.line_width = 2.5
                view.drawing_color = cor
                view.draw2d(GL_LINES, [t0, t1, t2, t1])
              end
              if it[:borda] && (it[:borda][0] - eye) % dir > 0 && (it[:borda][1] - eye) % dir > 0
                a = view.screen_coords(it[:borda][0])
                b = view.screen_coords(it[:borda][1])
                view.line_stipple = ''
                view.line_width = 6
                view.drawing_color = cor
                view.draw2d(GL_LINES, [a, b])
              end
              if it[:seta] && (it[:seta][0] - eye) % dir > 0 && (it[:seta][1] - eye) % dir > 0
                a = view.screen_coords(it[:seta][0])
                b = view.screen_coords(it[:seta][1])
                seta(view, a, b, cor)
                seta(view, b, a, cor)
              end
              r = letra.size > 1 ? 11.5 : 10.0
              circulo(view, p, r + 3.5, COR_BRANCO, cor, 2) if selecionada
              circulo(view, p, r, cor, COR_BRANCO, 2)
              view.draw_text(Geom::Point3d.new(p.x, p.y - 7, 0), letra,
                             size: 9, bold: true, color: COR_BRANCO,
                             align: TextAlignCenter)
              rotulo(view, p, r, nome, cor) if c['nomes']
            end
          end

          # Placa vermelha translúcida na face da frente + seta saindo do móvel + etiqueta "FRENTE"
          def desenhar_previa_frente(view)
            pv = Bolinhas.previa
            return unless pv
            bb = pv[:bb]
            tw = pv[:tw]
            x0, x1 = bb.min.x, bb.max.x
            y0 = bb.min.y
            z0, z1 = bb.min.z, bb.max.z
            xm = (x0 + x1) / 2.0
            zm = (z0 + z1) / 2.0
            w = ->(x, y, z) { Geom::Point3d.new(x, y, z).transform(tw) }
            # tudo em 2D por cima do desenho (a frente costuma coincidir com as portas e sumiria atrás delas)
            olho = view.camera.eye
            dirc = view.camera.direction
            na_frente = ->(pt) { (pt - olho) % dirc > 0 }
            face = [w.call(x0, y0, z0), w.call(x1, y0, z0), w.call(x1, y0, z1), w.call(x0, y0, z1)]
            vermelho = Sketchup::Color.new(197, 48, 48)
            if face.all? { |pt| na_frente.call(pt) }
              f2 = face.map { |pt| view.screen_coords(pt) }
              view.drawing_color = Sketchup::Color.new(197, 48, 48, 80)
              view.draw2d(GL_QUADS, f2)
              view.line_stipple = ''
              view.line_width = 4
              view.drawing_color = vermelho
              view.draw2d(GL_LINE_LOOP, f2)
            end
            # seta no piso, saindo da frente para fora
            comp = [[(x1 - x0) * 0.35, 450.mm.to_f].max, 900.mm.to_f].min
            asa = comp * 0.28
            zb = z0 + 5.mm.to_f
            pts = [w.call(xm, y0, zb), w.call(xm, y0 - comp, zb),
                   w.call(xm - asa * 0.7, y0 - comp + asa, zb), w.call(xm + asa * 0.7, y0 - comp + asa, zb)]
            if pts.all? { |pt| na_frente.call(pt) }
              base, ponta, a1, a2 = pts.map { |pt| view.screen_coords(pt) }
              view.line_stipple = ''
              view.line_width = 6
              view.drawing_color = vermelho
              view.draw2d(GL_LINES, [base, ponta])
              view.draw2d(GL_TRIANGLES, [ponta, a1, a2])
            end
            # etiqueta no meio da face
            sp = view.screen_coords(w.call(xm, y0, zm))
            txt = 'FRENTE'
            larg = 86.0
            fundo = [
              Geom::Point3d.new(sp.x - larg / 2, sp.y - 13, 0), Geom::Point3d.new(sp.x + larg / 2, sp.y - 13, 0),
              Geom::Point3d.new(sp.x + larg / 2, sp.y + 13, 0), Geom::Point3d.new(sp.x - larg / 2, sp.y + 13, 0)
            ]
            view.drawing_color = vermelho
            view.draw2d(GL_QUADS, fundo)
            view.draw_text(Geom::Point3d.new(sp.x, sp.y - 9, 0), txt, size: 12, bold: true,
                           color: COR_BRANCO, align: TextAlignCenter)
          rescue StandardError
            nil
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
