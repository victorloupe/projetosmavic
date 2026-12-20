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
      LEG_W   = 66.0   # coluna da legenda gráfica nas plantas de elétrica e hidráulica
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
        ['corte',   'Corte lateral',      '04', 'CORTE AA'],
        ['planta',  'Planta',             '01', 'VISTA SUPERIOR']
      ].freeze
      CONFIG_PADRAO = { 'folha' => 'A3', 'escala' => 'auto', 'ambiente' => '', 'cliente' => '',
                        'marcenaria' => true, 'eletrica' => true, 'hidraulica' => true,
                        'vistas_paredes' => false, 'inverter_cortes' => false,
                        # capa: título (vazio = ambiente), local, data (vazio = mês/ano atual) e imagem
                        # ('auto' = 1º render ou perspectiva do 1º móvel | 'render:N' | 'nenhuma')
                        'capa' => true, 'capa_titulo' => '', 'capa_local' => '', 'capa_data' => '',
                        'capa_imagem' => 'auto', 'capa_foto' => '', 'capa_ajuste' => 'inteira',
                        # folhas de render: uma folha por imagem [{ 'arquivo' => caminho, 'titulo' => texto }]
                        'renders' => [] }.freeze
      MESES = %w[JANEIRO FEVEREIRO MARÇO ABRIL MAIO JUNHO JULHO AGOSTO SETEMBRO OUTUBRO NOVEMBRO DEZEMBRO].freeze

      def self.model
        Sketchup.active_model
      end

      def self.disponivel?
        defined?(Layout::Document) ? true : false
      end

      def self.config
        txt = model.get_attribute(Marcenaria::DICT_CFG, 'prancha')
        c = CONFIG_PADRAO.merge(txt ? JSON.parse(txt) : {})
        c.delete('responsavel')
        c['renders'] = [] unless c['renders'].is_a?(Array)
        c
      rescue StandardError
        CONFIG_PADRAO.dup
      end

      def self.salvar_config(cfg)
        return unless cfg.is_a?(Hash)
        novo = config.merge(cfg)
        novo.delete('responsavel')
        novo['renders'] = limpar_renders(novo['renders'])
        model.set_attribute(Marcenaria::DICT_CFG, 'prancha', JSON.generate(novo))
      end

      # ---------- renders (uma folha por imagem) ----------
      EXT_IMAGEM = /\.(jpe?g|png)\z/i.freeze

      def self.limpar_renders(lista)
        return [] unless lista.is_a?(Array)
        lista.map do |r|
          r = { 'arquivo' => r.to_s } unless r.is_a?(Hash)
          arq = r['arquivo'].to_s.strip
          next nil if arq.empty?
          { 'arquivo' => arq, 'titulo' => r['titulo'].to_s.strip }
        end.compact.uniq { |r| r['arquivo'].downcase }
      end

      def self.titulo_de_arquivo(arq)
        File.basename(arq.to_s, '.*').tr('_', ' ').gsub(/\s+/, ' ').strip
      end

      # Abre o seletor do SketchUp e acrescenta imagens à lista ('arquivo' = uma imagem, 'pasta' = todas da pasta)
      def self.adicionar_renders(modo)
        pasta_ini = Sketchup.read_default('MAVIC_Executivo', 'pasta_renders', '').to_s
        pasta_ini = File.dirname(model.path) if pasta_ini.empty? && !model.path.to_s.empty?
        novos = []
        if modo.to_s == 'pasta'
          dir = UI.select_directory(title: 'Pasta com as imagens dos renders', directory: pasta_ini)
          return config['renders'] unless dir && File.directory?(dir)
          novos = Dir.entries(dir).select { |n| n =~ EXT_IMAGEM }.sort_by(&:downcase).map { |n| File.join(dir, n) }
          UI.messagebox('Nenhuma imagem .jpg ou .png nesta pasta.') if novos.empty?
          Sketchup.write_default('MAVIC_Executivo', 'pasta_renders', dir)
        else
          arq = UI.openpanel('Escolher imagem do render', pasta_ini, 'Imagens|*.jpg;*.jpeg;*.png||')
          return config['renders'] unless arq && File.exist?(arq)
          unless arq =~ EXT_IMAGEM
            UI.messagebox('Use imagens .jpg ou .png.')
            return config['renders']
          end
          novos = [arq]
          Sketchup.write_default('MAVIC_Executivo', 'pasta_renders', File.dirname(arq))
        end
        lista = config['renders'] + novos.map { |a| { 'arquivo' => a, 'titulo' => titulo_de_arquivo(a) } }
        salvar_config('renders' => lista)
        config['renders']
      end

      # Pasta das imagens coladas/arrastadas no painel: ao lado do .skp ("<arquivo> - imagens MAVIC").
      # Com o .skp ainda sem salvar, vai para a pasta temporária (o painel avisa).
      def self.pasta_imagens
        if model.path.to_s.empty?
          File.join(Sketchup.temp_dir, 'MAVIC imagens')
        else
          File.join(File.dirname(model.path), "#{File.basename(model.path, '.*')} - imagens MAVIC")
        end
      end

      # Grava uma imagem recebida do painel (data URL base64) e coloca na capa ou nos renders.
      # alvo: 'capa' | 'render'. Devolve { 'ok', 'arquivo', 'temporaria' }.
      def self.receber_imagem(alvo, nome, data_url)
        m = data_url.to_s.match(%r{\Adata:image/(png|jpe?g|webp|gif|bmp);base64,(.+)\z}m)
        return { 'ok' => false, 'erro' => 'Formato não aceito: use PNG ou JPG.' } unless m
        ext = m[1] == 'jpeg' ? 'jpg' : m[1]
        unless %w[png jpg].include?(ext)
          return { 'ok' => false, 'erro' => "Imagem #{ext.upcase} não entra no LayOut: salve como PNG ou JPG." }
        end
        dir = pasta_imagens
        Dir.mkdir(dir) unless File.directory?(dir)
        base = File.basename(nome.to_s, '.*').gsub(/[\\\/:*?"<>|]/, '-').strip
        base = alvo.to_s == 'capa' ? 'Capa' : 'Render' if base.empty? || base =~ /\Aimage\z/i
        arq = File.join(dir, "#{base}.#{ext}")
        n = 2
        while File.exist?(arq)
          arq = File.join(dir, "#{base} (#{n}).#{ext}")
          n += 1
        end
        File.binwrite(arq, Base64.decode64(m[2]))
        if alvo.to_s == 'capa'
          salvar_config('capa_foto' => arq, 'capa_imagem' => 'foto')
        else
          salvar_config('renders' => config['renders'] + [{ 'arquivo' => arq, 'titulo' => titulo_de_arquivo(arq) }])
        end
        { 'ok' => true, 'arquivo' => arq, 'temporaria' => model.path.to_s.empty? }
      rescue StandardError => e
        { 'ok' => false, 'erro' => e.message }
      end

      # Procura a foto da capa no computador
      def self.escolher_foto_capa
        pasta_ini = Sketchup.read_default('MAVIC_Executivo', 'pasta_renders', '').to_s
        pasta_ini = File.dirname(model.path) if pasta_ini.empty? && !model.path.to_s.empty?
        arq = UI.openpanel('Escolher a foto da capa', pasta_ini, 'Imagens|*.jpg;*.jpeg;*.png||')
        return unless arq && File.exist?(arq)
        unless arq =~ EXT_IMAGEM
          UI.messagebox('Use imagens .jpg ou .png.')
          return
        end
        Sketchup.write_default('MAVIC_Executivo', 'pasta_renders', File.dirname(arq))
        salvar_config('capa_foto' => arq, 'capa_imagem' => 'foto')
      end

      # Largura e altura em pixels lidas do cabeçalho do arquivo (PNG / JPEG), sem carregar a imagem inteira
      def self.tamanho_imagem(arq)
        @tam_cache ||= {}
        chave = "#{arq}|#{File.mtime(arq).to_i rescue 0}"
        return @tam_cache[chave] if @tam_cache.key?(chave)
        tam = nil
        File.open(arq, 'rb') do |f|
          cab = f.read(24).to_s.b
          if cab[0, 8] == "\x89PNG\r\n\x1A\n".b
            tam = cab[16, 8].unpack('NN')
          elsif cab[0, 2] == "\xFF\xD8".b
            f.seek(2)
            loop do
              b = f.read(1)
              break unless b
              next unless b.ord == 0xFF
              cod = f.read(1)
              cod = f.read(1) while cod && cod.ord == 0xFF
              break unless cod
              c = cod.ord
              next if c == 0xD8 || c == 0x01 || (0xD0..0xD7).cover?(c)
              tam_seg = f.read(2).to_s.unpack1('n').to_i
              break if tam_seg < 2
              if (0xC0..0xCF).cover?(c) && ![0xC4, 0xC8, 0xCC].include?(c)
                h, w = f.read(5).to_s[1, 4].unpack('nn')
                tam = [w, h]
                break
              end
              f.seek(tam_seg - 2, IO::SEEK_CUR)
            end
          end
        end
        if (tam.nil? || tam.any? { |v| v.to_i <= 0 }) && defined?(Sketchup::ImageRep)
          ir = Sketchup::ImageRep.new(arq) rescue nil
          tam = [ir.width, ir.height] if ir && ir.width.to_i > 0
        end
        @tam_cache[chave] = tam
      rescue StandardError
        nil
      end

      def self.renders_validos(cfg)
        limpar_renders(cfg['renders']).each_with_index.map do |r, i|
          existe = File.exist?(r['arquivo'])
          tam = existe ? tamanho_imagem(r['arquivo']) : nil
          titulo = r['titulo'].to_s.empty? ? titulo_de_arquivo(r['arquivo']) : r['titulo']
          r.merge('titulo' => titulo, 'existe' => existe, 'n' => i + 1,
                  'asp' => tam ? (tam[0].to_f / [tam[1].to_f, 1].max).round(4) : 1.5)
        end
      end

      def self.data_capa(cfg)
        d = cfg['capa_data'].to_s.strip
        return d.upcase unless d.empty?
        t = Time.now
        "#{MESES[t.month - 1]} / #{t.year}"
      end

      # Escolhe a imagem da capa: arquivo de render ou cena de perspectiva do 1º móvel
      def self.imagem_capa(cfg, renders, moveis)
        modo = cfg['capa_imagem'].to_s
        return {} if modo == 'nenhuma'
        foto = cfg['capa_foto'].to_s
        if !foto.empty? && File.exist?(foto) && (modo == 'foto' || modo == 'auto')
          tam = tamanho_imagem(foto)
          return { 'arquivo' => foto, 'asp' => tam ? (tam[0].to_f / [tam[1].to_f, 1].max).round(4) : 1.4, 'foto' => true }
        end
        ok = renders.select { |r| r['existe'] }
        if modo.start_with?('render:')
          r = renders[modo.split(':').last.to_i - 1]
          return { 'arquivo' => r['arquivo'], 'asp' => r['asp'] } if r && r['existe']
        end
        return { 'arquivo' => ok[0]['arquivo'], 'asp' => ok[0]['asp'] } unless ok.empty?
        mv = moveis.find { |e| e.valid? }
        if mv
          n = Marcenaria.dados_movel(mv)['nome']
          # perspectiva sem as legendas 3D de material
          %w[Perspectiva\ caderno Perspectiva].each do |suf|
            return { 'cena' => "#{n} - #{suf}" } if model.pages["#{n} - #{suf}"]
          end
        end
        {}
      end

      # ---------- quais móveis ----------
      # Móveis do caderno: por padrão TODOS os móveis do arquivo; com alvo 'selecao', só os selecionados/abertos.
      def self.moveis_alvo(alvo = 'todos')
        if alvo.to_s != 'selecao'
          return Marcenaria.buscar_moveis(model.entities)
                           .sort_by { |e| e.get_attribute(Marcenaria::DICT_MOVEL, 'nome').to_s.downcase }
        end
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
        todos = Marcenaria.buscar_moveis(model.entities)
        nomes_todos = todos.map { |e| e.get_attribute(Marcenaria::DICT_MOVEL, 'nome').to_s }.sort_by(&:downcase)
        if model.selection.empty? && !Marcenaria.movel_da_selecao
          return { 'todos' => true, 'qtd' => 0, 'nomes' => [], 'total' => todos.size, 'nomes_todos' => nomes_todos }
        end
        mv = moveis_alvo('selecao')
        { 'qtd' => mv.size, 'nomes' => mv.map { |e| e.get_attribute(Marcenaria::DICT_MOVEL, 'nome') },
          'total' => todos.size, 'nomes_todos' => nomes_todos }
      rescue StandardError
        { 'qtd' => 0, 'nomes' => [], 'total' => 0, 'nomes_todos' => [] }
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

      def self.linha_cor(x1, y1, x2, y2, rgb, esp = 0.35)
        l = add(Layout::Path.new(Geom::Point2d.new(x1 * MM, y1 * MM), Geom::Point2d.new(x2 * MM, y2 * MM)))
        estilo(l) do |st|
          st.stroke_width = esp
          st.stroke_color = cor(rgb)
        end
        l
      end

      def self.poligono(pts_mm, fill_rgb, stroke_rgb, esp = 0.45)
        return nil if pts_mm.size < 3
        p = Layout::Path.new(Geom::Point2d.new(pts_mm[0][0] * MM, pts_mm[0][1] * MM),
                             Geom::Point2d.new(pts_mm[1][0] * MM, pts_mm[1][1] * MM))
        pts_mm[2..-1].each { |px, py| p.append_point(Geom::Point2d.new(px * MM, py * MM)) }
        p.close
        add(p)
        estilo(p) do |st|
          st.solid_filled = !fill_rgb.nil?
          st.fill_color = cor(fill_rgb) if fill_rgb
          st.stroke_width = esp
          st.stroke_color = cor(stroke_rgb) if stroke_rgb
        end
        p
      end

      def self.circulo_vet(cx, cy, r_mm, fill_rgb, stroke_rgb, esp = 0.55)
        el = add(Layout::Ellipse.new(Geom::Bounds2d.new((cx - r_mm) * MM, (cy - r_mm) * MM, (2 * r_mm) * MM, (2 * r_mm) * MM)))
        estilo(el) do |st|
          st.solid_filled = !fill_rgb.nil?
          st.fill_color = cor(fill_rgb) if fill_rgb
          st.stroke_width = esp
          st.stroke_color = cor(stroke_rgb) if stroke_rgb
        end
        el
      end

      # ---------- planta elétrica (NBR 5444) e hidráulica vetorial no LayOut ----------
      COR_TUE = [204, 34, 34].freeze
      COR_COTA_PL = [138, 108, 86].freeze
      COR_CHAM_PL = [130, 114, 98].freeze

      def self.tipo_elet_chave(it)
        tp = it['tipo'].to_s
        h = it['h'].to_f
        return 'tue' if tp == 'tue'
        return 'int' if tp == 'int'
        return 'luz' if tp == 'luz'
        return 'tv' if tp == 'tv'
        return 'dados' if tp == 'dados'
        return 'tug_baixa' if h <= 0.50
        return 'tug_alta' if h >= 1.70
        'tug_media'
      end

      # Desenha um símbolo elétrico NBR 5444 na planta (em mm no papel) saindo de (px, py) na direção (nx, ny)
      def self.desenhar_simbolo_eletrico(px, py, nx, ny, it, idx = 0)
        tx = -ny
        ty = nx
        chave = tipo_elet_chave(it)

        if chave == 'int'
          d = 2.0 + idx * 3.4
          linha_cor(px, py, px + nx * d, py + ny * d, PRETO, 0.5) if idx.zero?
          texto_cor('S', px + nx * (d + 1.5), py + ny * (d + 1.5), 6.2, true, PRETO,
                    Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
          return d + 2.8
        end

        if chave == 'luz'
          d = 3.2 + idx * 3.8
          cx = px + nx * d
          cy = py + ny * d
          linha_cor(px, py, px + nx * (d - 1.5), py + ny * (d - 1.5), PRETO, 0.45) if idx.zero?
          circulo_vet(cx, cy, 1.5, [245, 200, 50], PRETO, 0.45)
          linha_cor(cx - 1.0, cy - 1.0, cx + 1.0, cy + 1.0, PRETO, 0.3)
          linha_cor(cx - 1.0, cy + 1.0, cx + 1.0, cy - 1.0, PRETO, 0.3)
          return d + 1.8
        end

        # Triângulos NBR: base na parede + ponta apontando para fora
        d0 = 1.5 + idx * 3.1
        d1 = d0 + 2.7
        hb = 1.6
        bx = px + nx * d0
        by = py + ny * d0
        b1 = [bx - tx * hb, by - ty * hb]
        b2 = [bx + tx * hb, by + ty * hb]
        ap = [px + nx * d1, py + ny * d1]

        linha_cor(px, py, bx, by, chave == 'tue' ? COR_TUE : PRETO, 0.45) if idx.zero?

        case chave
        when 'tug_baixa'
          poligono([b1, b2, ap], BRANCO, PRETO, 0.45)
        when 'tug_media'
          poligono([b1, b2, ap], BRANCO, PRETO, 0.45)
          poligono([b1, [bx, by], ap], PRETO, PRETO, 0.15)
        when 'tug_alta'
          poligono([b1, b2, ap], PRETO, PRETO, 0.45)
        when 'tue'
          poligono([b1, b2, ap], COR_TUE, COR_TUE, 0.45)
        when 'tv', 'dados'
          rgb = Biblioteca::TIPOS[chave] ? Biblioteca::TIPOS[chave]['cor'] : [60, 90, 160]
          poligono([b1, b2, ap], BRANCO, rgb, 0.5)
          texto_cor(chave == 'tv' ? 'TV' : 'RJ', px + nx * (d1 + 1.8), py + ny * (d1 + 1.8), 4.2, true, rgb,
                    Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
          return d1 + 3.0
        end
        d1
      end

      # Desenha um símbolo hidráulico na planta (estilo técnico: haste colorida + círculo branco c/ sigla)
      def self.desenhar_simbolo_hidraulico(px, py, nx, ny, it, idx = 0)
        tp = it['tipo'].to_s
        info = Biblioteca::TIPOS[tp] || Biblioteca::TIPOS['af']
        rgb = info['cor'] || [26, 140, 216]
        sig = info['sigla'].to_s
        r = 2.0
        dc = 3.8 + idx * 4.4
        cx = px + nx * dc
        cy = py + ny * dc
        linha_cor(px, py, px + nx * (dc - r), py + ny * (dc - r), rgb, 0.55) if idx.zero?
        circulo_vet(cx, cy, r, BRANCO, rgb, 0.6)
        texto_cor(sig, cx, cy, 4.3, true, rgb, Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
        dc + r
      end

      # Evita sobreposição de posições 1D (em mm) garantindo espaçamento mínimo
      def self.separar_posicoes(vals, min_gap)
        return [] if vals.empty?
        ord = vals.each_with_index.sort_by { |v, _| v }
        pos = ord.map { |v, _| v.to_f }
        1.upto(pos.size - 1) do |i|
          pos[i] = pos[i - 1] + min_gap if pos[i] - pos[i - 1] < min_gap
        end
        # Centraliza de volta em torno da média original
        media_orig = vals.sum / vals.size.to_f
        media_nova = pos.sum / pos.size.to_f
        delta = media_orig - media_nova
        out = Array.new(vals.size)
        ord.each_with_index { |(_, orig_i), k| out[orig_i] = pos[k] + delta }
        out
      end

      def self.fmt_cm(metros)
        cm = (metros.to_f * 100.0).round(1)
        (cm - cm.round).abs < 0.05 ? cm.round.to_s : format('%.1f', cm).tr('.', ',')
      end

      # Cotas sequenciais em cm ao longo de cada parede com pontos
      def self.desenhar_cotas_parede(vp, cat, paredes_grp, zf)
        off_mm = cat == 'hidraulica' ? 8.6 : 7.6
        paredes_grp.each do |grp|
          ps = grp['ps']
          n = grp['n']
          ex = (Z_AXIS * n).normalize
          base = ps[0]['o']
          base_z = Geom::Point3d.new(base.x, base.y, zf)

          # Coleta posições dos itens ao longo da parede (em metros) e cantos salvos da face
          ss = []
          s_inis = []
          s_fims = []
          ps.each do |p|
            s0 = ((p['o'] - base) % ex) * Pontos::POL_M
            p['d']['itens'].each { |it| ss << (s0 + it['dx'].to_f) }
            if p['d']['p_s0'] && p['d']['p_s1']
              ci = s0 + p['d']['p_s0'].to_f
              cf = s0 + p['d']['p_s1'].to_f
              s_inis << ci if ci < s0 - 0.04 && (s0 - ci) <= 8.0
              s_fims << cf if cf > s0 + 0.04 && (cf - s0) <= 8.0
            end
          end
          ss.sort!
          stops = []
          stops << s_inis.max if !s_inis.empty? && (ss.first - s_inis.max) >= 0.04
          ss.each { |s| stops << s if stops.empty? || (s - stops.last).abs >= 0.03 }
          stops << s_fims.min if !s_fims.empty? && (s_fims.min - stops.last) >= 0.04
          next if stops.size < 2

          # Projeta eixo e normal no papel
          p0_3 = base_z + Geom::Vector3d.new(ex.x * stops.first.m, ex.y * stops.first.m, 0)
          p1_3 = base_z + Geom::Vector3d.new(ex.x * stops.last.m, ex.y * stops.last.m, 0)
          pn_3 = p0_3 + Geom::Vector3d.new(n.x * 0.2.m, n.y * 0.2.m, 0)
          q0 = vp.model_to_paper_point(p0_3) rescue nil
          q1 = vp.model_to_paper_point(p1_3) rescue nil
          qn = vp.model_to_paper_point(pn_3) rescue nil
          next unless q0 && q1 && qn

          vnx = (qn.x - q0.x) / MM
          vny = (qn.y - q0.y) / MM
          nlen = Math.hypot(vnx, vny)
          next if nlen < 1e-4
          nx = vnx / nlen
          ny = vny / nlen

          pts_p = stops.map do |s|
            p3 = base_z + Geom::Vector3d.new(ex.x * s.m, ex.y * s.m, 0)
            q = vp.model_to_paper_point(p3) rescue nil
            q ? [q.x / MM + nx * off_mm, q.y / MM + ny * off_mm, s] : nil
          end.compact
          next if pts_p.size < 2

          # Linha principal da cadeia de cotas
          linha_cor(pts_p.first[0], pts_p.first[1], pts_p.last[0], pts_p.last[1], COR_COTA_PL, 0.25)

          # Vetor direção ao longo da linha de cota no papel
          dx_l = pts_p.last[0] - pts_p.first[0]
          dy_l = pts_p.last[1] - pts_p.first[1]
          llen = Math.hypot(dx_l, dy_l)
          next if llen < 1e-3
          tx = dx_l / llen
          ty = dy_l / llen

          # Tiques + traço diagonal 45° em cada parada
          pts_p.each do |cx, cy, _|
            linha_cor(cx - nx * 1.1, cy - ny * 1.1, cx + nx * 1.1, cy + ny * 1.1, COR_COTA_PL, 0.22)
            sl = 0.85
            linha_cor(cx - (tx + nx) * sl, cy - (ty + ny) * sl, cx + (tx + nx) * sl, cy + (ty + ny) * sl, COR_COTA_PL, 0.35)
          end

          # Números em cm centrados em cada trecho
          (0...(pts_p.size - 1)).each do |i|
            ax, ay, sa = pts_p[i]
            bx, by, sb = pts_p[i + 1]
            seg_m = (sb - sa).abs
            seg_mm = Math.hypot(bx - ax, by - ay)
            next if seg_m < 0.04 || seg_mm < 2.2
            mx = (ax + bx) / 2.0 + nx * 2.1
            my = (ay + by) / 2.0 + ny * 2.1
            texto_cor(fmt_cm(seg_m), mx, my, seg_mm < 5.0 ? 4.4 : 5.0, false, COR_COTA_PL,
                      Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
          end
        rescue StandardError => e
          puts "[MAVIC Executivo] Cota parede: #{e.message}"
        end
      end

      # Desenha símbolos, cotas de parede e chamadas vetoriais sem sobreposição sobre a planta de pontos
      def self.desenhar_planta_pontos(vp, cat)
        ps = PontosCenas.pontos(cat)
        return if ps.empty?
        pl = PontosCenas.planta(cat)
        zf = pl ? pl['zf'] : ps.map { |p| p['o'].z.to_f }.min

        # Agrupa pontos por parede (mesma normal e plano)
        paredes_grp = []
        ps.each do |p|
          n = p['n']
          next if n.length.zero?
          dist = p['o'].x.to_f * n.x + p['o'].y.to_f * n.y
          alvo = paredes_grp.find { |g| (g['n'] % n) > 0.98 && (g['dist'] - dist).abs <= 2.5 }
          if alvo
            alvo['ps'] << p
          else
            paredes_grp << { 'n' => n, 'dist' => dist, 'ps' => [p] }
          end
        end

        # 1) Símbolos vetoriais agrupados por posição na parede + coleta de chamadas
        paredes_grp.each do |grp|
          n = grp['n']
          ex = (Z_AXIS * n).normalize
          base = grp['ps'][0]['o']
          base_z = Geom::Point3d.new(base.x, base.y, zf)

          # Achata todos os itens desta parede preservando rótulo do ponto pai
          itens_p = []
          grp['ps'].each do |p|
            s0 = ((p['o'] - base) % ex) * Pontos::POL_M
            rot = (p['d']['rotulo'] || p['d']['nome'] || '').to_s.strip.upcase
            p['d']['itens'].each do |it|
              itens_p << { 's' => s0 + it['dx'].to_f, 'it' => it, 'rot' => rot }
            end
          end
          itens_p.sort_by! { |x| [x['s'], x['it']['h'].to_f] }

          # Agrupa itens na mesma vertical (dentro de 6 cm) para empilhar os símbolos lado a lado
          pilhas = []
          itens_p.each do |x|
            if pilhas.empty? || (x['s'] - pilhas.last['s']).abs > 0.06
              pilhas << { 's' => x['s'], 'itens' => [x] }
            else
              pilhas.last['itens'] << x
            end
          end

          chamadas_p = []
          pilhas.each do |pilha|
            s_med = pilha['itens'].map { |x| x['s'] }.sum / pilha['itens'].size.to_f
            p3 = base_z + Geom::Vector3d.new(ex.x * s_med.m, ex.y * s_med.m, 0)
            pn = p3 + Geom::Vector3d.new(n.x * 0.2.m, n.y * 0.2.m, 0)
            q = vp.model_to_paper_point(p3) rescue nil
            qn = vp.model_to_paper_point(pn) rescue nil
            next unless q && qn
            px = q.x / MM
            py = q.y / MM
            vnx = qn.x / MM - px
            vny = qn.y / MM - py
            nlen = Math.hypot(vnx, vny)
            next if nlen < 1e-4
            nx = vnx / nlen
            ny = vny / nlen

            max_d = 0.0
            pilha['itens'].each_with_index do |x, idx|
              d_ext =
                if cat == 'eletrica'
                  desenhar_simbolo_eletrico(px, py, nx, ny, x['it'], idx)
                else
                  desenhar_simbolo_hidraulico(px, py, nx, ny, x['it'], idx)
                end
              max_d = [max_d, d_ext].max
            end

            # Monta texto limpo da chamada (pula interruptor simples "S" pois já é autoexplicativo)
            linhas = []
            pilha['itens'].each do |x|
              it = x['it']
              next if cat == 'eletrica' && it['tipo'] == 'int' && x['rot'] =~ /\AINTERRUPTOR\z/i
              h_txt = "h=#{Biblioteca.fmt(it['h'])}m"
              if cat == 'hidraulica'
                sig = Biblioteca::TIPOS[it['tipo']] ? Biblioteca::TIPOS[it['tipo']]['sigla'] : it['tipo'].to_s.upcase
                rot_limpo = x['rot'].empty? ? sig : x['rot']
                linhas << "#{rot_limpo} (#{sig}) | #{h_txt}"
              else
                rot_limpo = x['rot'].empty? || x['rot'] == 'TOMADA' ? '' : "#{x['rot']} "
                linhas << "#{rot_limpo}H=#{Biblioteca.fmt(it['h'])}m".strip
              end
            end
            linhas.uniq!
            next if linhas.empty?

            chamadas_p << {
              'px' => px, 'py' => py, 'nx' => nx, 'ny' => ny, 'max_d' => max_d,
              'txt' => linhas.join("\n")
            }
          end

          # 2) Distribui chamadas desta parede sem sobreposição
          next if chamadas_p.empty?
          nx0 = chamadas_p[0]['nx']
          ny0 = chamadas_p[0]['ny']
          off_ch = cat == 'hidraulica' ? 14.5 : 13.0
          if nx0.abs >= ny0.abs
            ys_sep = separar_posicoes(chamadas_p.map { |c| c['py'] }, 6.8)
            anc = nx0 >= 0 ? Layout::FormattedText::ANCHOR_TYPE_CENTER_LEFT : Layout::FormattedText::ANCHOR_TYPE_CENTER_RIGHT
            alinh = nx0 >= 0 ? :left : :right
            chamadas_p.each_with_index do |c, i|
              lx = c['px'] + c['nx'] * [off_ch, c['max_d'] + 4.5].max
              ly = ys_sep[i]
              sx = c['px'] + c['nx'] * (c['max_d'] + 0.6)
              sy = c['py'] + c['ny'] * (c['max_d'] + 0.6)
              mx = (sx + lx) / 2.0
              linha_cor(sx, sy, mx, sy, COR_CHAM_PL, 0.25)
              linha_cor(mx, sy, mx, ly, COR_CHAM_PL, 0.25)
              linha_cor(mx, ly, lx, ly, COR_CHAM_PL, 0.25)
              tx_x = nx0 >= 0 ? lx + 1.2 : lx - 1.2
              ft = texto_cor(c['txt'], tx_x, ly, 5.4, false, PRETO, anc)
              estilo(ft) do |st|
                if alinh == :right && defined?(Layout::Style::TEXT_ALIGN_RIGHT) && st.respond_to?(:text_alignment=)
                  st.text_alignment = Layout::Style::TEXT_ALIGN_RIGHT
                end
              end
            end
          else
            xs_sep = separar_posicoes(chamadas_p.map { |c| c['px'] }, 20.0)
            anc = ny0 >= 0 ? Layout::FormattedText::ANCHOR_TYPE_TOP_CENTER : Layout::FormattedText::ANCHOR_TYPE_BOTTOM_CENTER
            chamadas_p.each_with_index do |c, i|
              lx = xs_sep[i]
              ly = c['py'] + c['ny'] * [off_ch, c['max_d'] + 4.5].max
              sx = c['px'] + c['nx'] * (c['max_d'] + 0.6)
              sy = c['py'] + c['ny'] * (c['max_d'] + 0.6)
              my = (sy + ly) / 2.0
              linha_cor(sx, sy, sx, my, COR_CHAM_PL, 0.25)
              linha_cor(sx, my, lx, my, COR_CHAM_PL, 0.25)
              linha_cor(lx, my, lx, ly, COR_CHAM_PL, 0.25)
              tx_y = ny0 >= 0 ? ly + 1.0 : ly - 1.0
              ft = texto_cor(c['txt'], lx, tx_y, 5.4, false, PRETO, anc)
              estilo(ft) { |st| st.text_alignment = Layout::Style::TEXT_ALIGN_CENTER if defined?(Layout::Style::TEXT_ALIGN_CENTER) && st.respond_to?(:text_alignment=) }
            end
          end
        end

        # 3) Cotas em cm ao longo de cada parede
        desenhar_cotas_parede(vp, cat, paredes_grp, zf)
      rescue StandardError => e
        puts "[MAVIC Executivo] Planta pontos #{cat}: #{e.message}"
      end

      # Painel lateral de Legenda Gráfica + Resumo Quantitativo para Elétrica e Hidráulica
      def self.desenhar_legenda_pontos(fw, fh, cat)
        lw = LEG_W - 2.0
        lx = fw - MARGEM - lw - 2.0
        ly = MARGEM + CABECALHO + 4.0
        max_h = fh - MARGEM - RODAPE - ly - 4.0
        ps = PontosCenas.pontos(cat)
        cont_chave = Hash.new(0)
        ps.each do |p|
          p['d']['itens'].each do |it|
            k = cat == 'eletrica' ? tipo_elet_chave(it) : it['tipo'].to_s
            cont_chave[k] += 1
          end
        end

        chaves_elet = [
          ['tug_baixa', 'Tomada baixa (H≤0,50m)', { 'tipo' => 'tug', 'h' => 0.30 }],
          ['tug_media', 'Tomada média (0,51–1,69m)', { 'tipo' => 'tug', 'h' => 1.10 }],
          ['tug_alta',  'Tomada alta (H≥1,70m)',  { 'tipo' => 'tug', 'h' => 2.00 }],
          ['tue',       'Tomada específica (TUE)', { 'tipo' => 'tue', 'h' => 0.60 }],
          ['int',       'Interruptor (S)',         { 'tipo' => 'int', 'h' => 1.10 }],
          ['luz',       'Ponto de luz (parede)',   { 'tipo' => 'luz', 'h' => 1.80 }],
          ['tv',        'Ponto de TV / antena',    { 'tipo' => 'tv',  'h' => 1.20 }],
          ['dados',     'Ponto de rede (RJ45)',    { 'tipo' => 'dados', 'h' => 0.30 }]
        ]
        chaves_hid = [
          ['af',  'Água fria | h=informada',   { 'tipo' => 'af',  'h' => 0.60 }],
          ['aq',  'Água quente | h=informada', { 'tipo' => 'aq',  'h' => 0.60 }],
          ['esg', 'Esgoto | h=informada',      { 'tipo' => 'esg', 'h' => 0.50 }],
          ['reg', 'Registro | h=informada',    { 'tipo' => 'reg', 'h' => 1.80 }],
          ['gas', 'Gás | h=informada',         { 'tipo' => 'gas', 'h' => 0.60 }]
        ]

        itens_leg = (cat == 'eletrica' ? chaves_elet : chaves_hid).select { |k, _, _| cont_chave[k] > 0 }
        # Se tiver menos de 3 tipos usados, exibe os 4 principais da disciplina para a prancha ficar completa
        if itens_leg.size < 3
          base_vis = cat == 'eletrica' ? chaves_elet.first(5) : chaves_hid.first(4)
          base_vis.each { |row| itens_leg << row unless itens_leg.any? { |x| x[0] == row[0] } }
        end

        resumo = PontosCenas.resumo(cat)
        alt_leg = 10.0 + itens_leg.size * 7.8 + (resumo.empty? ? 4.0 : 10.0 + [resumo.size, 14].min * 4.6)
        alt_leg = [alt_leg, max_h].min

        # Cartão de fundo Alabastro com borda sutil
        retangulo_cheio(lx, ly, lw, alt_leg, ALABASTRO)
        borda = retangulo(lx, ly, lw, alt_leg, 0.3)
        estilo(borda) { |st| st.stroke_color = cor([212, 200, 186]) }

        # Cabeçalho da legenda
        retangulo_cheio(lx, ly, lw, 7.5, AREIA)
        retangulo_cheio(lx, ly, 2.0, 7.5, BRONZE)
        titulo_leg = cat == 'eletrica' ? 'LEGENDA · ELÉTRICA' : 'LEGENDA · HIDRÁULICA'
        texto_cor(titulo_leg, lx + 4.5, ly + 3.75, 6.8, true, PRETO,
                  Layout::FormattedText::ANCHOR_TYPE_CENTER_LEFT)

        cy = ly + 11.5
        itens_leg.each do |k, desc, ex_it|
          break if cy > ly + alt_leg - 6.0
          if cat == 'eletrica'
            desenhar_simbolo_eletrico(lx + 4.2, cy, 1.0, 0.0, ex_it, 0)
          else
            desenhar_simbolo_hidraulico(lx + 3.8, cy, 1.0, 0.0, ex_it, 0)
          end
          texto_cor(desc, lx + 12.2, cy, 5.8, false, PRETO, Layout::FormattedText::ANCHOR_TYPE_CENTER_LEFT)
          qtd = cont_chave[k]
          if qtd > 0
            texto_cor("#{qtd} un", lx + lw - 2.5, cy, 5.6, true, BRONZE2,
                      Layout::FormattedText::ANCHOR_TYPE_CENTER_RIGHT)
          end
          cy += 7.8
        end

        if !resumo.empty? && cy < ly + alt_leg - 12.0
          cy += 1.5
          linha_cor(lx + 3.0, cy, lx + lw - 3.0, cy, [212, 200, 186], 0.3)
          cy += 4.2
          texto_cor('QUANTITATIVO POR ALTURA', lx + 3.5, cy, 5.4, true, BRONZE,
                    Layout::FormattedText::ANCHOR_TYPE_CENTER_LEFT)
          cy += 4.8
          resumo.first(14).each do |lin|
            break if cy > ly + alt_leg - 3.5
            texto_cor(lin, lx + 3.5, cy, 5.4, false, PRETO, Layout::FormattedText::ANCHOR_TYPE_CENTER_LEFT)
            cy += 4.5
          end
        end
      rescue StandardError => e
        puts "[MAVIC Executivo] Legenda #{cat}: #{e.message}"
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
          mat = Marcenaria.material_peca(x)
          next unless mat
          next if ocultos.include?(mat.name)
          desc = Marcenaria.desc_material(mat, cfgm).to_s.strip
          next if desc.empty?
          grupo = Marcenaria.grupo_peca(x)
          esp = Marcenaria.espessura(x['e'], x['bb'])
          chave = [grupo, desc]
          vol = x['bb'].width.to_f * x['bb'].depth.to_f
          reg = (grupos[chave] ||= { 'x' => x, 'vol' => vol, 'esps' => [], 'todas' => [] })
          reg['todas'] << x['bb']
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
          # pontos candidatos (centro de cada peça do grupo e um ponto perto da borda esquerda dela)
          cands = reg['todas'].flat_map do |b|
            zm = (b.min.z + b.max.z) / 2.0
            [Geom::Point3d.new((b.min.x + b.max.x) / 2.0, b.min.y, zm).transform(tw),
             Geom::Point3d.new(b.min.x + (b.max.x - b.min.x) * 0.15, b.min.y, zm).transform(tw),
             Geom::Point3d.new(b.max.x - (b.max.x - b.min.x) * 0.15, b.min.y, zm).transform(tw)]
          end
          [t, pt, cands]
        end
      rescue StandardError => e
        puts "[MAVIC Executivo] Chamadas: #{e.message}"
        []
      end

      # Quebra texto longo em linhas curtas (<= 22 chars) para caber com folga na coluna à esquerda
      def self.quebrar_chamada(t)
        s = t.to_s.strip
        return s if s.size <= 22
        linhas = []
        palavras = s.split(/\s+/)
        atual = ''
        palavras.each do |pal|
          if atual.empty?
            atual = pal
          elsif (atual.size + 1 + pal.size) <= 22
            atual = "#{atual} #{pal}"
          else
            linhas << atual
            atual = pal
          end
        end
        linhas << atual unless atual.empty?
        linhas.join("\n")
      end

      # Limites reais no papel (em mm) do móvel projetado no viewport, sem contar grupos gerados do MAVIC
      def self.limites_papel_movel(vp, mv, incluir_ignorados: false)
        return nil unless vp && mv && mv.valid?
        cam = Marcenaria.encontrar_caminho(model.entities, mv)
        return nil unless cam
        w = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
        bb = Geom::BoundingBox.new
        if incluir_ignorados
          mv.definition.entities.each do |e|
            next unless e.valid? && !e.hidden?
            next if Marcenaria.gerado?(e)
            next if e.is_a?(Sketchup::SectionPlane) || e.is_a?(Sketchup::ConstructionLine) || e.is_a?(Sketchup::ConstructionPoint)
            b = e.bounds
            8.times { |i| bb.add(b.corner(i).transform(w)) } unless b.empty?
          end
        else
          tw = w * Marcenaria.quadro(Marcenaria.dados_movel(mv)['frente'])
          bl = Marcenaria.limites_movel(mv)
          8.times { |i| bb.add(bl.corner(i).transform(tw)) } unless bl.empty?
        end
        return nil if bb.empty?
        xs = []
        ys = []
        8.times do |i|
          p2 = vp.model_to_paper_point(bb.corner(i)) rescue nil
          next unless p2
          xs << p2.x / MM
          ys << p2.y / MM
        end
        return nil if xs.empty?
        [xs.min, xs.max, ys.min, ys.max]
      rescue StandardError
        nil
      end

      # Textos SEMPRE na coluna branca à esquerda do móvel (nunca em cima do desenho) + cotovelo e pontinho bronze
      def self.desenhar_chamadas(v, lista, x, y, h, mv = nil)
        # cada chamada aponta para o ponto do grupo mais à esquerda no papel (lado dos textos),
        # assim a linha não atravessa o desenho
        alvos = lista.map do |t, p3, cands|
          pts = ([p3] + (cands || [])).map { |q| v.model_to_paper_point(q) rescue nil }.compact
          p2 = pts.min_by { |q| q.x }
          p2 ? [t, p2] : nil
        end.compact.sort_by { |_, p2| p2.y }
        n = alvos.size
        return if n.zero?

        lim = limites_papel_movel(v, mv, incluir_ignorados: true)
        movel_min_x = lim ? lim[0] : (x + CHAMADA + 3.0)
        # Mantém o texto estritamente na faixa branca à esquerda do móvel (folga mínima de 6 mm fora do móvel)
        lx = x + CHAMADA - 1.5
        lx = [lx, movel_min_x - 6.0].min
        lx = [lx, MARGEM + 26.0].max

        alt = [[h / n, 14.0].min, 9.0].max
        topo = y + (h - alt * n) / 2.0
        topo = [topo, y + 3.0].max

        alvos.each_with_index do |(t, p2), i|
          ty = topo + i * alt + alt / 2.0
          txt = quebrar_chamada(t)
          ft = add(Layout::FormattedText.new(txt, Geom::Point2d.new((lx - 1.5) * MM, ty * MM),
                                             Layout::FormattedText::ANCHOR_TYPE_CENTER_RIGHT))
          estilo(ft) do |st|
            st.font_size = 6.2
            st.text_color = cor(PRETO)
            st.text_alignment = Layout::Style::TEXT_ALIGN_RIGHT if defined?(Layout::Style::TEXT_ALIGN_RIGHT) && st.respond_to?(:text_alignment=)
          end
          # Linha com pequeno cotovelo horizontal saindo do texto até o pontinho na peça
          cotovelo_x = [lx + 3.5, (p2.x / MM) - 1.0].min
          cotovelo_x = lx if cotovelo_x < lx
          l = Layout::Path.new(Geom::Point2d.new(lx * MM, ty * MM), Geom::Point2d.new(cotovelo_x * MM, ty * MM))
          l.append_point(p2)
          add(l)
          estilo(l) do |st|
            st.stroke_width = 0.28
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

      # ---------- cotas vetoriais arquitetônicas nativas no LayOut ----------
      COR_COTA_LIN  = [118, 108, 98].freeze
      COR_COTA_TIQ  = [78, 70, 62].freeze
      COR_COTA_TXT  = [28, 27, 25].freeze

      def self.fmt_metro_cota(pol)
        format('%.2f', (pol.to_f * 0.0254)).tr('.', ',')
      end

      # Desenha uma cadeia de cotas limpa em mm no papel, com tiques 45°, folga do móvel e anti-colisão
      # caixas [x0, y0, x1, y1] (mm) dos números de cota da vista atual
      def self.caixas_cota
        @caixas_cota ||= []
      end

      def self.limpar_caixas_cota
        @caixas_cota = []
        @ocupado_cota = {}
      end

      # até onde (no papel, mm) as cotas já ocupam cada lado da vista: [horizontal?, sinal] => coordenada mais externa
      def self.ocupado_cota
        @ocupado_cota ||= {}
      end

      def self.marcar_ocupado(chave, valor)
        atual = ocupado_cota[chave]
        ocupado_cota[chave] = atual.nil? ? valor : (chave[1] > 0 ? [atual, valor].max : [atual, valor].min)
      end

      # Tamanho aproximado do número no papel (mm): fonte em pt, algarismos ~0,58 em
      def self.meia_largura_cota(txt, tam)
        txt.size * tam * 0.3528 * 0.29 + 0.45
      end

      def self.meia_altura_cota(tam)
        tam * 0.3528 * 0.5 + 0.25
      end

      def self.caixa_livre?(cx0, cy0, cx1, cy1, folga = 0.5)
        caixas_cota.none? { |c| cx0 < c[2] + folga && cx1 > c[0] - folga && cy0 < c[3] + folga && cy1 > c[1] - folga }
      end

      # Linha que abre um vãozinho onde cruza um número de cota (só linhas verticais ou horizontais no papel)
      def self.linha_com_vaos(x1, y1, x2, y2, rgb, esp)
        vert = (x2 - x1).abs < 0.05
        horiz = (y2 - y1).abs < 0.05
        return linha_cor(x1, y1, x2, y2, rgb, esp) unless vert || horiz
        a, b = vert ? [y1, y2].minmax : [x1, x2].minmax
        fixo = vert ? x1 : y1
        vaos = caixas_cota.map do |c|
          if vert
            fixo.between?(c[0] - 0.5, c[2] + 0.5) ? [c[1] - 0.5, c[3] + 0.5] : nil
          else
            fixo.between?(c[1] - 0.5, c[3] + 0.5) ? [c[0] - 0.5, c[2] + 0.5] : nil
          end
        end.compact.sort
        ini = a
        vaos.each do |va, vb|
          next if vb <= ini || va >= b
          if va > ini
            vert ? linha_cor(fixo, ini, fixo, va, rgb, esp) : linha_cor(ini, fixo, va, fixo, rgb, esp)
          end
          ini = [ini, vb].max
        end
        if ini < b
          vert ? linha_cor(fixo, ini, fixo, b, rgb, esp) : linha_cor(ini, fixo, b, fixo, rgb, esp)
        end
      end

      # Junta trechos menores que `minimo` mm no papel (não cabe número): tira o ponto do meio e soma ao vizinho
      # menor. As pontas ficam; a cadeia continua somando o total.
      def self.enxugar_cadeia(pts, eixo, minimo = 1.9)
        pts = pts.dup
        while pts.size > 2
          segs = (0...(pts.size - 1)).map { |i| (pts[i + 1][eixo] - pts[i][eixo]).abs }
          i = (0...segs.size).min_by { |k| segs[k] }
          break if segs[i] >= minimo
          rm = if i.zero?
                 1
               elsif i == segs.size - 1
                 i
               else
                 segs[i - 1] <= segs[i + 1] ? i : i + 1
               end
          pts.delete_at(rm)
        end
        pts
      end

      # Posições para o número de um trecho, da melhor para a pior: na linha (dentro/fora), deslizando um pouco
      # ao longo da linha, pela ponta da cadeia e, por último, uma faixa a mais por fora. Nunca mais longe que isso.
      def self.candidatos_numero(c, dentro, fora, passo, desliza, ponta_ini, ponta_fim)
        out = [[c, dentro], [c, fora]]
        [1, -1, 2, -2].each do |k|
          out << [c + k * desliza, dentro]
          out << [c + k * desliza, fora]
        end
        out << [ponta_ini, dentro] if ponta_ini
        out << [ponta_fim, dentro] if ponta_fim
        fora2 = fora + passo
        out << [c, fora2]
        [1, -1].each { |k| out << [c + k * desliza, fora2] }
        out
      end

      def self.desenhar_cadeia_cota(vp, pts3_vals, dir_fora3, lim_papel, nivel, total: false)
        return if pts3_vals.size < 2
        # Projeta pontos e direção para fora no papel
        proj = pts3_vals.map do |p3, val_pol|
          q = vp.model_to_paper_point(p3) rescue nil
          q ? [q.x / MM, q.y / MM, val_pol] : nil
        end.compact
        return if proj.size < 2

        q_base = vp.model_to_paper_point(pts3_vals[0][0]) rescue nil
        q_dir  = vp.model_to_paper_point(pts3_vals[0][0] + dir_fora3) rescue nil
        return unless q_base && q_dir

        vnx = (q_dir.x - q_base.x) / MM
        vny = (q_dir.y - q_base.y) / MM
        nlen = Math.hypot(vnx, vny)
        return if nlen < 1e-4
        nx = vnx / nlen
        ny = vny / nlen

        off_mm = nivel == 1 ? 6.0 : 11.8
        gap_mm = 1.6
        pass_mm = 1.3
        eh_horiz = ny.abs >= nx.abs

        if eh_horiz
          # Cadeia horizontal (embaixo: ny > 0; em cima: ny < 0)
          sinal = ny >= 0 ? 1.0 : -1.0
          base_y =
            if lim_papel
              sinal > 0 ? [lim_papel[3], proj.map { |p| p[1] }.max].max : [lim_papel[2], proj.map { |p| p[1] }.min].min
            else
              sinal > 0 ? proj.map { |p| p[1] }.max : proj.map { |p| p[1] }.min
            end
          line_y = base_y + sinal * off_mm
          chave = [true, sinal]
          if nivel > 1 && ocupado_cota[chave]
            line_y = sinal > 0 ? [line_y, ocupado_cota[chave] + 3.0].max : [line_y, ocupado_cota[chave] - 3.0].min
          end
          pts = enxugar_cadeia(proj.sort_by { |p| p[0] }, 0)
          return if (pts.last[0] - pts.first[0]).abs < 1.5
          return if !total && pts.size <= 2 && proj.size > 2 # sobrou só o total: a cota total já mostra

          # Linha principal da cota
          linha_cor(pts.first[0], line_y, pts.last[0], line_y, COR_COTA_LIN, total ? 0.30 : 0.24)

          # Linhas de chamada + tiques 45°
          pts.each do |px, py, _|
            y_ini = (sinal > 0 ? [py, base_y].min : [py, base_y].max) + sinal * gap_mm
            y_ini = base_y + sinal * gap_mm if (sinal > 0 && y_ini > base_y + gap_mm) || (sinal < 0 && y_ini < base_y - gap_mm)
            linha_cor(px, y_ini, px, line_y + sinal * pass_mm, COR_COTA_LIN, 0.20)
            sl = 1.05
            linha_cor(px - sl, line_y + sl, px + sl, line_y - sl, COR_COTA_TIQ, 0.42)
          end

          # Números: cada um vai para a primeira faixa livre (dentro da linha, logo fora, e mais para fora),
          # nunca em cima de outro número, da cota total ou de outra cadeia
          marcar_ocupado(chave, line_y + sinal * pass_mm)
          nseg = pts.size - 1
          (0...nseg).each do |i|
            ax, _, va = pts[i]
            bx, _, vb = pts[i + 1]
            dist_pol = (vb - va).abs
            seg_mm = (bx - ax).abs
            next if dist_pol < 10.mm.to_f || seg_mm < 1.0
            txt = fmt_metro_cota(dist_pol)
            tam = total ? 6.0 : (seg_mm < 7.0 ? 5.0 : 5.6)
            mw = meia_largura_cota(txt, tam)
            mh = meia_altura_cota(tam)
            cx = (ax + bx) / 2.0
            dentro = line_y - sinal * (mh + 0.35)
            fora = line_y + sinal * (mh + 0.45)
            cands = candidatos_numero(cx, dentro, fora, sinal * (2 * mh + 0.4), mw * 0.7,
                                      i.zero? && seg_mm < 2 * mw ? pts.first[0] - mw - 1.4 : nil,
                                      i == nseg - 1 && seg_mm < 2 * mw ? pts.last[0] + mw + 1.4 : nil)
              .map { |x, y| [x, y] }
            tx, ty = cands.find { |x, y| caixa_livre?(x - mw, y - mh, x + mw, y + mh) } || [cx, fora]
            caixas_cota << [tx - mw, ty - mh, tx + mw, ty + mh]
            marcar_ocupado(chave, ty + sinal * mh)
            ft = texto_cor(txt, tx, ty, tam, total, COR_COTA_TXT, Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
            estilo(ft) { |st| st.text_alignment = Layout::Style::TEXT_ALIGN_CENTER if defined?(Layout::Style::TEXT_ALIGN_CENTER) && st.respond_to?(:text_alignment=) }
          end
        else
          # Cadeia vertical (direita: nx > 0; esquerda: nx < 0)
          sinal = nx >= 0 ? 1.0 : -1.0
          base_x =
            if lim_papel
              sinal > 0 ? [lim_papel[1], proj.map { |p| p[0] }.max].max : [lim_papel[0], proj.map { |p| p[0] }.min].min
            else
              sinal > 0 ? proj.map { |p| p[0] }.max : proj.map { |p| p[0] }.min
            end
          line_x = base_x + sinal * off_mm
          chave = [false, sinal]
          if nivel > 1 && ocupado_cota[chave]
            line_x = sinal > 0 ? [line_x, ocupado_cota[chave] + 3.0].max : [line_x, ocupado_cota[chave] - 3.0].min
          end
          pts = enxugar_cadeia(proj.sort_by { |p| p[1] }, 1)
          return if !total && pts.size <= 2 && proj.size > 2
          return if (pts.last[1] - pts.first[1]).abs < 1.5

          # Linha principal da cota
          linha_cor(line_x, pts.first[1], line_x, pts.last[1], COR_COTA_LIN, total ? 0.30 : 0.24)

          # Linhas de chamada + tiques 45°
          pts.each do |px, py, _|
            x_ini = base_x + sinal * gap_mm
            linha_cor(x_ini, py, line_x + sinal * pass_mm, py, COR_COTA_LIN, 0.20)
            sl = 1.05
            linha_cor(line_x - sl, py + sl, line_x + sl, py - sl, COR_COTA_TIQ, 0.42)
          end

          # Textos girados -90° (leitura de baixo para cima, NBR 10126), na primeira faixa livre
          marcar_ocupado(chave, line_x + sinal * pass_mm)
          nseg = pts.size - 1
          (0...nseg).each do |i|
            _, ay, va = pts[i]
            _, by, vb = pts[i + 1]
            dist_pol = (vb - va).abs
            seg_mm = (by - ay).abs
            next if dist_pol < 10.mm.to_f || seg_mm < 1.0
            txt = fmt_metro_cota(dist_pol)
            tam = total ? 6.0 : (seg_mm < 7.0 ? 5.0 : 5.6)
            mh = meia_largura_cota(txt, tam) # girado: a largura do texto vira altura
            mw = meia_altura_cota(tam)
            cy = (ay + by) / 2.0
            dentro = line_x - sinal * (mw + 0.35)
            fora = line_x + sinal * (mw + 0.45)
            # mesma lógica da horizontal, com os eixos trocados
            cands = candidatos_numero(cy, dentro, fora, sinal * (2 * mw + 0.4), mh * 0.7,
                                      i.zero? && seg_mm < 2 * mh ? pts.first[1] - mh - 1.4 : nil,
                                      i == nseg - 1 && seg_mm < 2 * mh ? pts.last[1] + mh + 1.4 : nil)
              .map { |y, x| [x, y] }
            tx, ty = cands.find { |x, y| caixa_livre?(x - mw, y - mh, x + mw, y + mh) } || [fora, cy]
            caixas_cota << [tx - mw, ty - mh, tx + mw, ty + mh]
            marcar_ocupado(chave, tx + sinal * mw)
            ft = texto_cor(txt, tx, ty, tam, total, COR_COTA_TXT, Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
            estilo(ft) { |st| st.text_alignment = Layout::Style::TEXT_ALIGN_CENTER if defined?(Layout::Style::TEXT_ALIGN_CENTER) && st.respond_to?(:text_alignment=) }
            if defined?(Geom::Transformation2d)
              ft.transform!(Geom::Transformation2d.rotation(Geom::Point2d.new(tx * MM, ty * MM), -Math::PI / 2.0)) rescue nil
            end
          end
        end
      rescue StandardError => e
        puts "[MAVIC Executivo] Cadeia cota: #{e.message}"
      end

      # Desenha todas as cotas vetoriais limpas de uma vista ortogonal de marcenaria no LayOut
      def self.desenhar_cotas_vista(vp, mv, k, dc = nil, cam = nil)
        dc ||= Marcenaria.calcular_cadeias_cotas(mv)
        return unless dc
        cam ||= Marcenaria.encontrar_caminho(model.entities, mv)
        return unless cam
        w_tr = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
        tw = w_tr * Marcenaria.quadro(Marcenaria.dados_movel(mv)['frente'])
        pt = ->(u, v, z) { Geom::Point3d.new(u, v, z).transform(tw) }
        vt = ->(u, v, z) { Geom::Vector3d.new(u, v, z).transform(tw) }
        lim = limites_papel_movel(vp, mv, incluir_ignorados: false)

        u0, u1, v0, v1, w0, w1 = dc['u0'], dc['u1'], dc['v0'], dc['v1'], dc['w0'], dc['w1']
        us_frente = dc['us_frente']
        us_topo   = dc['us_topo']
        ws        = dc['ws']
        vs        = dc['vs']
        ui        = dc['ui']
        wi        = dc['wi']
        uc        = (u0 + u1) / 2.0

        case k
        when 'frontal'
          if us_frente.size > 2
            desenhar_cadeia_cota(vp, us_frente.map { |u| [pt.call(u, v0, w0), u] }, vt.call(0, 0, -10.0), lim, 1)
          end
          desenhar_cadeia_cota(vp, [[pt.call(u0, v0, w0), u0], [pt.call(u1, v0, w0), u1]], vt.call(0, 0, -10.0), lim, us_frente.size > 2 ? 2 : 1, total: true)
          if us_topo.size > 2
            desenhar_cadeia_cota(vp, us_topo.map { |u| [pt.call(u, v0, w1), u] }, vt.call(0, 0, 10.0), lim, 1)
          end
          if ws.size > 2
            desenhar_cadeia_cota(vp, ws.map { |z| [pt.call(u1, v0, z), z] }, vt.call(10.0, 0, 0), lim, 1)
          end
          desenhar_cadeia_cota(vp, [[pt.call(u1, v0, w0), w0], [pt.call(u1, v0, w1), w1]], vt.call(10.0, 0, 0), lim, ws.size > 2 ? 2 : 1, total: true)

        when 'sem'
          if ui.size > 2
            desenhar_cadeia_cota(vp, ui.map { |u| [pt.call(u, v0, w1), u] }, vt.call(0, 0, 10.0), lim, 1)
          end
          desenhar_cadeia_cota(vp, [[pt.call(u0, v0, w1), u0], [pt.call(u1, v0, w1), u1]], vt.call(0, 0, 10.0), lim, ui.size > 2 ? 2 : 1, total: true)
          if wi.size > 2
            desenhar_cadeia_cota(vp, wi.map { |z| [pt.call(u0, v0, z), z] }, vt.call(-10.0, 0, 0), lim, 1)
          end
          desenhar_cadeia_cota(vp, [[pt.call(u0, v0, w0), w0], [pt.call(u0, v0, w1), w1]], vt.call(-10.0, 0, 0), lim, wi.size > 2 ? 2 : 1, total: true)

        when 'planta'
          us_pl = us_topo.size > 2 ? us_topo : us_frente
          if us_pl.size > 2
            desenhar_cadeia_cota(vp, us_pl.map { |u| [pt.call(u, v0, w1), u] }, vt.call(0, -10.0, 0), lim, 1)
          end
          desenhar_cadeia_cota(vp, [[pt.call(u0, v0, w1), u0], [pt.call(u1, v0, w1), u1]], vt.call(0, -10.0, 0), lim, us_pl.size > 2 ? 2 : 1, total: true)
          if vs.size > 2
            desenhar_cadeia_cota(vp, vs.map { |v| [pt.call(u1, v, w1), v] }, vt.call(10.0, 0, 0), lim, 1)
          end
          desenhar_cadeia_cota(vp, [[pt.call(u1, v0, w1), v0], [pt.call(u1, v1, w1), v1]], vt.call(10.0, 0, 0), lim, vs.size > 2 ? 2 : 1, total: true)

        when 'corte_b'
          if dc['corte_b_dir'] == 'long'
            # corte longitudinal: vista de frente no plano do corte (larguras internas embaixo, alturas à esquerda)
            vc = v0 + (v1 - v0) * Marcenaria.clamp_corte(dc['corte_b_pos'], 0.5)
            if ui.size > 2
              desenhar_cadeia_cota(vp, ui.map { |u| [pt.call(u, vc, w0), u] }, vt.call(0, 0, -10.0), lim, 1)
            end
            desenhar_cadeia_cota(vp, [[pt.call(u0, vc, w0), u0], [pt.call(u1, vc, w0), u1]], vt.call(0, 0, -10.0), lim, ui.size > 2 ? 2 : 1, total: true)
            if wi.size > 2
              desenhar_cadeia_cota(vp, wi.map { |z| [pt.call(u0, vc, z), z] }, vt.call(-10.0, 0, 0), lim, 1)
            end
            desenhar_cadeia_cota(vp, [[pt.call(u0, vc, w0), w0], [pt.call(u0, vc, w1), w1]], vt.call(-10.0, 0, 0), lim, wi.size > 2 ? 2 : 1, total: true)
          else
            desenhar_cotas_corte_trans(vp, pt, vt, lim, dc, dc['corte_b_pos'])
          end
        when 'corte'
          desenhar_cotas_corte_trans(vp, pt, vt, lim, dc, dc['corte_pos'])
        end
      rescue StandardError => e
        puts "[MAVIC Executivo] Cotas vista #{k}: #{e.message}"
      end

      def self.desenhar_cotas_corte_trans(vp, pt, vt, lim, dc, pos_c)
        u0, u1, v0, v1, w0, w1 = dc['u0'], dc['u1'], dc['v0'], dc['v1'], dc['w0'], dc['w1']
        vs = dc['vs']
        ws = dc['ws']
        uc = u0 + (u1 - u0) * Marcenaria.clamp_corte(pos_c, 0.5)
        if vs.size > 2
          desenhar_cadeia_cota(vp, vs.map { |v| [pt.call(uc, v, w0), v] }, vt.call(0, 0, -10.0), lim, 1)
        end
        desenhar_cadeia_cota(vp, [[pt.call(uc, v0, w0), v0], [pt.call(uc, v1, w0), v1]], vt.call(0, 0, -10.0), lim, vs.size > 2 ? 2 : 1, total: true)
        if ws.size > 2
          desenhar_cadeia_cota(vp, ws.map { |z| [pt.call(uc, v0, z), z] }, vt.call(0, -10.0, 0), lim, 1)
        end
        desenhar_cadeia_cota(vp, [[pt.call(uc, v0, w0), w0], [pt.call(uc, v0, w1), w1]], vt.call(0, -10.0, 0), lim, ws.size > 2 ? 2 : 1, total: true)
      end

      # Cabeça do símbolo de corte NBR 6492 (triângulo escuro apontando para a direção de visão
      # + círculo branco dividido com a letra do corte em cima e o nº da prancha embaixo)
      def self.desenhar_cabeca_corte(cx, cy, ox, oy, letra, folha_num, r = 2.6)
        px = -oy
        py = ox
        ap = [cx + ox * (r * 1.56), cy + oy * (r * 1.56)]
        s1 = [cx + px * (r * 1.18), cy + py * (r * 1.18)]
        s2 = [cx - px * (r * 1.18), cy - py * (r * 1.18)]
        poligono([ap, s1, s2], PRETO, PRETO, 0.25)
        circulo_vet(cx, cy, r, BRANCO, PRETO, 0.45)
        linha_cor(cx - r, cy, cx + r, cy, PRETO, 0.30)
        ft_l = texto_cor(letra, cx, cy - r * 0.44, 5.8, true, PRETO, Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
        estilo(ft_l) { |st| st.text_alignment = Layout::Style::TEXT_ALIGN_CENTER if defined?(Layout::Style::TEXT_ALIGN_CENTER) && st.respond_to?(:text_alignment=) }
        ft_n = texto_cor(folha_num, cx, cy + r * 0.46, 4.3, false, PRETO, Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
        estilo(ft_n) { |st| st.text_alignment = Layout::Style::TEXT_ALIGN_CENTER if defined?(Layout::Style::TEXT_ALIGN_CENTER) && st.respond_to?(:text_alignment=) }
      end

      # Desenha as linhas de corte NBR 6492 (CORTE AA e opcional CORTE BB) sobre Planta e Vista Frontal.
      # Retorna o maior Y inferior ocupado (mm) para o título da vista não encostar na bolha do corte.
      def self.desenhar_linhas_corte(vp, mv, k, dc = nil, cam = nil, folha_num = '01')
        return nil unless %w[planta frontal].include?(k)
        dc ||= Marcenaria.calcular_cadeias_cotas(mv)
        return nil unless dc
        cam ||= Marcenaria.encontrar_caminho(model.entities, mv)
        return nil unless cam
        lim = limites_papel_movel(vp, mv, incluir_ignorados: false)
        return nil unless lim

        w_tr = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
        tw = w_tr * Marcenaria.quadro(Marcenaria.dados_movel(mv)['frente'])
        pt = ->(u, v, z) { Geom::Point3d.new(u, v, z).transform(tw) }
        vt = ->(u, v, z) { Geom::Vector3d.new(u, v, z).transform(tw) }

        u0, u1, v0, v1, w0, w1 = dc['u0'], dc['u1'], dc['v0'], dc['v1'], dc['w0'], dc['w1']
        vm = (v0 + v1) / 2.0
        wm = (w0 + w1) / 2.0
        r = 2.6

        # Calcula folgas verticais livres das cotas existentes em cima e embaixo
        tem_cota_topo = (k == 'frontal' && dc['us_topo'] && dc['us_topo'].size > 2)
        tem_2_baixo =
          if k == 'planta'
            us_pl = (dc['us_topo'] && dc['us_topo'].size > 2) ? dc['us_topo'] : dc['us_frente']
            us_pl && us_pl.size > 2
          else
            dc['us_frente'] && dc['us_frente'].size > 2
          end

        y_top_base = lim[2] - (tem_cota_topo ? 13.0 : 5.0)
        y_bot_base = lim[3] + (tem_2_baixo ? 20.5 : 14.5)
        # as cabeças do corte ficam depois do último número de cota (não encostam em nada)
        oc_cima = ocupado_cota[[true, -1.0]]
        oc_baixo = ocupado_cota[[true, 1.0]]
        y_top_base = [y_top_base, oc_cima - r * 1.6 - 1.2].min if oc_cima
        y_bot_base = [y_bot_base, oc_baixo + r * 1.6 + 1.2].max if oc_baixo

        cortes = [['A', dc['corte_pos'], dc['inverter'] ? true : false]]
        if dc['corte_b']
          if dc['corte_b_dir'] == 'long'
            # corte longitudinal: só aparece na planta, como linha atravessando o móvel de um lado ao outro
            desenhar_corte_longitudinal(vp, pt, vt, lim, dc, folha_num, r) if k == 'planta'
          else
            cortes << ['B', dc['corte_b_pos'], dc['corte_b_inv'] ? true : false]
          end
        end

        cxs_anteriores = []
        max_y_bot = nil

        cortes.each do |letra, pos, inv|
          uc = u0 + (u1 - u0) * Marcenaria.clamp_corte(pos, 0.5)
          p_ref = pt.call(uc, vm, wm)
          q_ref = vp.model_to_paper_point(p_ref) rescue nil
          next unless q_ref
          cx = q_ref.x / MM

          # Direção real de visão da câmera do corte (inv=false olha para -X; inv=true olha para +X)
          dir3 = inv ? vt.call(10.0, 0, 0) : vt.call(-10.0, 0, 0)
          q_dir = vp.model_to_paper_point(p_ref + dir3) rescue nil
          next unless q_dir
          dx = (q_dir.x - q_ref.x) / MM
          dy = (q_dir.y - q_ref.y) / MM
          dlen = Math.hypot(dx, dy)
          next if dlen < 1e-4
          ox = dx / dlen
          oy = dy / dlen

          # Se Corte BB ficar muito próximo de Corte AA no papel, desloca um degrau vertical para não colidir
          colide = cxs_anteriores.any? { |x_prev| (cx - x_prev).abs < (r * 3.4) }
          y_top = colide ? (y_top_base - r * 2.3) : y_top_base
          y_bot = colide ? (y_bot_base + r * 2.3) : y_bot_base

          # Linha fina de corte passando por todo o desenho + cabeças NBR 6492 nas duas extremidades
          # linha contínua entre as cabeças (que ficam depois das cotas); abre vão só onde passa num número
          linha_com_vaos(cx, y_top + r, cx, y_bot - r, PRETO, 0.30)
          desenhar_cabeca_corte(cx, y_top, ox, oy, letra, folha_num, r)
          desenhar_cabeca_corte(cx, y_bot, ox, oy, letra, folha_num, r)

          cxs_anteriores << cx
          fundo = y_bot + r
          max_y_bot = max_y_bot ? [max_y_bot, fundo].max : fundo
        end
        max_y_bot
      rescue StandardError => e
        puts "[MAVIC Executivo] Linha corte #{k}: #{e.message}"
        nil
      end

      # Linha do Corte BB longitudinal na planta: atravessa o móvel no comprimento, na profundidade escolhida,
      # com as cabeças NBR 6492 nas duas pontas apontando para onde o corte olha (fundo ou frente).
      def self.desenhar_corte_longitudinal(vp, pt, vt, lim, dc, folha_num, r)
        u0, u1, v0, v1 = dc['u0'], dc['u1'], dc['v0'], dc['v1']
        wm = (dc['w0'] + dc['w1']) / 2.0
        vc = v0 + (v1 - v0) * Marcenaria.clamp_corte(dc['corte_b_pos'], 0.5)
        pa = vp.model_to_paper_point(pt.call(u0, vc, wm)) rescue nil
        pb = vp.model_to_paper_point(pt.call(u1, vc, wm)) rescue nil
        return unless pa && pb
        ax, ay = pa.x / MM, pa.y / MM
        bx, by = pb.x / MM, pb.y / MM
        dx, dy = bx - ax, by - ay
        dl = Math.hypot(dx, dy)
        return if dl < 1e-4
        ex, ey = dx / dl, dy / dl
        # direção de visão: para o fundo (+v) ou, invertido, para a frente (-v)
        p_ref = pt.call((u0 + u1) / 2.0, vc, wm)
        q_ref = vp.model_to_paper_point(p_ref) rescue nil
        q_dir = vp.model_to_paper_point(p_ref + (dc['corte_b_inv'] ? vt.call(0, -10.0, 0) : vt.call(0, 10.0, 0))) rescue nil
        return unless q_ref && q_dir
        ox = (q_dir.x - q_ref.x) / MM
        oy = (q_dir.y - q_ref.y) / MM
        ol = Math.hypot(ox, oy)
        return if ol < 1e-4
        ox /= ol
        oy /= ol
        # a linha atravessa o móvel; a cabeça do lado das cotas laterais fica depois delas
        ext_a = 8.0
        ext_b = dc['vs'] && dc['vs'].size > 2 ? 20.5 : 14.5
        x1, y1 = ax - ex * ext_a, ay - ey * ext_a
        x2, y2 = bx + ex * ext_b, by + ey * ext_b
        linha_com_vaos(x1 + ex * r, y1 + ey * r, x2 - ex * r, y2 - ey * r, PRETO, 0.30)
        desenhar_cabeca_corte(x1, y1, ox, oy, 'B', folha_num, r)
        desenhar_cabeca_corte(x2, y2, ox, oy, 'B', folha_num, r)
      rescue StandardError => e
        puts "[MAVIC Executivo] Corte longitudinal: #{e.message}"
      end

      # Rótulos das frentes ("GAVETA", "PORTA DE ABRIR", etc.) em texto vetorial nativo do LayOut
      def self.rotulos_frentes(mv, so_eletros: false)
        cam = Marcenaria.encontrar_caminho(model.entities, mv)
        return [] unless cam
        w = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
        tw = w * Marcenaria.quadro(Marcenaria.dados_movel(mv)['frente'])
        out = []
        (so_eletros ? [] : Marcenaria.ler_pecas(mv, so_marcadas: false)).each do |x|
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
        # eletrodomésticos que não aparecem: o nome fica escrito no vão
        Marcenaria.eletros_ocultos(mv).each do |x|
          nome = x['nome'].to_s.strip
          next if nome.empty?
          bb = x['bb']
          pt = Geom::Point3d.new((bb.min.x + bb.max.x) / 2.0, bb.min.y, (bb.min.z + bb.max.z) / 2.0).transform(tw)
          out << [nome, pt, bb.width.to_f * 25.4, bb.depth.to_f * 25.4]
        end
        out
      rescue StandardError
        []
      end

      ABREVIA_ROTULO = { 'PORTA DE ABRIR' => 'P. ABRIR', 'PORTA DE CORRER' => 'P. CORRER', 'BASCULANTE' => 'BASC.',
                         'GAVETA' => 'GAV.', 'GAVETÃO' => 'GAV.' }.freeze

      # Escolhe fonte e quebra de linha para o rótulo caber dentro da frente no papel (nil = não cabe)
      def self.encaixar_rotulo(txt, larg_papel, alt_papel, tam_max)
        palavras = txt.to_s.strip.split(/\s+/)
        return nil if palavras.empty?
        opcoes = [palavras.join(' ')]
        opcoes << palavras.join("\n") if palavras.size > 1
        if palavras.size > 2
          opcoes << [palavras[0], palavras[1..-1].join(' ')].join("\n")
          opcoes << [palavras[0..-2].join(' '), palavras[-1]].join("\n")
        end
        curto = ABREVIA_ROTULO[txt.to_s.strip.upcase]
        opcoes << curto if curto
        cabe_w = larg_papel * 0.86
        cabe_h = alt_papel * 0.8
        tam = tam_max
        while tam >= 3.0
          opcoes.each do |op|
            linhas = op.split("\n")
            w = linhas.map(&:size).max * tam * 0.3528 * 0.68
            h = linhas.size * tam * 0.3528 * 1.25
            return [op, tam, w, h] if w <= cabe_w && h <= cabe_h
          end
          tam -= 0.4
        end
        nil
      end

      def self.desenhar_rotulos_frentes(vp, lista, escala)
        return if lista.empty?
        s = escala.to_f > 0 ? escala.to_f : 25.0
        usadas = []
        lista.each do |txt, p3, larg_mm, alt_mm|
          p2 = vp.model_to_paper_point(p3) rescue nil
          next unless p2
          larg_papel = larg_mm.to_f / s
          alt_papel = (alt_mm || larg_mm).to_f / s
          tam_max = larg_papel < 15.0 || alt_papel < 5.5 ? 4.8 : (larg_papel < 24.0 || alt_papel < 8.5 ? 5.8 : 6.5)
          enc = encaixar_rotulo(txt, larg_papel, alt_papel, tam_max)
          next unless enc # frente pequena demais nesta escala: melhor sem rótulo que texto em cima de texto
          rotulo, tam, w, h = enc
          x = p2.x / MM
          y = p2.y / MM
          caixa = [x - w / 2.0, y - h / 2.0, x + w / 2.0, y + h / 2.0]
          next if usadas.any? { |c| caixa[0] < c[2] && caixa[2] > c[0] && caixa[1] < c[3] && caixa[3] > c[1] }
          usadas << caixa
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
      def self.vistas(ext, s, com_corte_b: false)
        larg, prof, alt = ext
        mc = 14.5 # folga enxuta no papel para cotas vetoriais e simbologia de corte NBR 6492
        pl = [larg / s + 2 * mc, prof / s + 2 * mc]
        fr = [larg / s + 2 * mc, alt / s + 2 * mc]
        ct = [prof / s + 2 * mc, alt / s + 2 * mc]
        tam = {
          'planta'  => pl,
          'frontal' => fr,
          'sem'     => fr,
          'corte'   => ct,
          'corte_b' => com_corte_b == 'long' ? fr : ct
        }
        ordem = com_corte_b ? (ORDEM_VISTAS + [['corte_b', 'Corte BB', '05', 'CORTE BB']]) : ORDEM_VISTAS
        # largura mínima para o título da vista caber embaixo dela
        ordem.map do |k, cena, num, nome|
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
      def self.compor_folha_unica(ext, aw, uh, nome, idx_mv, fixa, com_corte_b: false)
        escalas = fixa ? [fixa] : [15, 20, 25, 30, 50, 75, 100]
        escalas.each do |s|
          vs_map = vistas(ext, s, com_corte_b: com_corte_b).map { |v| [v['k'], v.merge('cena' => "#{nome} - #{v['cena']}", 'escala' => s, 'movel' => idx_mv)] }.to_h
          fr = vs_map['frontal']
          sem = vs_map['sem']
          co = vs_map['corte']
          co_b = vs_map['corte_b']
          pl = vs_map['planta']
          cortes_lista = co_b ? [co, co_b] : [co]
          base_persp = { 'num' => 'P', 'nome' => 'PERSPECTIVA', 'cena' => "#{nome} - Perspectiva caderno",
                         'escala' => nil, 'persp' => true, 'movel' => idx_mv }

          # Layout A: vistas altas em cima (Frontal, Interna, Corte AA [+ Corte BB]) + Perspectiva e Planta embaixo
          linha1 = [fr, sem] + cortes_lista
          w1 = linha1.map { |v| v['w'] }.sum + GAP * (linha1.size - 1)
          h1 = linha1.map { |v| v['h'] }.max + TITULO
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
              l1 = distribuir_linha(linha1, 0.0, aw, y1)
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
          pk = empacotar([fr, sem] + cortes_lista + [pl], rw, uh)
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

          # Layout C: Linha 1 [Perspectiva + Frontal], Linha 2 [Interna + Corte AA (+ Corte BB) + Planta]
          linha2c = [sem] + cortes_lista + [pl]
          w2c = linha2c.map { |v| v['w'] }.sum + GAP * (linha2c.size - 1)
          h2c = linha2c.map { |v| v['h'] }.max + TITULO
          h1c = fr['h'] + TITULO
          if w2c <= aw && (h1c + GAP + h2c) <= uh && (aw - fr['w'] - GAP) >= 102.0
            pw_c = [[aw - fr['w'] - GAP * 2, 175.0].min, 102.0].max
            ph_c = [[fr['h'], 125.0].min, 64.0].max
            persp = base_persp.merge('w' => pw_c.round(1), 'h' => ph_c.round(1))
            sobra_v = [uh - (h1c + GAP + h2c), 0.0].max
            y1 = TT + [sobra_v * 0.35, 10.0].min
            y2 = y1 + h1c + GAP + [sobra_v * 0.35, 14.0].min
            l1 = distribuir_linha([persp, fr], 0.0, aw, y1)
            l2 = distribuir_linha(linha2c, 0.0, aw, y2)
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
      def self.escolher(ext, aw, ah, fixa, com_corte_b: false)
        if fixa
          pk = empacotar(vistas(ext, fixa, com_corte_b: com_corte_b), aw, ah)
          return [fixa, pk] if pk
        end
        [15, 20, 25, 30, 50].each do |s|
          pk = empacotar(vistas(ext, s, com_corte_b: com_corte_b), aw, ah)
          return [s, pk] if pk && pk.size == 1
        end
        [20, 25, 30, 50, 75, 100].each do |s|
          pk = empacotar(vistas(ext, s, com_corte_b: com_corte_b), aw, ah)
          return [s, pk] if pk
        end
        [100, empacotar(vistas(ext, 100, com_corte_b: com_corte_b), aw * 10, ah * 10)]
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

      # Esconde textos e cotas do próprio modelo (ex.: "Lâmpada") que estejam dentro dos móveis
      def self.ocultar_anotacoes(moveis)
        out = []
        vistos = {}
        andar = lambda do |ents, nivel|
          return if nivel > 10
          ents.each do |e|
            next unless e.valid?
            if (e.is_a?(Sketchup::Text) || e.is_a?(Sketchup::Dimension)) && !e.hidden?
              e.hidden = true
              out << e
            elsif Marcenaria.inst?(e) && !Marcenaria.gerado?(e)
              d = Marcenaria.defn(e)
              next if d.nil? || vistos[d.object_id]
              vistos[d.object_id] = true
              andar.call(d.entities, nivel + 1)
            end
          end
        end
        moveis.each { |mv| andar.call(Marcenaria.defn(mv).entities, 0) }
        out
      rescue StandardError => e
        puts "[MAVIC Executivo] Ocultar anotações: #{e.message}"
        out || []
      end

      # Identificação M1, M2... na planta geral, em texto do LayOut (tamanho de prancha),
      # ao lado de cada móvel, no lado com espaço livre (sem ficar em cima de outro móvel).
      def self.desenhar_ids_planta_geral(vp, moveis, area)
        rets = moveis.map { |mv| limites_papel_movel(vp, mv, incluir_ignorados: false) }
        ocupados = rets.compact.map { |r| [r[0], r[2], r[1], r[3]] }
        moveis.each_with_index do |mv, i|
          r = rets[i]
          next unless r
          x0, x1, y0, y1 = r
          cod = "M#{i + 1}"
          nome = Marcenaria.dados_movel(mv)['nome'].to_s.upcase
          lw = [cod.size * 2.2, nome.size * 1.35].max + 2.0
          lh = 7.2
          xm = (x0 + x1) / 2.0
          ym = (y0 + y1) / 2.0
          g = 3.0
          opcoes = [
            [xm - lw / 2.0, y1 + g], [xm - lw / 2.0, y0 - g - lh],
            [x1 + g, ym - lh / 2.0], [x0 - g - lw, ym - lh / 2.0]
          ]
          livre = lambda do |bx, by|
            inside = bx >= area[0] + 1 && by >= area[1] + 1 && bx + lw <= area[2] - 1 && by + lh <= area[3] - 1
            inside && ocupados.none? { |o| bx < o[2] + 0.8 && bx + lw > o[0] - 0.8 && by < o[3] + 0.8 && by + lh > o[1] - 0.8 }
          end
          bx, by = opcoes.find { |ox, oy| livre.call(ox, oy) } || opcoes.first
          cx = bx + lw / 2.0
          texto_cor(cod, cx, by + 2.4, 9.0, true, VERMELHO, Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
          texto_cor(nome, cx, by + 5.9, 5.8, true, PRETO, Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
          ocupados << [bx, by, bx + lw, by + lh]
        end
      rescue StandardError => e
        puts "[MAVIC Executivo] Identificação planta geral: #{e.message}"
      end

      ESCALAS_GERAL = [20, 25, 50, 75, 100, 125, 150, 200, 250].freeze

      # Decide se a planta geral fica melhor girada 90° na folha (desenho comprido na vertical
      # numa folha deitada, ou o contrário). Compara quanto o desenho ocupa nos dois sentidos.
      def self.girar_planta?(w_mm, h_mm, aw, ah)
        w = w_mm.to_f + 400
        h = h_mm.to_f + 400
        return false if w <= 0 || h <= 0
        normal = [aw / w, ah / h].min
        girado = [aw / h, ah / w].min
        girado > normal * 1.08
      end

      def self.criar_planta_geral(nome_cena, moveis, caminhos, girar = false)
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

        cortes_alheios = Marcenaria.desligar_cortes(Marcenaria.contextos_acima(caminhos))
        ocultos = Marcenaria.ocultar_exceto(caminhos)
        revelados = Marcenaria.revelar(caminhos)
        ocultos.concat(ocultar_anotacoes(moveis))
        Marcenaria::TAGS_GERADAS.each { |n| Marcenaria.tag(n).visible = false }
        Marcenaria.tag(Marcenaria::TAG_FRENTES).visible = true
        moveis.each do |mv|
          ents = mv.definition.entities
          ents.active_section_plane = nil if ents.respond_to?(:active_section_plane=)
        end

        c = bb.center
        d = bb.diagonal.to_f * 3 + 2.m.to_f
        # girada: o eixo Y do modelo fica na horizontal da folha (cima = -X, direita = +Y)
        up = girar ? X_AXIS.reverse : Y_AXIS
        cam = Sketchup::Camera.new(Geom::Point3d.new(c.x, c.y, c.z + d), c, up)
        cam.perspective = false
        asp = view.vpwidth.to_f / [view.vpheight, 1].max
        lw, lh = girar ? [bb.height.to_f, bb.width.to_f] : [bb.width.to_f, bb.height.to_f]
        cam.height = [lh, lw / asp].max * 1.25
        view.camera = cam
        m.pages.add(nome_cena)

        ocultos.each { |e| e.hidden = false if e.valid? }
        Marcenaria.restaurar_revelados(revelados)
        Marcenaria.religar_cortes(cortes_alheios)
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
          cfg_b = Marcenaria.dados_movel(mv)
          tem_b = cfg_b['corte_b'] ? cfg_b['corte_b_dir'] : false

          # Quando há mais de um móvel, tenta encaixar em meia folha (dois por prancha).
          meia = (ah - SEP) / 2.0 - TT
          s = nil
          pacote = nil
          if !fixa && moveis.size > 1
            [20, 25].each do |e|
              pk = empacotar(vistas(ext, e, com_corte_b: tem_b), rw, meia)
              next unless pk && pk.size == 1
              s = e
              pacote = pk
              break
            end
          end

          # Se não coube em meia folha (ou é móvel único), usa o compositor inteligente de folha inteira
          if pacote.nil?
            comp = compor_folha_unica(ext, aw, ah - TT, nomes[i], i, fixa, com_corte_b: tem_b)
            if comp
              s_c, vs_c, alt_c = comp
              secs << { 'nome' => [cod, nomes[i].to_s.upcase].compact.join(' - '), 'altura' => alt_c,
                        'vistas' => vs_c, 'escala' => s_c, 'curto' => nomes[i] }
              next
            end
          end

          s, pacote = escolher(ext, rw, ah - TT, fixa, com_corte_b: tem_b) unless pacote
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
            folha = { 'titulo' => '', 'cabecalho' => 'EXECUTIVO DE MARCENARIA', 'de_movel' => true, 'secoes' => [], 'separadores' => [],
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
          moveis = moveis_fixos || moveis_alvo(cfg['alvo'])
          nomes = moveis.map { |e| Marcenaria.dados_movel(e)['nome'] }
          ambiente = (moveis.size == 1 ? nomes[0] : 'Ambiente') if ambiente.empty? && !moveis.empty?
          if moveis.size > 1
            eg = ext_moveis(moveis)
            gira = girar_planta?(eg[0], eg[1], aw, ah - TT - TITULO)
            eg = eg.reverse if gira
            sg = escala_unica(eg[0] + 400, eg[1] + 400, aw, ah - TT, ESCALAS_GERAL)
            folhas << {
              'titulo' => 'Planta geral', 'cabecalho' => 'EXECUTIVO DE MARCENARIA', 'escala_txt' => "1:#{sg}",
              'secoes' => [{ 'nome' => 'IDENTIFICAÇÃO DOS MÓVEIS', 'y' => 0.0 }], 'separadores' => [],
              'lista' => nomes.each_with_index.map { |n, i| "M#{i + 1} - #{n}" },
              # planta geral ocupa a folha inteira (a escala já é a maior que cabe; o desenho fica centrado)
              'vistas' => [{ 'x' => 0, 'y' => TT, 'w' => aw.round(1), 'h' => (ah - TT - TITULO).round(1),
                             'num' => '01', 'nome' => 'PLANTA GERAL',
                             'cena' => "#{ambiente} - Planta geral", 'escala' => sg, 'girada' => gira,
                             'planta_geral' => true }]
            }
          end
          folhas.concat(folhas_moveis(secoes_moveis(moveis, nomes, aw, ah, fixa), ah))
        end

        %w[eletrica hidraulica].each do |cat|
          next unless cfg[cat]
          pl = PontosCenas.planta(cat)
          next unless pl
          if ambiente.empty?
            nm_im = Pontos.imovel_cfg['nome'].to_s.strip
            ambiente = nm_im unless nm_im.empty?
          end
          rotulo = PontosCenas::NOMES[cat]
          letra = cat == 'eletrica' ? 'E' : 'H'
          disc = cat == 'eletrica' ? 'PONTOS ELÉTRICOS' : 'PONTOS HIDRÁULICOS'
          resumo = PontosCenas.resumo(cat)
          lw = pl['larg'] * 25.4
          lp = pl['prof'] * 25.4
          aw_pl = aw - LEG_W - 6.0
          ah_pl = ah - TT
          sp = escala_unica(lw, lp, aw_pl, ah_pl, [15, 20, 25, 30, 50, 75, 100, 125, 150, 200])
          vw = [lw / sp + 16.0, aw_pl].min
          vh = [lp / sp + 16.0, ah_pl - TITULO].min
          vx = [(aw_pl - vw) / 2.0, 0.0].max.round(1)
          vy = (TT + [(ah_pl - TITULO - vh) / 2.0, 0.0].max).round(1)
          base = { 'cabecalho' => "EXECUTIVO - #{disc}", 'lista' => resumo, 'separadores' => [],
                   'secoes' => [{ 'nome' => disc, 'y' => 0.0 }] }
          folhas << base.merge(
            'titulo' => "#{rotulo} - Planta", 'escala_txt' => "1:#{sp}", 'legenda_cat' => cat,
            'vistas' => [{ 'x' => vx, 'y' => vy, 'w' => vw.round(1), 'h' => vh.round(1), 'num' => "#{letra}1",
                           'nome' => "PLANTA DE #{disc}", 'cena' => PontosCenas.nome_cena(cat, 'Planta de pontos'),
                           'escala' => sp, 'planta_pontos' => cat }]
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
        # nome no cabeçalho e no carimbo: folha de móvel mostra o nome do(s) móvel(is)
        amb_digitado = cfg['ambiente'].to_s.strip
        folhas.each do |f|
          if f['de_movel'] && !f['titulo'].to_s.empty?
            f['movel_nome'] = f['titulo']
            f['nome_cab'] = amb_digitado.empty? ? f['titulo'] : amb_digitado
          elsif f['titulo'] == 'Planta geral' && amb_digitado.empty?
            f['nome_cab'] = 'PLANTA GERAL'
          else
            f['nome_cab'] = ambiente
          end
        end
        plano = { 'fw' => fw, 'fh' => fh, 'margem' => MARGEM, 'cabecalho' => CABECALHO, 'rodape' => RODAPE, 'tt' => TT,
                  'aw' => aw, 'ah' => ah, 'ambiente' => ambiente, 'folhas' => folhas }
        aplicar_custom(plano, cfg['layout_custom'])
        planejar_capa_e_renders(plano, cfg, moveis_fixos || (cfg['marcenaria'] ? moveis_alvo(cfg['alvo']) : []))
        plano
      end

      # Capa e folhas de render vêm antes dos desenhos: capa (01), renders (02, 03…), depois as pranchas técnicas.
      # 'extras' = quantas folhas vêm antes; os desenhos são numerados a partir daí.
      def self.planejar_capa_e_renders(plano, cfg, moveis)
        renders = renders_validos(cfg)
        usar = renders.select { |r| r['existe'] }
        tem_capa = cfg['capa'] != false
        extras = (tem_capa ? 1 : 0) + usar.size
        total = extras + plano['folhas'].size
        sumario = []
        sumario << ['01', 'CAPA'] if tem_capa
        usar.each_with_index do |r, i|
          sumario << [format('%02d', (tem_capa ? 2 : 1) + i), "IMAGEM #{format('%02d', i + 1)} - #{r['titulo'].to_s.upcase}"]
        end
        plano['folhas'].each_with_index do |f, i|
          tit = f['titulo'].to_s.empty? ? f['cabecalho'].to_s : f['titulo'].to_s
          sumario << [format('%02d', extras + i + 1), tit.upcase]
        end
        disc = []
        disc << 'MARCENARIA' if cfg['marcenaria'] && plano['folhas'].any? { |f| f['cabecalho'].to_s.include?('MARCENARIA') }
        disc << 'ELÉTRICA' if plano['folhas'].any? { |f| f['legenda_cat'] == 'eletrica' }
        disc << 'HIDRÁULICA' if plano['folhas'].any? { |f| f['legenda_cat'] == 'hidraulica' }
        titulo = cfg['capa_titulo'].to_s.strip
        titulo = plano['ambiente'].to_s if titulo.empty?
        plano['renders'] = renders
        plano['extras'] = extras
        plano['total'] = total
        plano['capa'] = tem_capa ? {
          'titulo' => titulo, 'cliente' => cfg['cliente'].to_s.strip, 'local' => cfg['capa_local'].to_s.strip,
          'data' => data_capa(cfg), 'disciplinas' => disc, 'sumario' => sumario,
          'imagem' => imagem_capa(cfg, renders, moveis),
          'ajuste' => cfg['capa_ajuste'].to_s == 'preencher' ? 'preencher' : 'inteira'
        } : nil
      end

      LAYOUT_VER = 5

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

      # Móvel dono da cena "Nome - Vista frontal" (o nome do móvel pode ter " - " dentro)
      def self.movel_da_cena(cena, mapa)
        partes = cena.to_s.split(' - ')
        (partes.size - 1).downto(1) do |n|
          mv = mapa[partes[0, n].join(' - ')]
          return mv if mv && mv.valid?
        end
        nil
      end

      # 8 cantos do móvel no mundo (só peças que entram no executivo: sem plano de corte, cotas ou decoração)
      def self.cantos_mundo(mv)
        cam = Marcenaria.encontrar_caminho(model.entities, mv)
        return [] unless cam
        w = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
        q = Marcenaria.quadro(Marcenaria.dados_movel(mv)['frente'])
        lb = Marcenaria.limites_movel(mv)
        return [] if lb.empty?
        tr = w * q
        (0..7).map { |i| lb.corner(i).transform(tr) }
      rescue StandardError
        []
      end

      def self.enquadrar_perspectiva(cam, pts, asp, ocupacao = 0.9)
        Marcenaria.enquadrar_perspectiva(cam, pts, asp, ocupacao)
      end

      # Reenquadra a câmera das cenas "Perspectiva caderno" na proporção real da caixa da prancha:
      # a prévia e o LayOut usam a mesma cena, então os dois mostram o móvel inteiro e centralizado
      def self.ajustar_perspectivas(plano)
        m = model
        mapa = Marcenaria.buscar_moveis(m.entities).map { |e| [e.get_attribute(Marcenaria::DICT_MOVEL, 'nome').to_s, e] }.to_h
        alvos = {}
        plano['folhas'].each do |f|
          (f['vistas'] || []).each do |v|
            next unless v['persp'] && !v['oculta']
            alvos[v['cena']] ||= [v['w'].to_f - CHAMADA - 3.0, 40.0].max / [v['h'].to_f, 40.0].max
          end
        end
        return if alvos.empty?
        m.start_operation('MAVIC - Enquadrar perspectivas', true, false, true)
        alvos.each do |cena, asp|
          pg = m.pages[cena]
          next unless pg && pg.valid? && pg.camera && pg.camera.perspective?
          mv = movel_da_cena(cena, mapa)
          next unless mv
          pts = cantos_mundo(mv)
          next if pts.empty?
          c = pg.camera
          nova = Sketchup::Camera.new(c.eye, c.target, c.up, true)
          nova.fov = c.fov
          Marcenaria.enquadrar_perspectiva(nova, pts, asp, 0.9)
          c.aspect_ratio = 0.0 if c.respond_to?(:aspect_ratio=) && c.aspect_ratio.to_f != 0.0
          c.set(nova.eye, nova.target, nova.up)
        end
        m.commit_operation
      rescue StandardError => e
        m.abort_operation rescue nil
        puts "[MAVIC Executivo] Ajustar perspectivas: #{e.message}"
      end

      # Captura miniaturas reais (JPEG base64) das cenas existentes com fundo sempre branco
      def self.capturar_miniaturas(plano)
        m = model
        view = m.active_view
        cenas = plano['folhas'].flat_map { |f| f['vistas'].map { |v| v['cena'] } }
        cena_capa = plano['capa'] && plano['capa']['imagem'] && plano['capa']['imagem']['cena']
        cenas << cena_capa if cena_capa
        cenas.uniq!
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
        hid_orig = pg_orig ? nil : m.entities.to_a.select { |e| e.respond_to?(:hidden?) }.map { |e| [e, e.hidden?] }.to_h
        sp_orig = m.entities.respond_to?(:active_section_plane) ? m.entities.active_section_plane : nil
        bol_ant = defined?(Bolinhas) ? Bolinhas.temporario(m, false) : nil

        ro = m.rendering_options
        chaves_ro = %w[BackgroundColor SkyColor GroundColor DrawGround DrawHorizon DisplaySky DisplayFog DisplaySketchAxes HideConstructionGeometry DisplaySectionPlanes DisplaySectionCuts SectionCutFilled SectionCutFillColor]
        ro_orig = {}
        chaves_ro.each { |k| ro_orig[k] = ro[k] if Marcenaria.ro_tem?(ro, k) }
        branco = Sketchup::Color.new(255, 255, 255)
        cor_corte = Sketchup::Color.new(58, 55, 52)
        thumbs = {}

        begin
          if po
            po['ShowTransition'] = false
            po['TransitionTime'] = 0
          end
          # Mapeia cada cena para a proporção real da caixa na folha (evita corte lateral minúsculo!)
          vista_por_cena = {}
          plano['folhas'].each do |f|
            (f['vistas'] || []).each { |v| vista_por_cena[v['cena']] ||= v }
          end
          vista_por_cena[cena_capa] ||= { 'w' => plano['fw'] * 0.62, 'h' => plano['fh'] } if cena_capa
          tags_cot = [Marcenaria::TAG_COT_PLANTA, Marcenaria::TAG_COT_FRONTAL, Marcenaria::TAG_COT_CORTE, Marcenaria::TAG_COT_CORTE_B, Marcenaria::TAG_COT_INTERNA]
                       .map { |tn| m.layers[tn] }.compact
          moveis_por_nome = Marcenaria.buscar_moveis(m.entities).map { |e| [e.get_attribute(Marcenaria::DICT_MOVEL, 'nome').to_s, e] }.to_h

          existentes.each_with_index do |nome, idx|
            pg = m.pages[nome]
            next unless pg && pg.valid?
            m.pages.selected_page = pg
            # Oculta cotas 3D do SketchUp na prévia (o LayOut desenha as cotas vetoriais limpas)
            tags_cot.each { |t| t.visible = false if t.valid? }
            # Força fundo branco puro, sem eixos e sem linhas guias em cada cena antes de capturar
            Marcenaria.ro_set(ro, 'BackgroundColor', branco)
            Marcenaria.ro_set(ro, 'SkyColor', branco)
            Marcenaria.ro_set(ro, 'GroundColor', branco)
            Marcenaria.ro_set(ro, 'DrawGround', false)
            Marcenaria.ro_set(ro, 'DrawHorizon', false)
            Marcenaria.ro_set(ro, 'DisplaySky', false)
            Marcenaria.ro_set(ro, 'DisplayFog', false)
            Marcenaria.ro_set(ro, 'DisplaySketchAxes', false)
            Marcenaria.ro_set(ro, 'HideConstructionGeometry', true)
            Marcenaria.ro_set(ro, 'DisplaySectionPlanes', false)
            eh_corte = nome.end_with?(' - Corte lateral') || nome.end_with?(' - Corte BB')
            Marcenaria.ro_set(ro, 'DisplaySectionCuts', true)
            Marcenaria.ro_set(ro, 'SectionCutFilled', eh_corte)
            Marcenaria.ro_set(ro, 'SectionCutFillColor', cor_corte) if eh_corte

            # Aproxima o enquadramento para preencher bem a caixa da prévia
            vinfo = vista_por_cena[nome]
            bw = vinfo ? (vinfo['persp'] ? [vinfo['w'].to_f - CHAMADA - 3.0, 40.0].max : vinfo['w'].to_f) : 120.0
            bh = vinfo ? [vinfo['h'].to_f, 40.0].max : 90.0
            box_asp = bw / bh
            if box_asp >= 1.0
              w_px = 340
              h_px = [(w_px / box_asp).round, 130].max
            else
              h_px = 340
              w_px = [(h_px * box_asp).round, 120].max
            end

            begin
              # planta geral: a cena pode ter sido criada antes, no outro sentido; gira a câmera conforme o plano
              if vinfo && vinfo.key?('girada')
                cg = view.camera
                up = vinfo['girada'] ? X_AXIS.reverse : Y_AXIS
                view.camera = Sketchup::Camera.new(cg.eye, cg.target, up, false) unless cg.up.parallel?(up) && cg.up.samedirection?(up)
              end
              cam_z = view.camera
              cam_z = Sketchup::Camera.new(cam_z.eye, cam_z.target, cam_z.up, cam_z.perspective?).tap do |c|
                cam_z.perspective? ? (c.fov = cam_z.fov) : (c.height = cam_z.height)
              end
              # proporção livre: travar a proporção faz o SketchUp desenhar tarjas cinzas na imagem
              cam_z.aspect_ratio = 0.0 if cam_z.respond_to?(:aspect_ratio=)
              mv_cena = movel_da_cena(nome, moveis_por_nome)
              if !cam_z.perspective? && vinfo && vinfo['escala'].to_i > 0
                # mesma escala e mesmo centro da janela do LayOut: a prévia mostra o que vai sair na prancha
                cam_z.height = bh * vinfo['escala'].to_f / 25.4
              elsif cam_z.perspective? && mv_cena
                enquadrar_perspectiva(cam_z, cantos_mundo(mv_cena), box_asp) unless nome.end_with?(' - Perspectiva caderno')
              else
                view.camera = cam_z
                view.zoom_extents
                cam_z = view.camera
                cam_z.height = cam_z.height * 1.12 unless cam_z.perspective?
              end
              view.camera = cam_z
            rescue StandardError => e
              puts "[MAVIC Executivo] Enquadrar prévia: #{e.message}"
            end

            tmp = File.join(Sketchup.temp_dir, "mavic_thumb_#{idx}_#{Time.now.to_i}.jpg")
            ok = view.write_image(filename: tmp, width: w_px, height: h_px, antialias: false, compression: 0.78)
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
          elsif hid_orig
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
        if com_imgs != false
          moveis_pv = config['marcenaria'] ? moveis_alvo(config['alvo']) : []
          AutoCenas.pausar { limpar_cortes_alheios(moveis_pv) } unless moveis_pv.empty?
          ajustar_perspectivas(plano)
          plano['thumbs'] = capturar_miniaturas(plano)
        end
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
      # Confere nomes repetidos (as cenas de dois móveis com o mesmo nome colidiriam)
      def self.nomes_unicos?(moveis)
        nomes = moveis.map { |e| Marcenaria.dados_movel(e)['nome'] }
        repetidos = nomes.select { |n| nomes.count(n) > 1 }.uniq
        return true if repetidos.empty?
        UI.messagebox("Há móveis com o mesmo nome: #{repetidos.join(', ')}.\nRenomeie para gerar.")
        false
      end

      # Confere as cenas já existentes de cada móvel: se alguma esconde o móvel (tag, pasta de tags ou
      # grupo oculto), corrige a própria cena. Devolve os nomes das cenas corrigidas.
      def self.garantir_moveis_nas_cenas(moveis)
        m = model
        alvos = []
        moveis.each do |mv|
          next unless mv.valid?
          cam = Marcenaria.encontrar_caminho(m.entities, mv)
          next unless cam
          nome_mv = Marcenaria.dados_movel(mv)['nome']
          pgs = (Marcenaria::CENAS + ['Corte BB']).map { |c| m.pages["#{nome_mv} - #{c}"] }.compact.select(&:valid?)
          alvos << [cam, pgs] unless pgs.empty?
        end
        return [] if alvos.empty?

        corrigidas = []
        consertar = []
        m.start_operation('MAVIC - Conferir cenas', true)
        alvos.each do |cam, pgs|
          tags = Marcenaria.tags_necessarias([cam])
          pastas = tags.flat_map { |l| Marcenaria.pastas_da_tag(l) }.uniq
          pgs.each do |pg|
            mudou = false
            usa_tags = !pg.respond_to?(:use_hidden_layers?) || pg.use_hidden_layers?
            if usa_tags && pg.respond_to?(:set_visibility) && pg.respond_to?(:layers)
              (tags & pg.layers.to_a).each do |l|
                pg.set_visibility(l, true)
                mudou = true
              end
              if pg.respond_to?(:layer_folders)
                (pastas & pg.layer_folders.to_a).each do |f|
                  begin
                    pg.set_visibility(f, true)
                    mudou = true
                  rescue StandardError
                    nil
                  end
                end
              end
            end
            if pg.respond_to?(:hidden_entities)
              esc = pg.hidden_entities.to_a & cam
              unless esc.empty?
                consertar << [pg, esc]
                mudou = true
              end
            end
            corrigidas << pg.name if mudou
          end
        end

        # grupos ocultos guardados na cena: abre a cena, mostra o caminho e regrava só os ocultos dela
        unless consertar.empty?
          po = m.options['PageOptions']
          trans = po ? po['ShowTransition'] : nil
          po['ShowTransition'] = false if po
          pg_orig = m.pages.selected_page
          view = m.active_view
          c0 = view.camera
          cam_orig = Sketchup::Camera.new(c0.eye, c0.target, c0.up, c0.perspective?)
          c0.perspective? ? (cam_orig.fov = c0.fov) : (cam_orig.height = c0.height)
          estado = consertar.flat_map { |_, es| es }.uniq.map { |e| [e, e.hidden?] }
          flag = defined?(PAGE_USE_HIDDEN_OBJECTS) ? PAGE_USE_HIDDEN_OBJECTS : 16
          begin
            consertar.each do |pg, esc|
              m.pages.selected_page = pg
              esc.each { |e| e.hidden = false if e.valid? }
              pg.update(flag)
            end
          ensure
            if pg_orig && pg_orig.valid?
              m.pages.selected_page = pg_orig
            else
              estado.each { |e, h| e.hidden = h if e.valid? }
              view.camera = cam_orig
            end
            po['ShowTransition'] = trans if po && !trans.nil?
          end
        end
        m.commit_operation
        corrigidas.each { |n| puts "[MAVIC Executivo] Cena corrigida (escondia o móvel): #{n}" }
        corrigidas
      rescue StandardError => e
        m.abort_operation rescue nil
        puts "[MAVIC Executivo] Conferir cenas: #{e.message}"
        []
      end

      # Cenas já existentes do caderno que guardaram um corte do projeto (fora dos móveis) ativo:
      # abre cada uma, desliga esse corte e regrava só os cortes da cena. Devolve os nomes corrigidos.
      def self.limpar_cortes_alheios(moveis)
        m = model
        alvos = []
        todos = []
        moveis.each do |mv|
          next unless mv.valid?
          cam = Marcenaria.encontrar_caminho(m.entities, mv)
          next unless cam
          todos << cam
          nome_mv = Marcenaria.dados_movel(mv)['nome']
          pgs = (Marcenaria::CENAS + ['Corte BB']).map { |c| m.pages["#{nome_mv} - #{c}"] }.compact.select(&:valid?)
          ctx = Marcenaria.contextos_acima([cam])
          pgs.each { |pg| alvos << [pg, ctx] }
        end
        unless todos.empty?
          ctx_g = Marcenaria.contextos_acima(todos)
          m.pages.each { |pg| alvos << [pg, ctx_g] if pg.valid? && pg.name.end_with?(' - Planta geral') }
        end
        return [] if alvos.empty?

        po = m.options['PageOptions']
        trans = po ? po['ShowTransition'] : nil
        pg_orig = m.pages.selected_page
        view = m.active_view
        c0 = view.camera
        cam_orig = Sketchup::Camera.new(c0.eye, c0.target, c0.up, c0.perspective?)
        c0.perspective? ? (cam_orig.fov = c0.fov) : (cam_orig.height = c0.height)
        vivos = alvos.flat_map { |_, c| c }.uniq.map { |c| [c, c.active_section_plane] }
        flag = defined?(PAGE_USE_SECTION_PLANES) ? PAGE_USE_SECTION_PLANES : 64
        corrigidas = []
        m.start_operation('MAVIC - Tirar cortes do projeto das cenas', true)
        begin
          po['ShowTransition'] = false if po
          alvos.each do |pg, ctx|
            m.pages.selected_page = pg
            next if Marcenaria.desligar_cortes(ctx).empty?
            pg.update(flag)
            corrigidas << pg.name
          end
        ensure
          if pg_orig && pg_orig.valid?
            m.pages.selected_page = pg_orig
          else
            vivos.each { |c, sp| c.active_section_plane = sp }
            view.camera = cam_orig
          end
          po['ShowTransition'] = trans if po && !trans.nil?
        end
        m.commit_operation
        corrigidas.each { |n| puts "[MAVIC Executivo] Corte do projeto tirado da cena: #{n}" }
        corrigidas
      rescue StandardError => e
        m.abort_operation rescue nil
        puts "[MAVIC Executivo] Limpar cortes das cenas: #{e.message}"
        []
      end

      # Sai de qualquer grupo em edição e lembra a cena atual, para devolver o usuário a ela no fim
      def self.lembrar_cena
        m = model
        20.times { break unless m.active_path; m.close_active }
        pg = m.pages.selected_page
        c0 = m.active_view.camera
        cam = Sketchup::Camera.new(c0.eye, c0.target, c0.up, c0.perspective?)
        c0.perspective? ? (cam.fov = c0.fov) : (cam.height = c0.height)
        [pg, cam]
      end

      def self.voltar_cena(lembrada)
        return unless lembrada
        pg, cam = lembrada
        m = model
        po = m.options['PageOptions']
        trans = po ? po['ShowTransition'] : nil
        po['ShowTransition'] = false if po
        if pg && pg.valid?
          m.pages.selected_page = pg
        elsif cam
          m.active_view.camera = cam
        end
        po['ShowTransition'] = trans if po && !trans.nil?
      rescue StandardError => e
        puts "[MAVIC Executivo] Voltar cena: #{e.message}"
      end

      # Cria/atualiza todas as cenas do caderno: executivo de cada móvel (cenas, cotas e cortes AA/BB),
      # planta geral, plantas de pontos e acabamento das cenas para o LayOut.
      # forcar = true refaz todos os móveis; senão só os que faltam ou mudaram. Devolve os nomes refeitos.
      def self.preparar_cenas(cfg, moveis, forcar: false)
        m = model
        op_ativa = false
        refeitos = []
        if cfg['marcenaria']
          opts = Marcenaria.opcoes_geracao.merge('cenas' => true, 'silencioso' => true)
          moveis.each do |mv|
            next unless mv.valid?
            next unless forcar || Marcenaria.desatualizado?(mv)
            refeitos << Marcenaria.dados_movel(mv)['nome'] if Marcenaria.gerar(opts, mv)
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
            _fw, _fh, aw_g, ah_g = area(cfg)
            eg = ext_moveis(moveis)
            gira = girar_planta?(eg[0], eg[1], aw_g, ah_g - TT - TITULO)
            criar_planta_geral("#{amb} - Planta geral", moveis, caminhos, gira)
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

        # cenas antigas que escondem o móvel (criadas numa cena com a tag dele desligada) são corrigidas
        @cenas_corrigidas = cfg['marcenaria'] ? (garantir_moveis_nas_cenas(moveis) | limpar_cortes_alheios(moveis)) : []

        # Prepara as cenas para exportação limpa no LayOut:
        # 1) Oculta linhas guias (ConstructionGeometry) no estilo e em todas as cenas do caderno
        # 2) Desliga as cotas 3D do SketchUp nas cenas de marcenaria (o LayOut desenha cotas vetoriais nítidas)
        m.start_operation('MAVIC - Preparar cenas para LayOut', true)
        op_ativa = true
        Marcenaria.aplicar_fundo_branco(m)
        tags_cot = [Marcenaria::TAG_COT_PLANTA, Marcenaria::TAG_COT_FRONTAL, Marcenaria::TAG_COT_CORTE, Marcenaria::TAG_COT_CORTE_B, Marcenaria::TAG_COT_INTERNA]
                     .map { |tn| m.layers[tn] }.compact
        cor_corte = Sketchup::Color.new(58, 55, 52)
        sem_tag = m.layers[0]
        moveis.each do |mv|
          next unless mv.valid?
          # planos de corte antigos que ficaram numa tag: passam para "sem tag" (tag desligada = corte não aparece)
          mv.definition.entities.grep(Sketchup::SectionPlane).each do |sp|
            sp.layer = sem_tag if sem_tag && sp.layer != sem_tag && sp.get_attribute(Marcenaria::DICT_GER, 'tipo')
          end
          nome_mv = Marcenaria.dados_movel(mv)['nome']
          (Marcenaria::CENAS + ['Corte BB']).each do |c|
            pg = m.pages["#{nome_mv} - #{c}"]
            next unless pg && pg.valid?
            tags_cot.each { |t| pg.set_visibility(t, false) if pg.respond_to?(:set_visibility) }
            if pg.respond_to?(:rendering_options)
              Marcenaria.ro_set(pg.rendering_options, 'HideConstructionGeometry', true)
              Marcenaria.ro_set(pg.rendering_options, 'DisplaySectionPlanes', false)
              Marcenaria.ro_set(pg.rendering_options, 'DisplaySectionCuts', true)
              if c == 'Corte lateral' || c == 'Corte BB'
                Marcenaria.ro_set(pg.rendering_options, 'SectionCutFilled', true)
                Marcenaria.ro_set(pg.rendering_options, 'SectionCutFillColor', cor_corte)
              end
            end
          end
        end
        m.pages.each do |pg|
          next unless pg && pg.valid?
          if pg.respond_to?(:rendering_options)
            Marcenaria.ro_set(pg.rendering_options, 'HideConstructionGeometry', true)
            Marcenaria.ro_set(pg.rendering_options, 'DisplaySectionPlanes', false)
          end
        end
        m.commit_operation
        op_ativa = false
        refeitos
      rescue StandardError
        m.abort_operation if m && op_ativa
        raise
      end

      # Botão "Gerar tudo": todas as cenas e cortes de uma vez, sem abrir o LayOut
      def self.gerar_tudo(opts)
        salvar_config(opts) if opts.is_a?(Hash) && !opts.empty?
        cfg = config
        m = model
        moveis = cfg['marcenaria'] ? moveis_alvo(cfg['alvo']) : []
        return { 'ok' => false } unless nomes_unicos?(moveis)
        if moveis.empty? && !%w[eletrica hidraulica].any? { |c| cfg[c] && PontosCenas.planta(c) }
          UI.messagebox('Nada para gerar: defina móveis ou insira pontos elétricos/hidráulicos.')
          return { 'ok' => false }
        end
        antes = m.pages.size
        refeitos = []
        t0 = Time.now
        lembrada = lembrar_cena
        begin
          AutoCenas.pausar { refeitos = preparar_cenas(cfg, moveis, forcar: true) }
        ensure
          voltar_cena(lembrada)
        end
        mavic = defined?(Limpeza) ? (Limpeza.resumo['cenas'] rescue nil) : nil
        { 'ok' => true, 'moveis' => refeitos, 'cenas' => mavic || m.pages.size, 'novas' => [m.pages.size - antes, 0].max,
          'segundos' => (Time.now - t0).round(1), 'corrigidas' => @cenas_corrigidas || [] }
      rescue StandardError => e
        UI.messagebox("Erro ao gerar as cenas:\n#{e.message}")
        puts e.backtrace.first(6).join("\n")
        { 'ok' => false }
      end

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

        moveis = cfg['marcenaria'] ? moveis_alvo(cfg['alvo']) : []
        return unless nomes_unicos?(moveis)
        # funciona de qualquer cena: cada cena do caderno mostra o móvel por conta própria,
        # e no fim você volta para a cena em que estava
        lembrada = lembrar_cena
        @cenas_corrigidas = []
        begin
          AutoCenas.pausar { preparar_cenas(cfg, moveis) }
          plano = planejar(cfg, moveis)
          # a câmera da perspectiva se ajusta à caixa da prancha antes de salvar (o LayOut lê o .skp salvo)
          AutoCenas.pausar { ajustar_perspectivas(plano) }
        ensure
          voltar_cena(lembrada)
        end
        m.save

        folhas = plano['folhas']
        renders = (plano['renders'] || []).select { |r| r['existe'] }
        if folhas.empty? && renders.empty?
          UI.messagebox('Nada para colocar no caderno: defina móveis, insira pontos ou adicione renders.')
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
        total = plano['total'] || folhas.size
        extras = plano['extras'].to_i
        @primeira_pagina = true
        x0 = MARGEM + 4
        y0 = MARGEM + CABECALHO + 2
        moveis_cad = moveis
        chamadas_cache = {}
        cadeias_cache = {}
        caminhos_cache = {}

        if plano['capa']
          nova_pagina('Capa')
          desenhar_capa(plano, path, format('01/%02d', total))
        end
        renders.each_with_index do |r, i|
          num = (plano['capa'] ? 2 : 1) + i
          nova_pagina("Imagem #{format('%02d', i + 1)}")
          desenhar_folha_render(plano, r, i, cfg, format('%02d/%02d', num, total))
        end

        folhas.each_with_index do |f, idx|
          nova_pagina(f['titulo'].to_s.empty? ? "Folha #{extras + idx + 1}" : f['titulo'])
          retangulo(MARGEM, MARGEM, fw - 2 * MARGEM, fh - 2 * MARGEM, 0.7)
          cabecalho_folha(fw, f['nome_cab'] || ambiente, f)
          (f['secoes'] || []).each { |sc| texto_cor(sc['nome'], x0, y0 + sc['y'], 9, true, VERMELHO) }
          lista = f['lista'] || []
          if f['legenda_cat']
            desenhar_legenda_pontos(fw, fh, f['legenda_cat'])
          elsif !lista.empty? && !(f['secoes'] || []).empty?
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
                desenhar_chamadas(vp, chamadas_cache[mv], x, y, v['h'], mv)
              end
              yt = [y + v['h'] + 0.5, fh - MARGEM - RODAPE - 10.5].min
              titulo_vista(v['nome'], nil, vx, yt)
            else
              vp = viewport(path, v['cena'], x, y, v['w'], v['h'], v['escala'])
              limpar_caixas_cota
              y_extra = nil
              if !v['movel'].nil?
                mv = moveis_cad[v['movel'].to_i]
                if mv
                  if %w[frontal sem planta corte corte_b].include?(v['k'])
                    cadeias_cache[mv] ||= Marcenaria.calcular_cadeias_cotas(mv)
                    caminhos_cache[mv] ||= Marcenaria.encontrar_caminho(model.entities, mv)
                    desenhar_cotas_vista(vp, mv, v['k'], cadeias_cache[mv], caminhos_cache[mv])
                  end
                  if %w[planta frontal].include?(v['k'])
                    y_extra = desenhar_linhas_corte(vp, mv, v['k'], cadeias_cache[mv], caminhos_cache[mv], format('%02d', extras + idx + 1))
                  end
                  desenhar_rotulos_frentes(vp, rotulos_frentes(mv), v['escala']) if v['k'] == 'frontal'
                  desenhar_rotulos_frentes(vp, rotulos_frentes(mv, so_eletros: true), v['escala']) if v['k'] == 'sem'
                end
              elsif v['planta_geral']
                desenhar_ids_planta_geral(vp, moveis_cad, [x, y, x + v['w'], y + v['h']])
              elsif v['planta_pontos']
                desenhar_planta_pontos(vp, v['planta_pontos'])
              end
              yt_base = y + v['h'] + 0.5
              yt_base = [yt_base, y_extra + 1.5].max if y_extra
              yt = [yt_base, fh - MARGEM - RODAPE - 10.5].min
              titulo_vista(v['nome'], v['escala'], x, yt)
            end
          end
          rodape(fw, fh, ambiente, f, cfg, format('%02d/%02d', extras + idx + 1, total))
        end

        arq_seguro = ambiente.gsub(/[\\\/:*?"<>|]/, '-').strip
        arq_seguro = 'Ambiente' if arq_seguro.empty?
        destino = File.join(File.dirname(path), "#{arq_seguro} - Executivo.layout")
        @doc.save(destino)
        unless (@cenas_corrigidas || []).empty?
          lista = @cenas_corrigidas.first(8).map { |n| "• #{n}" }.join("\n")
          lista += "\n• e mais #{@cenas_corrigidas.size - 8}" if @cenas_corrigidas.size > 8
          UI.messagebox("Corrigi #{@cenas_corrigidas.size} cena(s) que escondiam o móvel (tag desligada, grupo oculto ou corte do projeto ativo):\n#{lista}")
        end
        if Sketchup.platform == :platform_win
          UI.openURL(destino)
        else
          require 'uri'
          UI.openURL('file://' + URI::DEFAULT_PARSER.escape(destino.tr('\\', '/')))
        end
      rescue StandardError => e
        UI.messagebox("Erro ao gerar o caderno:\n#{e.message}\n\nSe o arquivo .layout estiver aberto, feche-o e tente de novo.")
        puts e.backtrace.first(6).join("\n")
      end

      def self.nova_pagina(nome)
        if @primeira_pagina
          @pagina = @doc.pages.first
          @primeira_pagina = false
        else
          @pagina = @doc.pages.add(nome.to_s)
        end
        @pagina.name = nome.to_s unless nome.to_s.empty?
        @pagina
      end

      def self.caixa_texto_cor(str, x, y, w, h, tam, negrito, rgb)
        t = add(Layout::FormattedText.new(str.to_s, Geom::Bounds2d.new(x * MM, y * MM, w * MM, h * MM)))
        estilo(t) do |st|
          st.font_size = tam
          st.text_bold = negrito
          st.text_color = cor(rgb)
        end
        t
      end

      # Coloca a imagem na caixa sem distorcer. cobrir = preenche a caixa e recorta o excesso (máscara);
      # senão cabe inteira, centralizada. Devolve [x, y, w, h] da parte visível.
      def self.imagem_ajustada(arq, asp, x, y, w, h, cobrir = false)
        asp = asp.to_f > 0 ? asp.to_f : 1.5
        caixa = w / h
        if cobrir
          iw, ih = asp > caixa ? [h * asp, h] : [w, w / asp]
          begin
            img = Layout::Image.new(arq, Geom::Bounds2d.new((x - (iw - w) / 2.0) * MM, (y - (ih - h) / 2.0) * MM, iw * MM, ih * MM))
            img.clip_mask = Layout::Rectangle.new(Geom::Bounds2d.new(x * MM, y * MM, w * MM, h * MM))
            add(img)
            return [x, y, w, h]
          rescue StandardError => e
            puts "[MAVIC Executivo] Máscara da imagem: #{e.message}"
          end
        end
        iw, ih = asp > caixa ? [w, w / asp] : [h * asp, h]
        ix = x + (w - iw) / 2.0
        iy = y + (h - ih) / 2.0
        add(Layout::Image.new(arq, Geom::Bounds2d.new(ix * MM, iy * MM, iw * MM, ih * MM)))
        [ix, iy, iw, ih]
      end

      # ---------- capa ----------
      # Coluna da esquerda com logo, título, cliente/local/data e sumário; à direita a imagem de capa
      # (render escolhido ou perspectiva do 1º móvel).
      def self.desenhar_capa(plano, path, folha)
        c = plano['capa'] || {}
        fw = plano['fw']
        fh = plano['fh']
        k = fw / 420.0
        col = (fw * 0.36).round(1)
        lx = MARGEM + 8 * k
        lw = col - lx - 10 * k

        # imagem (lado direito)
        ix = col
        iy = MARGEM
        iw = fw - MARGEM - col
        ih = fh - 2 * MARGEM
        img = c['imagem'] || {}
        preencher = c['ajuste'] == 'preencher'
        retangulo_cheio(ix, iy, iw, ih, AREIA) if preencher
        if img['arquivo'] && File.exist?(img['arquivo'].to_s)
          # inteira: desenho/foto cabe todo, com respiro, em fundo branco (bom para croqui em papel branco)
          folga = preencher ? 0.0 : 8.0 * k
          imagem_ajustada(img['arquivo'], img['asp'], ix + folga, iy + folga, iw - 2 * folga, ih - 2 * folga, preencher)
        elsif img['cena']
          begin
            v = viewport(path, img['cena'], ix + 6 * k, iy + 6 * k, iw - 12 * k, ih - 12 * k, nil)
            v.render_mode = Layout::SketchUpModel::RASTER_RENDER if defined?(Layout::SketchUpModel::RASTER_RENDER)
            v.render if v.render_needed?
          rescue StandardError => e
            puts "[MAVIC Executivo] Imagem da capa: #{e.message}"
          end
        else
          marca = File.join(PASTA, 'icones', 'logo-mark.png')
          if File.exist?(marca)
            lado = 46 * k
            add(Layout::Image.new(marca, Geom::Bounds2d.new((ix + (iw - lado) / 2.0) * MM, (iy + (ih - lado * 1.07) / 2.0) * MM,
                                                            lado * MM, lado * 1.07 * MM))) rescue nil
          end
        end
        retangulo_cheio(col - 1.6 * k, iy, 1.6 * k, ih, BRONZE)

        # selo da prancha no canto da imagem
        sw = 34.0 * k
        sh = 14.0 * k
        retangulo_cheio(fw - MARGEM - sw, fh - MARGEM - sh, sw, sh, BRONZE)
        texto_cor('PRANCHA', fw - MARGEM - sw / 2.0, fh - MARGEM - sh + 2.6 * k, 5.2, true, BRANCO,
                  Layout::FormattedText::ANCHOR_TYPE_TOP_CENTER)
        texto_cor(folha.to_s, fw - MARGEM - sw / 2.0, fh - MARGEM - sh + 6.6 * k, 9.5, true, BRANCO,
                  Layout::FormattedText::ANCHOR_TYPE_TOP_CENTER)

        # logo
        logo = File.join(PASTA, 'icones', 'logo-horizontal.png')
        if File.exist?(logo)
          lgw = [58.0 * k, lw].min
          add(Layout::Image.new(logo, Geom::Bounds2d.new(lx * MM, (MARGEM + 6 * k) * MM, lgw * MM, (lgw * 120.0 / 396.0) * MM))) rescue nil
        else
          texto_cor('MAVIC', lx, MARGEM + 8 * k, 18, true, BRONZE2)
        end

        # título
        y = fh * 0.27
        texto_cor('CADERNO EXECUTIVO', lx, y, 8, true, BRONZE)
        titulo = c['titulo'].to_s.upcase
        tam_tit = titulo.length > 38 ? 17 : (titulo.length > 22 ? 20 : 24)
        caixa_texto_cor(titulo, lx, y + 5 * k, lw, 30 * k, tam_tit, true, PRETO)
        y += 37 * k
        disc = (c['disciplinas'] || []).join('  ·  ')
        unless disc.empty?
          texto_cor(disc, lx, y, 7, true, CINZA)
          y += 7 * k
        end
        retangulo_cheio(lx, y, 22 * k, 0.9, BRONZE)
        y += 6 * k

        [['CLIENTE', c['cliente']], ['LOCAL', c['local']], ['DATA', c['data']]].each do |rot, val|
          next if val.to_s.strip.empty?
          texto_cor(rot, lx, y, 5.4, true, BRONZE)
          caixa_texto_cor(val.to_s.upcase, lx, y + 3 * k, lw, 9 * k, 9.5, true, PRETO)
          y += 12.5 * k
        end

        # sumário
        itens = c['sumario'] || []
        unless itens.empty?
          ys = [y + 4 * k, fh * 0.58].max
          base = fh - MARGEM - 12 * k
          texto_cor('SUMÁRIO', lx, ys, 7.5, true, BRONZE)
          linha_cor(lx, ys + 4.4 * k, lx + lw, ys + 4.4 * k, [212, 200, 186], 0.3)
          y0 = ys + 6.5 * k
          passo = 4.8 * k
          por_coluna = [((base - y0) / passo).floor, 1].max
          colunas = itens.size > por_coluna ? 2 : 1
          passo = [(base - y0) / (itens.size.to_f / colunas).ceil, passo].min if colunas == 2
          tam = colunas == 2 ? 6.2 : 7.6
          cw = lw / colunas
          por_col = (itens.size.to_f / colunas).ceil
          itens.each_with_index do |(n, t), i2|
            cx = lx + (i2 / por_col) * cw
            cy = y0 + (i2 % por_col) * passo
            texto_cor(n.to_s, cx, cy, tam, true, BRONZE2)
            max_c = colunas == 2 ? 24 : 40
            tt = t.to_s.length > max_c ? t.to_s[0, max_c - 1] + '…' : t.to_s
            texto_cor(tt, cx + 7.5 * k, cy, tam, false, PRETO)
          end
        end

        texto_cor('MAVIC ARQUITETURA E ENGENHARIA', lx, fh - MARGEM - 5 * k, 5.4, true, CINZA)
      end

      # ---------- folha de render: uma imagem por folha, com cabeçalho e carimbo ----------
      def self.desenhar_folha_render(plano, r, i, cfg, folha)
        fw = plano['fw']
        fh = plano['fh']
        amb = plano['ambiente']
        f = { 'cabecalho' => 'IMAGENS ILUSTRATIVAS', 'escala_txt' => 'S/ ESC.', 'nome_cab' => amb,
              'nota' => 'IMAGEM MERAMENTE ILUSTRATIVA  ·  CORES E TEXTURAS PODEM VARIAR' }
        retangulo(MARGEM, MARGEM, fw - 2 * MARGEM, fh - 2 * MARGEM, 0.7)
        cabecalho_folha(fw, amb, f)
        x = MARGEM + 4
        y = MARGEM + CABECALHO + 3
        w = fw - 2 * MARGEM - 8
        h = fh - 2 * MARGEM - CABECALHO - RODAPE - 17
        bx, by, _bw, bh = imagem_ajustada(r['arquivo'], r['asp'], x, y, w, h, false)
        ty = by + bh + 2.5
        texto_cor("IMAGEM #{format('%02d', i + 1)}  ·  #{r['titulo'].to_s.upcase}", bx, ty, 8, true, PRETO)
        texto_cor('IMAGEM ILUSTRATIVA', bx, ty + 4, 5.5, true, BRONZE)
        rodape(fw, fh, amb, f, cfg, folha)
      end

      # Faixa de cima: nota limpa à esquerda e caixa elegante do ambiente à direita (identidade MAVIC)
      def self.cabecalho_folha(fw, ambiente, f)
        x = MARGEM + 4
        bw = 118.0
        bx = fw - MARGEM - bw
        bh = CABECALHO - 2.0
        texto_cor(f['nota'] || 'CONFERIR TODAS AS MEDIDAS NO LOCAL  ·  MEDIDAS EM METROS', x, MARGEM + bh / 2.0, 6.8, true, PRETO,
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
          [:campo,  0.27, 'CLIENTE', cfg['cliente'].to_s.empty? ? '-' : cfg['cliente'].to_s],
          [:campo,  0.32, f['movel_nome'] ? 'MÓVEL' : 'AMBIENTE', (f['movel_nome'] || f['nome_cab'] || ambiente).to_s.upcase],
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
