# encoding: UTF-8
require 'json'
require 'base64'

module MAVIC
  module Executivo
    # Gera o caderno do executivo no LayOut (SketchUp Pro 2018+), no estilo de prancha A3 deitada:
    # cabeçalho (notas + ambiente), cada móvel com o nome em vermelho, perspectiva com chamadas
    # de material à esquerda e as vistas cotadas à direita; vários móveis por folha quando cabem,
    # separados por linha tracejada; carimbo em faixa no rodapé.
    module Prancha
      MM = 1.0 / 25.4
      FOLHAS  = { 'A3' => [420.0, 297.0], 'A2' => [594.0, 420.0] }.freeze
      MARGEM  = 10.0
      CABECALHO = 16.0 # faixa de cima: notas e nome do ambiente
      RODAPE  = 16.0   # carimbo em faixa
      GAP     = 6.0
      TITULO  = 9.0    # título embaixo de cada vista
      TT      = 8.0    # nome do móvel (vermelho) em cima da seção
      SEP     = 7.0    # espaço da linha tracejada entre móveis
      CHAMADA = 40.0   # largura dos textos das chamadas da perspectiva
      VERMELHO = [180, 35, 24].freeze
      BRONZE   = [146, 98, 58].freeze
      BRONZE2  = [117, 78, 46].freeze
      ALABASTRO = [250, 249, 246].freeze
      AREIA    = [243, 239, 233].freeze
      PRETO    = [28, 27, 25].freeze
      CINZA    = [107, 101, 93].freeze
      BRANCO   = [255, 255, 255].freeze
      ORDEM_VISTAS = [
        ['frontal', 'Vista frontal',      '02', 'VISTA FRONTAL'],
        ['sem',     'Frontal sem portas', '03', 'VISTA FRONTAL - INTERNA'],
        ['corte',   'Corte lateral',      '04', 'CORTE LATERAL'],
        ['planta',  'Planta',             '01', 'VISTA SUPERIOR']
      ].freeze
      CONFIG_PADRAO = { 'folha' => 'A3', 'escala' => 'auto', 'ambiente' => '', 'cliente' => '',
                        'responsavel' => 'Victor Lourenço Pereira - Eng. Civil',
                        'marcenaria' => true, 'eletrica' => true, 'hidraulica' => true,
                        'vistas_paredes' => false, 'inverter_cortes' => false }.freeze

      def self.model
        Sketchup.active_model
      end

      def self.disponivel?
        defined?(Layout::Document) ? true : false
      end

      def self.config
        txt = model.get_attribute(Marcenaria::DICT_CFG, 'prancha')
        CONFIG_PADRAO.merge(txt ? JSON.parse(txt) : {})
      rescue StandardError
        CONFIG_PADRAO.dup
      end

      def self.salvar_config(cfg)
        model.set_attribute(Marcenaria::DICT_CFG, 'prancha', JSON.generate(config.merge(cfg)))
      end

      # ---------- quais móveis ----------
      def self.moveis_alvo
        sel = model.selection.to_a.select { |e| Marcenaria.inst?(e) }
        out = []
        sel.each do |e|
          if e.get_attribute(Marcenaria::DICT_MOVEL, 'nome')
            out << e unless out.include?(e)
          else
            Marcenaria.buscar_moveis(e.definition.entities, out)
          end
        end
        if out.empty?
          mv = Marcenaria.movel_da_selecao
          out = mv ? [mv] : (sel.empty? ? Marcenaria.buscar_moveis(model.entities) : [])
        end
        out.sort_by { |e| e.get_attribute(Marcenaria::DICT_MOVEL, 'nome').to_s.downcase }
      end

      def self.info_alvo
        if model.selection.empty? && !Marcenaria.movel_da_selecao
          return { 'todos' => true, 'qtd' => 0, 'nomes' => [] }
        end
        mv = moveis_alvo
        { 'qtd' => mv.size, 'nomes' => mv.map { |e| e.get_attribute(Marcenaria::DICT_MOVEL, 'nome') } }
      rescue StandardError
        { 'qtd' => 0, 'nomes' => [] }
      end

      # ---------- desenho no LayOut ----------
      def self.add(ent)
        @doc.add_entity(ent, @camada, @pagina)
        ent
      end

      def self.estilo(ent)
        st = ent.style
        yield st
        ent.style = st
        ent
      end

      def self.texto(str, x, y, tam = 8, negrito = false, ancora = nil)
        ancora ||= Layout::FormattedText::ANCHOR_TYPE_TOP_LEFT
        t = add(Layout::FormattedText.new(str.to_s, Geom::Point2d.new(x * MM, y * MM), ancora))
        estilo(t) do |st|
          st.font_size = tam
          st.text_bold = negrito
        end
      end

      def self.caixa_texto(str, x, y, w, h, tam = 7)
        t = add(Layout::FormattedText.new(str.to_s, Geom::Bounds2d.new(x * MM, y * MM, w * MM, h * MM)))
        estilo(t) { |st| st.font_size = tam }
      end

      def self.retangulo(x, y, w, h, traco = 0.5)
        r = add(Layout::Rectangle.new(Geom::Bounds2d.new(x * MM, y * MM, w * MM, h * MM)))
        estilo(r) do |st|
          st.solid_filled = false
          st.stroke_width = traco
        end
      end

      def self.linha(x1, y1, x2, y2, traco = 0.35)
        l = add(Layout::Path.new(Geom::Point2d.new(x1 * MM, y1 * MM), Geom::Point2d.new(x2 * MM, y2 * MM)))
        estilo(l) { |st| st.stroke_width = traco }
      end

      def self.cor(rgb)
        Sketchup::Color.new(*rgb)
      end

      # título embaixo da vista: "VISTA FRONTAL" em negrito e a escala em bronze
      def self.titulo_vista(nome, escala, x, y)
        texto_cor(nome, x, y, 8, true, PRETO)
        texto_cor(escala ? "ESC. 1:#{escala}" : 'SEM ESCALA', x, y + 4, 5.5, true, BRONZE)
      end

      def self.texto_cor(str, x, y, tam, negrito, rgb, ancora = nil)
        t = texto(str, x, y, tam, negrito, ancora)
        estilo(t) { |st| st.text_color = cor(rgb) } rescue nil
        t
      end

      def self.retangulo_cheio(x, y, w, h, rgb)
        r = add(Layout::Rectangle.new(Geom::Bounds2d.new(x * MM, y * MM, w * MM, h * MM)))
        estilo(r) do |st|
          st.solid_filled = true
          st.fill_color = cor(rgb)
          st.stroke_width = 0.1
          st.stroke_color = cor(rgb)
        end
      end

      def self.linha_tracejada(x1, x2, y)
        x = x1
        while x < x2
          linha(x, y, [x + 2.5, x2].min, y, 0.3)
          x += 4.0
        end
      end

      # ---------- chamadas de material na perspectiva ----------
      def self.chamadas(mv)
        cam = Marcenaria.encontrar_caminho(model.entities, mv)
        return [] unless cam
        w = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
        tw = w * Marcenaria.quadro(Marcenaria.dados_movel(mv)['frente'])
        cfgm = Marcenaria.materiais_cfg
        ocultos = Marcenaria.materiais_ocultos
        grupos = {}
        Marcenaria.ler_pecas(mv, so_marcadas: true).each do |x|
          mat = Marcenaria.material_de(x['e'])
          next unless mat
          next if ocultos.include?(mat.name)
          desc = cfgm[mat.name].to_s.strip
          desc = mat.display_name if desc.empty?
          next if desc.empty?
          grupo = x['f'] && Marcenaria::FUNCOES[x['f']] ? Marcenaria::FUNCOES[x['f']]['grupo'] : 'Caixaria'
          esp = Marcenaria.espessura(x['e'], x['bb'])
          chave = [grupo, desc]
          vol = x['bb'].width.to_f * x['bb'].depth.to_f
          reg = (grupos[chave] ||= { 'x' => x, 'vol' => vol, 'esps' => [] })
          if vol > reg['vol']
            reg['x'] = x
            reg['vol'] = vol
          end
          reg['esps'] << esp if esp && esp >= 3 && esp <= 120 && !reg['esps'].include?(esp)
        end
        grupos.map do |(grupo, desc), reg|
          esps = reg['esps'].sort
          t = "#{grupo} em #{desc}"
          t += " #{esps.join('/')}mm" if !esps.empty? && esps.size <= 2 && desc !~ /mm/i
          bb = reg['x']['bb']
          pt = Geom::Point3d.new((bb.min.x + bb.max.x) / 2.0, bb.min.y, (bb.min.z + bb.max.z) / 2.0).transform(tw)
          [t, pt]
        end
      rescue StandardError => e
        puts "[MAVIC Executivo] Chamadas: #{e.message}"
        []
      end

      # Quebra texto longo em 2 linhas curtas para ficar elegante à esquerda da chamada
      def self.quebrar_chamada(t)
        s = t.to_s.strip
        return s if s.size <= 26
        meio = s.rindex(' ', 26) || s.index(' ', 26)
        meio ? "#{s[0...meio]}\n#{s[(meio + 1)..-1]}" : s
      end

      # Textos à esquerda da perspectiva (colados à linha, dentro da margem) + pontinho bronze na peça
      def self.desenhar_chamadas(v, lista, x, y, h)
        alvos = lista.map do |t, p3|
          p2 = v.model_to_paper_point(p3) rescue nil
          p2 ? [t, p2] : nil
        end.compact.sort_by { |_, p2| p2.y }
        n = alvos.size
        return if n.zero?

        min_px = alvos.map { |_, p2| p2.x / MM }.min
        # Fim da linha (lado direito do texto) pertinho do móvel, mas garantindo folga para o texto não sair da folha
        lx = [[min_px - 10.0, x + CHAMADA].max, MARGEM + 44.0].max
        alt = [[h / n, 14.0].min, 8.5].max
        topo = y + (h - alt * n) / 2.0
        topo = [topo, y + 3.0].max

        alvos.each_with_index do |(t, p2), i|
          ty = topo + i * alt + alt / 2.0
          txt = quebrar_chamada(t)
          ft = add(Layout::FormattedText.new(txt, Geom::Point2d.new((lx - 2.0) * MM, ty * MM),
                                             Layout::FormattedText::ANCHOR_TYPE_CENTER_RIGHT))
          estilo(ft) do |st|
            st.font_size = 6.8
            st.text_color = cor(PRETO)
            st.text_alignment = Layout::Style::TEXT_ALIGN_RIGHT if defined?(Layout::Style::TEXT_ALIGN_RIGHT) && st.respond_to?(:text_alignment=)
          end
          # Linha curta saindo exatamente de 2 mm após o texto até a peça
          l = add(Layout::Path.new(Geom::Point2d.new(lx * MM, ty * MM), p2))
          estilo(l) do |st|
            st.stroke_width = 0.3
            st.stroke_color = cor(CINZA)
          end
          # Pontinho bronze na peça
          r = 0.7
          dot = add(Layout::Ellipse.new(Geom::Bounds2d.new(p2.x - r * MM, p2.y - r * MM, (2 * r) * MM, (2 * r) * MM)))
          estilo(dot) do |st|
            st.solid_filled = true
            st.fill_color = cor(BRONZE)
            st.stroke_width = 0.1
            st.stroke_color = cor(BRONZE)
          end
        rescue StandardError => e
          puts "[MAVIC Executivo] Chamada '#{t}': #{e.message}"
        end
      end

      # Rótulos das frentes ("GAVETA", "PORTA DE ABRIR", etc.) em texto vetorial nativo do LayOut
      def self.rotulos_frentes(mv)
        cam = Marcenaria.encontrar_caminho(model.entities, mv)
        return [] unless cam
        w = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
        tw = w * Marcenaria.quadro(Marcenaria.dados_movel(mv)['frente'])
        out = []
        Marcenaria.ler_pecas(mv, so_marcadas: false).each do |x|
          f = x['f']
          next unless f && Marcenaria::FUNCOES[f] && Marcenaria::FUNCOES[f]['frente']
          txt = Marcenaria::FUNCOES[f]['texto']
          next unless txt
          bb = x['bb']
          pt = Geom::Point3d.new((bb.min.x + bb.max.x) / 2.0, bb.min.y, (bb.min.z + bb.max.z) / 2.0).transform(tw)
          larg_mm = bb.width.to_f * 25.4
          alt_mm = bb.depth.to_f * 25.4
          out << [txt, pt, larg_mm, alt_mm]
        end
        out
      rescue StandardError
        []
      end

      def self.desenhar_rotulos_frentes(vp, lista, escala)
        return if lista.empty?
        s = escala.to_f > 0 ? escala.to_f : 25.0
        lista.each do |txt, p3, larg_mm, alt_mm|
          p2 = vp.model_to_paper_point(p3) rescue nil
          next unless p2
          # Ajusta a fonte e quebra linha se necessário para caber com folga dentro da frente no papel
          larg_papel = larg_mm.to_f / s
          alt_papel = (alt_mm || larg_mm).to_f / s
          rotulo = txt.to_s
          if larg_papel < 18.0 && alt_papel >= 8.0 && rotulo.include?(' ')
            rotulo = rotulo.sub(' ', "\n")
          end
          tam = larg_papel < 15.0 || alt_papel < 5.5 ? 4.8 : (larg_papel < 24.0 || alt_papel < 8.5 ? 5.8 : 6.5)
          ft = add(Layout::FormattedText.new(rotulo, p2, Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER))
          estilo(ft) do |st|
            st.font_size = tam
            st.text_bold = true
            st.text_color = cor(PRETO)
            st.text_alignment = Layout::Style::TEXT_ALIGN_CENTER if defined?(Layout::Style::TEXT_ALIGN_CENTER) && st.respond_to?(:text_alignment=)
          end
        rescue StandardError
          nil
        end
      end

      def self.viewport(path, cena, x, y, w, h, escala)
        v = Layout::SketchUpModel.new(path, Geom::Bounds2d.new(x * MM, y * MM, w * MM, h * MM))
        idx = v.scenes.index(cena)
        v.current_scene = idx if idx
        if escala
          v.perspective = false
          v.preserve_scale_on_resize = true if v.respond_to?(:preserve_scale_on_resize=)
          v.scale = 1.0 / escala
        end
        v.render_mode = Layout::SketchUpModel::HYBRID_RENDER
        v.line_weight = 0.22 if v.respond_to?(:line_weight=)
        v.display_background = false
        add(v)
        v.render if v.render_needed?
        v
      end

      # ---------- tamanhos e empacotamento ----------
      def self.vistas(ext, s)
        larg, prof, alt = ext
        mc = [640.0 / s, 21.0].max # folga ampla para cotas (off2 = 360mm) e textos verticais nunca cortarem
        pl = [larg / s + 2 * mc, prof / s + 2 * mc]
        fr = [larg / s + 2 * mc, alt / s + 2 * mc]
        tam = {
          'planta'  => pl,
          'frontal' => fr,
          'sem'     => fr,
          'corte'   => [prof / s + 2 * mc, alt / s + 2 * mc]
        }
        # largura mínima para o título da vista caber embaixo dela
        ORDEM_VISTAS.map do |k, cena, num, nome|
          { 'k' => k, 'cena' => cena, 'num' => num, 'nome' => nome, 'w' => [tam[k][0], nome.size * 1.9 + 4].max, 'h' => tam[k][1] }
        end
      end

      # Distribui uma linha de vistas horizontalmente com margens equilibradas dentro de largura_disp
      def self.distribuir_linha(itens, x_ini, largura_disp, y_topo)
        return [] if itens.empty?
        soma_w = itens.map { |v| v['w'] }.sum
        sobra = [largura_disp - soma_w, 0.0].max
        n = itens.size
        if n == 1
          margem = [sobra / 2.0, 18.0].min
          return [itens[0].merge('x' => (x_ini + margem).round(1), 'y' => y_topo.round(1))]
        end
        # Coloca respiro confortável nas bordas e divide o resto entre as vistas
        margem = [sobra * 0.14, 12.0].min
        esp = [(sobra - 2 * margem) / (n - 1), 24.0].min
        # Se sobrou espaço extra além do limite de 24 mm, centraliza o conjunto
        larg_total = soma_w + esp * (n - 1)
        x = x_ini + [(largura_disp - larg_total) / 2.0, 0.0].max
        itens.map do |v|
          res = v.merge('x' => x.round(1), 'y' => y_topo.round(1))
          x += v['w'] + esp
          res
        end
      end

      # Composição arquitetônica completa de 1 móvel aproveitando toda a folha A3/A2
      def self.compor_folha_unica(ext, aw, uh, nome, idx_mv, fixa)
        escalas = fixa ? [fixa] : [15, 20, 25, 30, 50, 75, 100]
        escalas.each do |s|
          vs_map = vistas(ext, s).map { |v| [v['k'], v.merge('cena' => "#{nome} - #{v['cena']}", 'escala' => s, 'movel' => idx_mv)] }.to_h
          fr = vs_map['frontal']
          sem = vs_map['sem']
          co = vs_map['corte']
          pl = vs_map['planta']
          base_persp = { 'num' => 'P', 'nome' => 'PERSPECTIVA', 'cena' => "#{nome} - Perspectiva caderno",
                         'escala' => nil, 'persp' => true, 'movel' => idx_mv }

          # Layout A: 3 vistas altas em cima (Frontal, Interna, Corte) + Perspectiva e Planta embaixo
          w1 = fr['w'] + GAP + sem['w'] + GAP + co['w']
          h1 = [fr['h'], sem['h'], co['h']].max + TITULO
          rest_h = uh - h1 - GAP
          if w1 <= aw && rest_h >= 66.0 && (pl['h'] + TITULO) <= rest_h
            pw = [[aw - pl['w'] - GAP * 2, 185.0].min, 102.0].max
            if pw + GAP + pl['w'] <= aw
              ph = [[rest_h - TITULO, 120.0].min, 56.0].max
              persp = base_persp.merge('w' => pw.round(1), 'h' => ph.round(1))
              h2 = [ph, pl['h']].max + TITULO
              sobra_v = [uh - (h1 + GAP + h2), 0.0].max
              y1 = TT + [sobra_v * 0.35, 10.0].min
              gap_v = GAP + [sobra_v * 0.35, 14.0].min
              y2 = y1 + h1 + gap_v
              l1 = distribuir_linha([fr, sem, co], 0.0, aw, y1)
              l2 = distribuir_linha([persp, pl], 0.0, aw, y2)
              # Alinha a planta verticalmente ao centro da linha 2
              if pl['h'] < ph
                l2[1] = l2[1].merge('y' => (y2 + (ph - pl['h']) / 2.0).round(1))
              end
              return [s, l1 + l2, (y2 + h2).round(1)]
            end
          end

          # Layout B: Perspectiva grande à esquerda + vistas empacotadas e distribuídas à direita
          pw = [[(aw * 0.33).round(1), 155.0].min, 105.0].max
          rw = aw - pw - GAP * 1.5
          pk = empacotar([fr, sem, co, pl], rw, uh)
          if pk && pk.size == 1
            itens = pk[0]
            # Agrupa itens por linha (y) e distribui horizontalmente dentro de rw
            linhas = itens.group_by { |v| v['y'].round(1) }.sort_by { |y, _| y }
            alt_dir = itens.map { |v| v['y'] + v['h'] + TITULO }.max
            sobra_v = [uh - alt_dir, 0.0].max
            y_off = TT + [sobra_v / 2.0, 14.0].min
            dist_dir = []
            linhas.each do |y_l, l_vs|
              dist_dir.concat(distribuir_linha(l_vs, pw + GAP * 1.5, rw, y_l + y_off))
            end
            hp = [[uh - TITULO, (pw - CHAMADA - 4) * 1.25].min, 76.0].max
            hp = [hp, alt_dir - TITULO].min if alt_dir > 90.0
            hp = [hp, 76.0].max
            yp = TT + [(uh - hp - TITULO) / 2.0, 0.0].max
            persp = base_persp.merge('x' => 0.0, 'y' => yp.round(1), 'w' => pw, 'h' => hp.round(1))
            alt_final = [alt_dir + y_off, yp + hp + TITULO].max
            return [s, [persp] + dist_dir, alt_final.round(1)]
          end

          # Layout C: Linha 1 [Perspectiva + Frontal], Linha 2 [Interna + Corte + Planta]
          w2c = sem['w'] + GAP + co['w'] + GAP + pl['w']
          h2c = [sem['h'], co['h'], pl['h']].max + TITULO
          h1c = fr['h'] + TITULO
          if w2c <= aw && (h1c + GAP + h2c) <= uh && (aw - fr['w'] - GAP) >= 102.0
            pw_c = [[aw - fr['w'] - GAP * 2, 175.0].min, 102.0].max
            ph_c = [[fr['h'], 125.0].min, 64.0].max
            persp = base_persp.merge('w' => pw_c.round(1), 'h' => ph_c.round(1))
            sobra_v = [uh - (h1c + GAP + h2c), 0.0].max
            y1 = TT + [sobra_v * 0.35, 10.0].min
            y2 = y1 + h1c + GAP + [sobra_v * 0.35, 14.0].min
            l1 = distribuir_linha([persp, fr], 0.0, aw, y1)
            l2 = distribuir_linha([sem, co, pl], 0.0, aw, y2)
            return [s, l1 + l2, (y2 + h2c).round(1)]
          end
        end
        nil
      end

      # Distribui as vistas em linhas e folhas. nil se alguma vista não cabe.
      def self.empacotar(vistas, aw, ah)
        folhas = []
        folha = nil
        x = y = rowh = 0.0
        vistas.each do |v|
          w = v['w']
          h = v['h'] + TITULO
          return nil if w > aw || h > ah
          if folha.nil?
            folha = []
            folhas << folha
            x = y = rowh = 0.0
          end
          if x > 0 && x + w > aw
            y += rowh + GAP
            x = 0.0
            rowh = 0.0
          end
          if y + h > ah
            folha = []
            folhas << folha
            x = y = rowh = 0.0
          end
          folha << v.merge('x' => x, 'y' => y)
          x += w + GAP
          rowh = [rowh, h].max
        end
        folhas
      end

      # Prioriza 1:15, 1:20, 1:25 ou 1:30 com todas as vistas juntas (aproveitando melhor a A3);
      # se não couber, escalas menores ou mais de uma parte.
      def self.escolher(ext, aw, ah, fixa)
        if fixa
          pk = empacotar(vistas(ext, fixa), aw, ah)
          return [fixa, pk] if pk
        end
        [15, 20, 25, 30, 50].each do |s|
          pk = empacotar(vistas(ext, s), aw, ah)
          return [s, pk] if pk && pk.size == 1
        end
        [20, 25, 30, 50, 75, 100].each do |s|
          pk = empacotar(vistas(ext, s), aw, ah)
          return [s, pk] if pk
        end
        [100, empacotar(vistas(ext, 100), aw * 10, ah * 10)]
      end

      def self.extensao(mv)
        bb = Marcenaria.limites_movel(mv)
        if bb.empty?
          Marcenaria.ler_pecas(mv).each { |x| bb.add(x['bb']) }
        end
        [bb.width.to_f * 25.4, bb.height.to_f * 25.4, bb.depth.to_f * 25.4]
      end

      # ---------- planta geral (cena no SketchUp) ----------
      def self.identificar(mv, codigo)
        ents = mv.definition.entities
        ents.to_a.each do |e|
          next unless e.valid? && Marcenaria.inst?(e) && e.get_attribute(Marcenaria::DICT_GER, 'tipo') == 'Identificação'
          e.locked = false
          e.erase!
        end
        dados = Marcenaria.dados_movel(mv)
        tf = Marcenaria.quadro(dados['frente'])
        bb = Marcenaria.limites_movel(mv)
        return if bb.empty?
        g = Marcenaria.grupo_aux(ents, 'Identificação', Marcenaria::TAG_ID)
        c = bb.center
        t = g.entities.add_text("#{codigo}\n#{dados['nome']}", Geom::Point3d.new(c.x, c.y, bb.max.z + 10.mm))
        t.display_leader = false if t.respond_to?(:display_leader=)
        Marcenaria.finalizar_aux(g, tf)
      end

      def self.criar_planta_geral(nome_cena, moveis, caminhos)
        m = model
        pg = m.pages[nome_cena]
        m.pages.erase(pg) if pg

        bb = Geom::BoundingBox.new
        caminhos.each do |cam|
          w = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
          db = cam.last.definition.bounds
          8.times { |i| bb.add(db.corner(i).transform(w)) }
        end

        view = m.active_view
        c0 = view.camera
        cam_orig = Sketchup::Camera.new(c0.eye, c0.target, c0.up, c0.perspective?)
        c0.perspective? ? (cam_orig.fov = c0.fov) : (cam_orig.height = c0.height)
        tags = Marcenaria::TAGS_GERADAS + [Marcenaria::TAG_FRENTES]
        vis = tags.map { |n| [n, Marcenaria.tag(n).visible?] }.to_h

        ocultos = Marcenaria.ocultar_exceto(caminhos)
        Marcenaria::TAGS_GERADAS.each { |n| Marcenaria.tag(n).visible = (n == Marcenaria::TAG_ID) }
        Marcenaria.tag(Marcenaria::TAG_FRENTES).visible = true
        moveis.each do |mv|
          ents = mv.definition.entities
          ents.active_section_plane = nil if ents.respond_to?(:active_section_plane=)
        end

        c = bb.center
        d = bb.diagonal.to_f * 3 + 2.m.to_f
        cam = Sketchup::Camera.new(Geom::Point3d.new(c.x, c.y, c.z + d), c, Y_AXIS)
        cam.perspective = false
        asp = view.vpwidth.to_f / [view.vpheight, 1].max
        cam.height = [bb.height.to_f, bb.width.to_f / asp].max * 1.25
        view.camera = cam
        m.pages.add(nome_cena)

        ocultos.each { |e| e.hidden = false if e.valid? }
        vis.each { |n, v| Marcenaria.tag(n).visible = v }
        view.camera = cam_orig

        [bb.width.to_f * 25.4, bb.height.to_f * 25.4]
      end

      def self.ext_moveis(moveis)
        bb = Geom::BoundingBox.new
        moveis.each do |mv|
          cam = Marcenaria.encontrar_caminho(model.entities, mv)
          next unless cam
          w = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
          db = mv.definition.bounds
          8.times { |i| bb.add(db.corner(i).transform(w)) }
        end
        [bb.width.to_f * 25.4, bb.height.to_f * 25.4]
      end

      # largura e altura úteis entre o cabeçalho e o carimbo
      def self.area(cfg)
        fw, fh = FOLHAS[cfg['folha']] || FOLHAS['A3']
        [fw, fh, fw - 2 * MARGEM - 8, fh - 2 * MARGEM - CABECALHO - RODAPE - 6]
      end

      # Um bloco por móvel: aproveita toda a folha com distribuição equilibrada e maior escala legível
      def self.secoes_moveis(moveis, nomes, aw, ah, fixa)
        pw = (aw * 0.30).round(1)
        rw = aw - pw - GAP
        secs = []
        moveis.each_with_index do |mv, i|
          ext = extensao(mv)
          cod = moveis.size > 1 ? "M#{i + 1}" : nil

          # Quando há mais de um móvel, tenta encaixar em meia folha (dois por prancha).
          meia = (ah - SEP) / 2.0 - TT
          s = nil
          pacote = nil
          if !fixa && moveis.size > 1
            [20, 25].each do |e|
              pk = empacotar(vistas(ext, e), rw, meia)
              next unless pk && pk.size == 1
              s = e
              pacote = pk
              break
            end
          end

          # Se não coube em meia folha (ou é móvel único), usa o compositor inteligente de folha inteira
          if pacote.nil?
            comp = compor_folha_unica(ext, aw, ah - TT, nomes[i], i, fixa)
            if comp
              s_c, vs_c, alt_c = comp
              secs << { 'nome' => [cod, nomes[i].to_s.upcase].compact.join(' - '), 'altura' => alt_c,
                        'vistas' => vs_c, 'escala' => s_c, 'curto' => nomes[i] }
              next
            end
          end

          s, pacote = escolher(ext, rw, ah - TT, fixa) unless pacote
          pacote.each_with_index do |itens, k|
            parte = pacote.size > 1 ? " (#{k + 1}/#{pacote.size})" : ''
            alt = itens.map { |v| v['y'] + v['h'] + TITULO }.max
            linhas = itens.group_by { |v| v['y'].round(1) }.sort_by { |y, _| y }
            vs = []
            linhas.each do |y_l, l_vs|
              l_m = l_vs.map { |v| v.merge('cena' => "#{nomes[i]} - #{v['cena']}", 'escala' => s, 'movel' => i) }
              vs.concat(distribuir_linha(l_m, pw + GAP, rw, y_l + TT))
            end
            if k.zero?
              alt = [alt, 80.0].max
              hp = [[alt - TITULO, (pw - CHAMADA - 4) * 1.15].min, 70.0].max
              vs.unshift('x' => 0.0, 'y' => TT, 'w' => pw, 'h' => hp, 'num' => 'P', 'nome' => 'PERSPECTIVA',
                         'cena' => "#{nomes[i]} - Perspectiva caderno", 'escala' => nil, 'persp' => true, 'movel' => i)
            end
            secs << { 'nome' => [cod, nomes[i].to_s.upcase].compact.join(' - ') + parte, 'altura' => TT + alt,
                      'vistas' => vs, 'escala' => s, 'curto' => nomes[i] }
          end
        end
        secs
      end

      # Junta os blocos nas folhas, um embaixo do outro enquanto couberem
      def self.folhas_moveis(secs, ah)
        folhas = []
        folha = nil
        usado = 0.0
        secs.each do |sc|
          if folha && usado + SEP + sc['altura'] <= ah
            folha['separadores'] << usado + SEP / 2.0
            off = usado + SEP
          else
            folha = { 'titulo' => '', 'cabecalho' => 'EXECUTIVO DE MARCENARIA', 'secoes' => [], 'separadores' => [],
                      'vistas' => [], 'escalas' => [] }
            folhas << folha
            off = 0.0
          end
          usado = off + sc['altura']
          folha['secoes'] << { 'nome' => sc['nome'], 'y' => off }
          folha['vistas'] += sc['vistas'].map { |v| v.merge('y' => v['y'] + off) }
          folha['escalas'] |= [sc['escala']]
          folha['titulo'] = [folha['titulo'], sc['curto']].reject(&:empty?).uniq.join(', ')
        end
        folhas.each { |f| f['escala_txt'] = f.delete('escalas').map { |e| "1:#{e}" }.join(' / ') }
        folhas
      end

      def self.escala_unica(w, h, aw, ah, escalas)
        escalas.find { |s| w / s + 20 <= aw && h / s + 20 + TITULO <= ah } || escalas.last
      end

      # ---------- plano do caderno (usado na prévia e na geração) ----------
      def self.planejar(cfg, moveis_fixos = nil)
        fw, fh, aw, ah = area(cfg)
        fixa = cfg['escala'].to_s =~ /\A\d+\z/ ? cfg['escala'].to_i : nil
        folhas = []
        ambiente = cfg['ambiente'].to_s.strip

        if cfg['marcenaria']
          moveis = moveis_fixos || moveis_alvo
          nomes = moveis.map { |e| Marcenaria.dados_movel(e)['nome'] }
          ambiente = (moveis.size == 1 ? nomes[0] : 'Ambiente') if ambiente.empty? && !moveis.empty?
          if moveis.size > 1
            eg = ext_moveis(moveis)
            sg = escala_unica(eg[0] + 400, eg[1] + 400, aw, ah - TT, [20, 25, 50, 75, 100, 125, 150, 200, 250])
            folhas << {
              'titulo' => 'Planta geral', 'cabecalho' => 'EXECUTIVO DE MARCENARIA', 'escala_txt' => "1:#{sg}",
              'secoes' => [{ 'nome' => 'IDENTIFICAÇÃO DOS MÓVEIS', 'y' => 0.0 }], 'separadores' => [],
              'lista' => nomes.each_with_index.map { |n, i| "M#{i + 1} - #{n}" },
              'vistas' => [{ 'x' => 0, 'y' => TT, 'w' => (eg[0] + 400) / sg + 20, 'h' => (eg[1] + 400) / sg + 20,
                             'num' => '01', 'nome' => 'PLANTA GERAL',
                             'cena' => "#{ambiente} - Planta geral", 'escala' => sg }]
            }
          end
          folhas.concat(folhas_moveis(secoes_moveis(moveis, nomes, aw, ah, fixa), ah))
        end

        %w[eletrica hidraulica].each do |cat|
          next unless cfg[cat]
          pl = PontosCenas.planta(cat)
          next unless pl
          rotulo = PontosCenas::NOMES[cat]
          letra = cat == 'eletrica' ? 'E' : 'H'
          disc = cat == 'eletrica' ? 'PONTOS ELÉTRICOS' : 'PONTOS HIDRÁULICOS'
          resumo = PontosCenas.resumo(cat)
          lw = pl['larg'] * 25.4
          lp = pl['prof'] * 25.4
          sp = escala_unica(lw, lp, aw, ah - TT, [25, 50, 75, 100, 125, 150, 200])
          base = { 'cabecalho' => "EXECUTIVO - #{disc}", 'lista' => resumo, 'separadores' => [],
                   'secoes' => [{ 'nome' => disc, 'y' => 0.0 }] }
          folhas << base.merge(
            'titulo' => "#{rotulo} - Planta", 'escala_txt' => "1:#{sp}",
            'vistas' => [{ 'x' => 0, 'y' => TT, 'w' => lw / sp + 10, 'h' => lp / sp + 10, 'num' => "#{letra}1",
                           'nome' => "PLANTA DE #{disc}", 'cena' => PontosCenas.nome_cena(cat, 'Planta de pontos'),
                           'escala' => sp }]
          )
          next unless cfg['vistas_paredes']
          pws = PontosCenas.paredes(cat)
          next if pws.empty?
          sv = nil
          pacote = nil
          [20, 25, 50, 75, 100].each do |s|
            vs = pws.each_with_index.map do |w, i|
              { 'w' => w['larg'] * 25.4 / s + 10, 'h' => w['alt'] * 25.4 / s + 10, 'num' => "#{letra}#{i + 2}",
                'nome' => "VISTA - #{w['nome'].upcase}", 'cena' => PontosCenas.nome_cena(cat, w['nome']), 'escala' => s }
            end
            pacote = empacotar(vs, aw, ah - TT)
            sv = s
            break if pacote
          end
          next unless pacote
          pacote.each_with_index do |itens, k|
            parte = pacote.size > 1 ? " #{k + 1}/#{pacote.size}" : ''
            folhas << base.merge('titulo' => "#{rotulo} - Vistas#{parte}", 'escala_txt' => "1:#{sv}",
                                 'vistas' => itens.map { |v| v.merge('y' => v['y'] + TT) })
          end
        end

        ambiente = 'Ambiente' if ambiente.empty?
        plano = { 'fw' => fw, 'fh' => fh, 'margem' => MARGEM, 'cabecalho' => CABECALHO, 'rodape' => RODAPE, 'tt' => TT,
                  'aw' => aw, 'ah' => ah, 'ambiente' => ambiente, 'folhas' => folhas }
        aplicar_custom(plano, cfg['layout_custom'])
        plano
      end

      LAYOUT_VER = 3

      def self.aplicar_custom(plano, custom)
        return unless custom.is_a?(Hash) && !custom.empty?
        return unless custom['_v'].to_i == LAYOUT_VER
        plano['folhas'].each_with_index do |f, idx|
          f['vistas'].each do |v|
            chave = "#{idx}|#{v['cena']}"
            c = custom[chave]
            next unless c.is_a?(Hash)
            v['x'] = c['x'].to_f if c.key?('x')
            v['y'] = c['y'].to_f if c.key?('y')
            v['w'] = c['w'].to_f if c.key?('w') && c['w'].to_f >= 20
            v['h'] = c['h'].to_f if c.key?('h') && c['h'].to_f >= 15
            v['escala'] = c['escala'].to_i if c.key?('escala') && !v['persp'] && c['escala'].to_i > 0
            v['oculta'] = c['oculta'] ? true : false if c.key?('oculta')
          end
        end
      end

      # Captura miniaturas reais (JPEG base64) das cenas existentes com fundo sempre branco
      def self.capturar_miniaturas(plano)
        m = model
        view = m.active_view
        cenas = plano['folhas'].flat_map { |f| f['vistas'].map { |v| v['cena'] } }.uniq
        existentes = cenas.select { |n| m.pages[n] }
        return {} if existentes.empty?

        po = m.options['PageOptions']
        trans_orig = po ? po['ShowTransition'] : nil
        trans_t = po ? po['TransitionTime'] : nil
        pg_orig = m.pages.selected_page
        c0 = view.camera
        cam_orig = Sketchup::Camera.new(c0.eye, c0.target, c0.up, c0.perspective?)
        c0.perspective? ? (cam_orig.fov = c0.fov) : (cam_orig.height = c0.height)
        vis_orig = m.layers.to_a.map { |l| [l, l.visible?] }.to_h
        hid_orig = m.entities.to_a.select { |e| e.respond_to?(:hidden?) }.map { |e| [e, e.hidden?] }.to_h
        sp_orig = m.entities.respond_to?(:active_section_plane) ? m.entities.active_section_plane : nil
        bol_ant = defined?(Bolinhas) ? Bolinhas.temporario(m, false) : nil

        ro = m.rendering_options
        chaves_ro = %w[BackgroundColor SkyColor GroundColor DrawGround DrawHorizon DisplaySky DisplayFog DisplaySketchAxes]
        ro_orig = {}
        chaves_ro.each { |k| ro_orig[k] = ro[k] if ro.key?(k) }
        branco = Sketchup::Color.new(255, 255, 255)
        thumbs = {}

        begin
          if po
            po['ShowTransition'] = false
            po['TransitionTime'] = 0
          end
          asp = view.vpheight.to_f / [view.vpwidth, 1].max
          w_px = 400
          h_px = (w_px * asp).round
          h_px = 180 if h_px < 180
          h_px = 400 if h_px > 400

          existentes.each_with_index do |nome, idx|
            pg = m.pages[nome]
            next unless pg && pg.valid?
            m.pages.selected_page = pg
            # Força fundo branco puro e sem eixos em cada cena antes de capturar
            ro['BackgroundColor'] = branco if ro.key?('BackgroundColor')
            ro['SkyColor'] = branco if ro.key?('SkyColor')
            ro['GroundColor'] = branco if ro.key?('GroundColor')
            ro['DrawGround'] = false if ro.key?('DrawGround')
            ro['DrawHorizon'] = false if ro.key?('DrawHorizon')
            ro['DisplaySky'] = false if ro.key?('DisplaySky')
            ro['DisplayFog'] = false if ro.key?('DisplayFog')
            ro['DisplaySketchAxes'] = false if ro.key?('DisplaySketchAxes')
            view.refresh if view.respond_to?(:refresh)
            tmp = File.join(Sketchup.temp_dir, "mavic_thumb_#{idx}_#{Time.now.to_i}.jpg")
            ok = view.write_image(filename: tmp, width: w_px, height: h_px, antialias: true, compression: 0.80)
            if ok && File.exist?(tmp)
              thumbs[nome] = 'data:image/jpeg;base64,' + Base64.strict_encode64(File.binread(tmp))
            end
            File.delete(tmp) rescue nil
          end
        ensure
          Bolinhas.temporario(m, bol_ant) if !bol_ant.nil? && defined?(Bolinhas)
          if po
            po['ShowTransition'] = trans_orig unless trans_orig.nil?
            po['TransitionTime'] = trans_t unless trans_t.nil?
          end
          if pg_orig && pg_orig.valid?
            m.pages.selected_page = pg_orig
          else
            hid_orig.each { |e, h| e.hidden = h if e.valid? }
            m.entities.active_section_plane = sp_orig if m.entities.respond_to?(:active_section_plane=)
          end
          ro_orig.each { |k, v| ro[k] = v rescue nil }
          vis_orig.each { |l, v| l.visible = v if l.valid? }
          view.camera = cam_orig
          view.invalidate
        end
        thumbs
      rescue StandardError => e
        puts "[MAVIC Executivo] Miniaturas: #{e.message}"
        {}
      end

      def self.previa(opts)
        com_imgs = opts.delete('com_imagens')
        salvar_config(opts)
        plano = planejar(config)
        plano['thumbs'] = capturar_miniaturas(plano) if com_imgs != false
        plano
      rescue StandardError => e
        { 'erro' => e.message, 'folhas' => [] }
      end

      def self.ir_cena(nome)
        pg = model.pages[nome.to_s]
        if pg
          model.pages.selected_page = pg
        else
          UI.messagebox("A cena \"#{nome}\" ainda não existe.\nGere o caderno (ou o executivo do móvel) para criá-la.")
        end
      end

      # ---------- gerar ----------
      def self.gerar(opts)
        unless disponivel?
          UI.messagebox('O caderno no LayOut precisa do SketchUp Pro 2018 ou mais novo.')
          return
        end
        salvar_config(opts)
        cfg = config
        m = model
        if m.path.to_s.empty?
          UI.messagebox('Salve o arquivo .skp antes de gerar o caderno.')
          return
        end

        op_ativa = false
        moveis = []
        if cfg['marcenaria']
          moveis = moveis_alvo
          nomes = moveis.map { |e| Marcenaria.dados_movel(e)['nome'] }
          repetidos = nomes.select { |n| nomes.count(n) > 1 }.uniq
          unless repetidos.empty?
            UI.messagebox("Há móveis com o mesmo nome: #{repetidos.join(', ')}.\nRenomeie para gerar o caderno.")
            return
          end
          moveis.each do |mv|
            cenas = JSON.parse(mv.get_attribute(Marcenaria::DICT_MOVEL, 'cenas') || '[]') rescue []
            nome_mv = Marcenaria.dados_movel(mv)['nome']
            next if Marcenaria::CENAS.all? { |c| cenas.include?("#{nome_mv} - #{c}") && m.pages["#{nome_mv} - #{c}"] }
            Marcenaria.gerar({ 'cenas' => true, 'cotas' => true, 'simbologia' => true,
                               'legendas' => true, 'silencioso' => true }, mv)
          end
          20.times { break unless m.active_path; m.close_active }
          if moveis.size > 1
            amb = cfg['ambiente'].to_s.strip
            amb = 'Ambiente' if amb.empty?
            m.start_operation('MAVIC - Planta geral', true)
            op_ativa = true
            caminhos = moveis.map { |mv| Marcenaria.encontrar_caminho(m.entities, mv) }.compact
            tid = Marcenaria.tag(Marcenaria::TAG_ID)
            moveis.each_with_index do |mv, i|
              identificar(mv, "M#{i + 1}")
              cenas = JSON.parse(mv.get_attribute(Marcenaria::DICT_MOVEL, 'cenas') || '[]') rescue []
              cenas.each do |n|
                pg = m.pages[n]
                pg.set_visibility(tid, false) if pg && pg.respond_to?(:set_visibility)
              end
            end
            criar_planta_geral("#{amb} - Planta geral", moveis, caminhos)
            m.commit_operation
            op_ativa = false
          end
        end

        %w[eletrica hidraulica].each do |cat|
          next unless cfg[cat]
          m.start_operation("MAVIC - Cenas #{cat}", true)
          op_ativa = true
          PontosCenas.criar(cat, cfg['vistas_paredes'], cfg['inverter_cortes'])
          m.commit_operation
          op_ativa = false
        end
        m.save

        plano = planejar(cfg, moveis)
        folhas = plano['folhas']
        if folhas.empty?
          UI.messagebox('Nada para colocar no caderno: defina móveis ou insira pontos.')
          return
        end
        fw = plano['fw']
        fh = plano['fh']
        ambiente = plano['ambiente']

        @doc = Layout::Document.new
        @doc.page_info.width = fw * MM
        @doc.page_info.height = fh * MM
        @doc.units = Layout::Document::DECIMAL_MILLIMETERS if defined?(Layout::Document::DECIMAL_MILLIMETERS)
        @camada = @doc.layers.first
        path = m.path
        total = folhas.size
        x0 = MARGEM + 4
        y0 = MARGEM + CABECALHO + 2
        moveis_cad = moveis
        chamadas_cache = {}

        folhas.each_with_index do |f, idx|
          @pagina = idx.zero? ? @doc.pages.first : @doc.pages.add(f['titulo'].to_s.empty? ? "Folha #{idx + 1}" : f['titulo'])
          @pagina.name = f['titulo'] unless f['titulo'].to_s.empty?
          retangulo(MARGEM, MARGEM, fw - 2 * MARGEM, fh - 2 * MARGEM, 0.7)
          cabecalho_folha(fw, ambiente, f)
          (f['secoes'] || []).each { |sc| texto_cor(sc['nome'], x0, y0 + sc['y'], 9, true, VERMELHO) }
          lista = f['lista'] || []
          unless lista.empty? || (f['secoes'] || []).empty?
            caixa_texto(lista.join('   ·   '), x0 + 80, y0 + f['secoes'][0]['y'] + 0.5, fw - 2 * MARGEM - 90, 6, 6.5)
          end
          (f['separadores'] || []).each { |ys| linha_tracejada(MARGEM, fw - MARGEM, y0 + ys) }
          f['vistas'].each do |v|
            next if v['oculta']
            x = x0 + v['x']
            y = y0 + v['y']
            if v['persp']
              vx = x + CHAMADA + 3
              vp = viewport(path, v['cena'], vx, y, v['w'] - CHAMADA - 3, v['h'], nil)
              mv = moveis_cad[v['movel'].to_i]
              if mv
                chamadas_cache[mv] ||= chamadas(mv)
                desenhar_chamadas(vp, chamadas_cache[mv], x, y, v['h'])
              end
              yt = [y + v['h'] + 0.5, fh - MARGEM - RODAPE - 10.5].min
              titulo_vista(v['nome'], nil, vx, yt)
            else
              vp = viewport(path, v['cena'], x, y, v['w'], v['h'], v['escala'])
              if v['k'] == 'frontal' && !v['movel'].nil?
                mv = moveis_cad[v['movel'].to_i]
                desenhar_rotulos_frentes(vp, rotulos_frentes(mv), v['escala']) if mv
              end
              yt = [y + v['h'] + 0.5, fh - MARGEM - RODAPE - 10.5].min
              titulo_vista(v['nome'], v['escala'], x, yt)
            end
          end
          rodape(fw, fh, ambiente, f, cfg, format('%02d/%02d', idx + 1, total))
        end

        arq_seguro = ambiente.gsub(/[\\\/:*?"<>|]/, '-').strip
        arq_seguro = 'Ambiente' if arq_seguro.empty?
        destino = File.join(File.dirname(path), "#{arq_seguro} - Executivo.layout")
        @doc.save(destino)
        if Sketchup.platform == :platform_win
          UI.openURL(destino)
        else
          require 'uri'
          UI.openURL('file://' + URI::DEFAULT_PARSER.escape(destino.tr('\\', '/')))
        end
      rescue StandardError => e
        m.abort_operation if m && op_ativa
        UI.messagebox("Erro ao gerar o caderno:\n#{e.message}\n\nSe o arquivo .layout estiver aberto, feche-o e tente de novo.")
        puts e.backtrace.first(6).join("\n")
      end

      # Faixa de cima: nota limpa à esquerda e caixa elegante do ambiente à direita (identidade MAVIC)
      def self.cabecalho_folha(fw, ambiente, f)
        x = MARGEM + 4
        bw = 118.0
        bx = fw - MARGEM - bw
        bh = CABECALHO - 2.0
        texto_cor('CONFERIR TODAS AS MEDIDAS NO LOCAL', x, MARGEM + bh / 2.0, 7.2, true, PRETO,
                  Layout::FormattedText::ANCHOR_TYPE_CENTER_LEFT)
        retangulo_cheio(bx, MARGEM, bw, bh, AREIA)
        retangulo_cheio(bx, MARGEM, 2.2, bh, BRONZE)
        texto_cor(ambiente.to_s.upcase, bx + bw / 2.0 + 1.0, MARGEM + bh / 2.0, 10, true, PRETO,
                  Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
        texto_cor(f['cabecalho'].to_s, bx - 4, MARGEM + bh / 2.0, 6.5, true, BRONZE,
                  Layout::FormattedText::ANCHOR_TYPE_CENTER_RIGHT)
        linha(MARGEM, MARGEM + bh, fw - MARGEM, MARGEM + bh, 0.3)
      end

      # Carimbo arquitetônico MAVIC no rodapé (sem data, hierarquia limpa e destaque bronze)
      def self.rodape(fw, fh, ambiente, f, cfg, folha)
        y = fh - MARGEM - RODAPE
        x0 = MARGEM
        w = fw - 2 * MARGEM
        retangulo_cheio(x0, y, w, RODAPE, ALABASTRO)
        # Filete superior bronze MAVIC
        retangulo_cheio(x0, y, w, 1.2, BRONZE)

        logo_arq = File.join(PASTA, 'icones', 'logo-mark.png')
        com_logo = false
        if File.exist?(logo_arq) && defined?(Layout::Image)
          begin
            img = Layout::Image.new(logo_arq, Geom::Bounds2d.new((x0 + 3.0) * MM, (y + 2.6) * MM, 10.5 * MM, 11.4 * MM))
            add(img)
            com_logo = true
          rescue StandardError
            com_logo = false
          end
        end

        # Células proporcionais sem DATA (total = 1.00)
        celulas = [
          [:marca,  0.26, 'MAVIC', 'ARQUITETURA E ENGENHARIA'],
          [:campo,  0.25, 'RESPONSÁVEL TÉCNICO', cfg['responsavel'].to_s.empty? ? '-' : cfg['responsavel'].to_s],
          [:campo,  0.20, 'CLIENTE', cfg['cliente'].to_s.empty? ? '-' : cfg['cliente'].to_s],
          [:campo,  0.14, 'AMBIENTE', ambiente.to_s.upcase],
          [:escala, 0.07, 'ESCALA', f['escala_txt'].to_s],
          [:prancha, 0.08, 'PRANCHA', folha.to_s]
        ]

        x = x0
        celulas.each_with_index do |(tipo, fr, rot, val), i|
          cw = w * fr
          if tipo == :prancha
            retangulo_cheio(x, y, cw, RODAPE, BRONZE)
            texto_cor(rot, x + cw / 2.0, y + 3.0, 5.2, true, BRANCO,
                      Layout::FormattedText::ANCHOR_TYPE_TOP_CENTER)
            texto_cor(val, x + cw / 2.0, y + 7.2, 9.5, true, BRANCO,
                      Layout::FormattedText::ANCHOR_TYPE_TOP_CENTER)
          else
            if i > 0
              l = linha(x, y + 1.2, x, y + RODAPE, 0.3)
              estilo(l) { |st| st.stroke_color = cor([212, 200, 186]) }
            end
            if tipo == :marca
              tx = com_logo ? x + 15.5 : x + 3.5
              texto_cor(rot, tx, y + 3.0, 10.5, true, BRONZE2)
              texto_cor(val, tx, y + 9.5, 5.2, true, CINZA)
            elsif tipo == :escala
              texto_cor(rot, x + cw / 2.0, y + 3.0, 5.0, true, BRONZE,
                        Layout::FormattedText::ANCHOR_TYPE_TOP_CENTER)
              texto_cor(val, x + cw / 2.0, y + 7.6, 8.2, true, PRETO,
                        Layout::FormattedText::ANCHOR_TYPE_TOP_CENTER)
            else
              texto_cor(rot, x + 3.2, y + 3.0, 5.0, true, BRONZE)
              texto_cor(val, x + 3.2, y + 7.6, 8.0, true, PRETO)
            end
          end
          x += cw
        end
      end
    end
  end
end
