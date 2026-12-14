# encoding: UTF-8
require 'json'

module MAVIC
  module Executivo
    # Gera o caderno do executivo no LayOut (SketchUp Pro 2018+):
    # folha 01 = planta geral com os móveis identificados (quando há mais de um)
    # e uma ou mais folhas por móvel, sempre em escala legível.
    module Prancha
      MM = 1.0 / 25.4
      FOLHAS  = { 'A3' => [420.0, 297.0], 'A2' => [594.0, 420.0] }.freeze
      MARGEM  = 10.0
      CARIMBO = 78.0
      GAP     = 8.0
      TITULO  = 13.0
      ORDEM_VISTAS = [
        ['frontal', 'Vista frontal',      '02', 'VISTA FRONTAL'],
        ['sem',     'Frontal sem portas', '03', 'FRONTAL SEM PORTAS'],
        ['corte',   'Corte lateral',      '04', 'CORTE LATERAL'],
        ['planta',  'Planta',             '01', 'PLANTA BAIXA'],
        ['persp',   'Perspectiva',        '05', 'PERSPECTIVA']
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
          st.text_size = tam
          st.text_bold = negrito
        end
      end

      def self.caixa_texto(str, x, y, w, h, tam = 7)
        t = add(Layout::FormattedText.new(str.to_s, Geom::Bounds2d.new(x * MM, y * MM, w * MM, h * MM)))
        estilo(t) { |st| st.text_size = tam }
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

      def self.titulo(num, nome, sub, x, y)
        c = add(Layout::Ellipse.new(Geom::Bounds2d.new(x * MM, y * MM, 8 * MM, 8 * MM)))
        estilo(c) do |st|
          st.solid_filled = false
          st.stroke_width = 0.5
        end
        texto(num, x + 4, y + 4, 8, true, Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
        texto(nome, x + 10, y - 0.5, 9, true)
        linha(x + 10, y + 4.3, x + 62, y + 4.3)
        texto(sub, x + 10, y + 4.8, 6.5)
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
        v.display_background = false
        add(v)
        v.render if v.render_needed?
        v
      end

      # ---------- tamanhos e empacotamento ----------
      def self.vistas(ext, s)
        larg, prof, alt = ext
        mc = 350.0 / s # espaço das cotas, no papel (mm)
        pl = [larg / s + 2 * mc, prof / s + 2 * mc]
        fr = [larg / s + 2 * mc, alt / s + 2 * mc]
        tam = {
          'planta'  => pl,
          'frontal' => fr,
          'sem'     => fr,
          'corte'   => [prof / s + 2 * mc, alt / s + 2 * mc],
          'persp'   => [[fr[0], 90.0].max, [pl[1], 80.0].max]
        }
        ORDEM_VISTAS.map { |k, cena, num, nome| { 'k' => k, 'cena' => cena, 'num' => num, 'nome' => nome, 'w' => tam[k][0], 'h' => tam[k][1] } }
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

      # Prioriza desenho grande: 1:10 ou 1:20 numa folha só; senão 1:20/1:25 em mais folhas.
      def self.escolher(ext, aw, ah, fixa)
        if fixa
          pk = empacotar(vistas(ext, fixa), aw, ah)
          return [fixa, pk] if pk
        end
        [10, 20].each do |s|
          pk = empacotar(vistas(ext, s), aw, ah)
          return [s, pk] if pk && pk.size == 1
        end
        [20, 25, 50, 75, 100].each do |s|
          pk = empacotar(vistas(ext, s), aw, ah)
          return [s, pk] if pk
        end
        [100, empacotar(vistas(ext, 100), aw * 10, ah * 10)]
      end

      def self.extensao(mv)
        lista = Marcenaria.ler_pecas(mv)
        bb = Geom::BoundingBox.new
        lista.each { |x| bb.add(x['bb']) }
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
        bb = Geom::BoundingBox.new
        Marcenaria.ler_pecas(mv).each { |x| bb.add(x['bb']) }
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

      def self.area(cfg)
        fw, fh = FOLHAS[cfg['folha']] || FOLHAS['A3']
        [fw, fh, fw - 2 * MARGEM - CARIMBO - GAP - 8, fh - 2 * MARGEM - 8]
      end

      def self.escala_unica(w, h, aw, ah, escalas)
        escalas.find { |s| w / s + 20 <= aw && h / s + 20 + TITULO <= ah } || escalas.last
      end

      # ---------- plano do caderno (usado na prévia e na geração) ----------
      def self.planejar(cfg)
        fw, fh, aw, ah = area(cfg)
        fixa = cfg['escala'].to_s =~ /\A\d+\z/ ? cfg['escala'].to_i : nil
        folhas = []
        ambiente = cfg['ambiente'].to_s.strip

        if cfg['marcenaria']
          moveis = moveis_alvo
          nomes = moveis.map { |e| Marcenaria.dados_movel(e)['nome'] }
          ambiente = (moveis.size == 1 ? nomes[0] : 'Ambiente') if ambiente.empty? && !moveis.empty?
          if moveis.size > 1
            eg = ext_moveis(moveis)
            sg = escala_unica(eg[0] + 400, eg[1] + 400, aw, ah, [20, 25, 50, 75, 100, 125, 150, 200, 250])
            folhas << {
              'titulo' => 'Planta geral', 'cabecalho' => 'PROJETO EXECUTIVO DE MARCENARIA',
              'item_rot' => 'MÓVEL', 'item' => 'Identificação dos móveis', 'escala_txt' => "1:#{sg}",
              'lista_titulo' => 'MÓVEIS', 'lista' => nomes.each_with_index.map { |n, i| "M#{i + 1} - #{n}" },
              'vistas' => [{ 'x' => 0, 'y' => 0, 'w' => (eg[0] + 400) / sg + 20, 'h' => (eg[1] + 400) / sg + 20,
                             'num' => '01', 'nome' => 'PLANTA GERAL - IDENTIFICAÇÃO DOS MÓVEIS',
                             'cena' => "#{ambiente} - Planta geral", 'escala' => sg }]
            }
          end
          moveis.each_with_index do |mv, i|
            s, pacote = escolher(extensao(mv), aw, ah, fixa)
            cod = moveis.size > 1 ? "M#{i + 1}" : nil
            mats = (Marcenaria.lista_materiais(mv) || []).map do |mt|
              esp = mt['esps'].empty? ? '' : " - #{mt['esps'].join(' / ')} mm"
              "#{mt['desc']}#{esp}"
            end
            pacote.each_with_index do |itens, k|
              parte = pacote.size > 1 ? "parte #{k + 1}/#{pacote.size}" : nil
              folhas << {
                'titulo' => [cod, nomes[i], parte].compact.join(' - '), 'cabecalho' => 'PROJETO EXECUTIVO DE MARCENARIA',
                'item_rot' => 'MÓVEL', 'item' => [cod, nomes[i]].compact.join(' - '),
                'escala_txt' => "1:#{s} (indicada)", 'lista_titulo' => 'MATERIAIS', 'lista' => mats,
                'vistas' => itens.map do |v|
                  v.merge('cena' => "#{nomes[i]} - #{v['cena']}", 'escala' => v['k'] == 'persp' ? nil : s)
                end
              }
            end
          end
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
          sp = escala_unica(lw, lp, aw, ah, [25, 50, 75, 100, 125, 150, 200])
          base = { 'cabecalho' => "PROJETO EXECUTIVO - #{disc}", 'item_rot' => 'DISCIPLINA', 'item' => rotulo,
                   'lista_titulo' => 'QUANTITATIVO', 'lista' => resumo }
          folhas << base.merge(
            'titulo' => "#{rotulo} - Planta", 'escala_txt' => "1:#{sp}",
            'vistas' => [{ 'x' => 0, 'y' => 0, 'w' => lw / sp + 10, 'h' => lp / sp + 10, 'num' => "#{letra}1",
                           'nome' => "PLANTA DE #{disc}", 'cena' => PontosCenas.nome_cena(cat, 'Planta de pontos'),
                           'escala' => sp }]
          )
          next unless cfg['vistas_paredes']
          pws = PontosCenas.paredes(cat)
          next if pws.empty?
          sv = nil
          pacote = nil
          [20, 25, 50].each do |s|
            vs = pws.each_with_index.map do |w, i|
              { 'w' => w['larg'] * 25.4 / s + 10, 'h' => w['alt'] * 25.4 / s + 10, 'num' => "#{letra}#{i + 2}",
                'nome' => "VISTA - #{w['nome'].upcase}", 'cena' => PontosCenas.nome_cena(cat, w['nome']), 'escala' => s }
            end
            pacote = empacotar(vs, aw, ah)
            sv = s
            break if pacote
          end
          next unless pacote
          pacote.each_with_index do |itens, k|
            parte = pacote.size > 1 ? " #{k + 1}/#{pacote.size}" : ''
            folhas << base.merge('titulo' => "#{rotulo} - Vistas#{parte}", 'escala_txt' => "1:#{sv}", 'vistas' => itens)
          end
        end

        ambiente = 'Ambiente' if ambiente.empty?
        { 'fw' => fw, 'fh' => fh, 'margem' => MARGEM, 'carimbo' => CARIMBO, 'ambiente' => ambiente, 'folhas' => folhas }
      end

      def self.previa(opts)
        salvar_config(opts)
        planejar(config)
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
            next if cenas.size >= 5 && cenas.all? { |n| m.pages[n] }
            Marcenaria.gerar({ 'cenas' => true, 'cotas' => true, 'simbologia' => true,
                               'legendas' => true, 'silencioso' => true }, mv)
          end
          20.times { break unless m.active_path; m.close_active }
          if moveis.size > 1
            amb = cfg['ambiente'].to_s.strip
            amb = 'Ambiente' if amb.empty?
            m.start_operation('MAVIC - Planta geral', true)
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
          end
        end

        %w[eletrica hidraulica].each do |cat|
          next unless cfg[cat]
          m.start_operation("MAVIC - Cenas #{cat}", true)
          PontosCenas.criar(cat, cfg['vistas_paredes'], cfg['inverter_cortes'])
          m.commit_operation
        end
        m.save

        plano = planejar(cfg)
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
        y0 = MARGEM + 4

        folhas.each_with_index do |f, idx|
          @pagina = idx.zero? ? @doc.pages.first : @doc.pages.add(f['titulo'])
          @pagina.name = f['titulo']
          retangulo(MARGEM, MARGEM, fw - 2 * MARGEM, fh - 2 * MARGEM, 0.7)
          f['vistas'].each do |v|
            x = x0 + v['x']
            y = y0 + v['y']
            viewport(path, v['cena'], x, y, v['w'], v['h'], v['escala'])
            titulo(v['num'], v['nome'], v['escala'] ? "ESCALA 1:#{v['escala']}" : 'SEM ESCALA', x, y + v['h'] + 2)
          end
          carimbo(fw, fh, ambiente, f, cfg, format('%02d/%02d', idx + 1, total))
        end

        destino = File.join(File.dirname(path), "#{ambiente} - Executivo.layout")
        @doc.save(destino)
        UI.openURL('file:///' + destino.tr('\\', '/').gsub(' ', '%20'))
      rescue StandardError => e
        m.abort_operation if m
        UI.messagebox("Erro ao gerar o caderno:\n#{e.message}\n\nSe o arquivo .layout estiver aberto, feche-o e tente de novo.")
        puts e.backtrace.first(6).join("\n")
      end

      def self.carimbo(fw, fh, ambiente, f, cfg, folha)
        lista = f['lista'] || []
        titulo_lista = f['lista_titulo']
        cx = fw - MARGEM - CARIMBO
        cy = MARGEM
        ch = fh - 2 * MARGEM
        x = cx + 4
        w = CARIMBO - 8
        linha(cx, cy, cx, cy + ch, 0.7)

        y = cy + 6
        texto('MAVIC', x, y, 18, true)
        texto('ARQUITETURA E ENGENHARIA', x, y + 9, 7)
        linha(cx, y + 16, cx + CARIMBO, y + 16)

        y += 21
        estilo(caixa_texto(f['cabecalho'], x, y, w, 9, 8)) { |st| st.text_bold = true }
        campos = [
          ['AMBIENTE', ambiente],
          [f['item_rot'], f['item']],
          ['CLIENTE', cfg['cliente'].to_s.empty? ? '-' : cfg['cliente']],
          ['RESPONSÁVEL', cfg['responsavel']],
          ['ESCALA', f['escala_txt']],
          ['DATA', Time.now.strftime('%d/%m/%Y')],
          ['FOLHA', folha]
        ]
        y += 10
        campos.each do |rot, val|
          texto(rot, x, y, 6)
          texto(val.to_s, x, y + 3.5, 8, true)
          linha(cx, y + 10, cx + CARIMBO, y + 10, 0.25)
          y += 12
        end

        unless lista.empty?
          y += 2
          texto(titulo_lista, x, y, 7, true)
          altura = [lista.size * 4.5 + 4, 60].min
          caixa_texto(lista.map { |s| "- #{s}" }.join("\n"), x, y + 5, w, altura, 7)
          y += altura + 8
        end

        y += 2
        texto('SIMBOLOGIA', x, y, 7, true)
        caixa_texto("Porta de abrir: o vértice do V tracejado indica o lado da dobradiça.\n" \
                    "Basculante: vértice para cima.\nPorta de correr: seta dupla.",
                    x, y + 5, w, 24, 6.5)
        y += 32

        texto('NOTAS', x, y, 7, true)
        caixa_texto("1. Medidas em milímetros.\n2. Conferir todas as medidas no local antes da produção.\n" \
                    "3. Conferir pontos hidráulicos e elétricos com o projeto de instalações.",
                    x, y + 5, w, 28, 6.5)
      end
    end
  end
end
