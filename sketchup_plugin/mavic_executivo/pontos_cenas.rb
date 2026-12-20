# encoding: UTF-8
require 'json'

module MAVIC
  module Executivo
    # Cenas de pontos: planta de pontos (corte horizontal) e vistas de cada parede.
    module PontosCenas
      NOMES = { 'eletrica' => 'Elétrica', 'hidraulica' => 'Hidráulica' }.freeze

      def self.model
        Sketchup.active_model
      end

      def self.horizontal(v)
        w = Geom::Vector3d.new(v.x, v.y, 0)
        w.length > 0 ? w.normalize : w
      end

      def self.escalar(v, k)
        Geom::Vector3d.new(v.x * k, v.y * k, v.z * k)
      end

      def self.pontos(cat)
        Pontos.coletar.map do |g, tr|
          d = JSON.parse(g.get_attribute(Pontos::DICT, 'dados')) rescue nil
          next unless d && d['cat'] == cat
          ex = horizontal(tr.xaxis)
          n = horizontal(tr.zaxis)
          ex = (Z_AXIS * n).normalize if ex.length.zero? && !n.length.zero?
          { 'g' => g, 'o' => tr.origin, 'n' => n, 'ex' => ex, 'd' => d }
        end.compact
      end

      def self.hmax(ps)
        ps.flat_map { |p| p['d']['itens'].map { |it| it['h'].to_f } }.max || 0.0
      end

      # Extensão da planta (em polegadas): usa o imóvel/ambiente inteiro quando definido
      def self.planta(cat, permitir_vazio: false)
        ps = pontos(cat)
        return nil if ps.empty? && !permitir_vazio

        bb_im = Pontos.limites_imovel
        cfg_im = Pontos.imovel_cfg
        corte_h = cfg_im['corte'].to_f
        corte_h = 1.45 if corte_h <= 0.2

        bb = Geom::BoundingBox.new
        if bb_im
          8.times { |i| bb.add(bb_im.corner(i)) }
          ps.each { |p| bb.add(p['o']) }
          folga = 0.55.m.to_f
          zf = bb_im.min.z.to_f
        else
          return nil if ps.empty?
          ps.each { |p| bb.add(p['o']) }
          folga = 1.5.m.to_f
          zf = ps.map { |p| p['o'].z.to_f }.min
        end
        {
          'centro' => bb.center,
          'larg' => bb.width.to_f + 2 * folga,
          'prof' => bb.height.to_f + 2 * folga,
          'zf' => zf,
          'corte' => corte_h,
          'hmax' => hmax(ps),
          'qtd' => ps.size,
          'imovel' => !bb_im.nil?
        }
      end

      # Agrupa os pontos por parede (mesma direção e mesmo plano, com tolerância)
      def self.paredes(cat)
        grupos = []
        pontos(cat).each do |p|
          n = p['n']
          next if n.length.zero?
          dist = p['o'].x.to_f * n.x + p['o'].y.to_f * n.y
          alvo = grupos.find do |g|
            gn = g['n']
            (gn % n) > 0.98 && (g['dist'] - dist).abs <= 2.0
          end
          if alvo
            alvo['ps'] << p
          else
            grupos << { 'n' => n, 'dist' => dist, 'ps' => [p] }
          end
        end
        lista = grupos.map do |g|
          ps = g['ps']
          n = ps[0]['n']
          ex = Z_AXIS * n
          ex.normalize!
          base = ps[0]['o']
          proj = ps.flat_map do |p|
            s0 = (p['o'] - base) % ex
            p['d']['itens'].map { |it| s0 + it['dx'].to_f.m.to_f }
          end
          folga = 0.9.m.to_f
          smin = proj.min - folga
          smax = proj.max + folga
          zf = ps.map { |p| p['o'].z.to_f }.min
          alt = [2.6, hmax(ps) + 0.5].max.m.to_f
          c = base + escalar(ex, (smin + smax) / 2.0)
          centro = Geom::Point3d.new(c.x, c.y, zf + alt / 2.0)
          { 'n' => n, 'ex' => ex, 'centro' => centro, 'larg' => smax - smin, 'alt' => alt, 'pontos' => ps }
        end
        lista.sort_by! { |w| [Math.atan2(w['n'].y, w['n'].x).round(2), w['centro'].x.to_f] }
        lista.each_with_index { |w, i| w['nome'] = "Parede #{i + 1}" }
        lista
      end

      def self.nome_cena(cat, sufixo)
        "#{NOMES[cat]} - #{sufixo}"
      end

      def self.limpar(cat)
        m = model
        nomes = JSON.parse(m.get_attribute(Marcenaria::DICT_CFG, "cenas_#{cat}") || '[]') rescue []
        nomes.each do |n|
          pg = m.pages[n]
          m.pages.erase(pg) if pg
        end
        m.entities.to_a.each do |e|
          next unless e.valid? && e.is_a?(Sketchup::SectionPlane)
          e.erase! if e.get_attribute(Marcenaria::DICT_GER, 'tipo') == "Pontos #{cat}"
        end
      end

      def self.corte(ponto, normal, cat)
        sp = model.entities.add_section_plane([ponto, normal])
        sp.set_attribute(Marcenaria::DICT_GER, 'tipo', "Pontos #{cat}")
        sp.name = "MAVIC #{NOMES[cat]}" if sp.respond_to?(:name=)
        sp
      end

      # Cria as cenas de uma disciplina. Retorna os nomes das cenas.
      def self.criar(cat, com_vistas, inverter)
        m = model
        limpar(cat)
        pl = planta(cat)
        return [] unless pl

        Marcenaria.aplicar_fundo_branco(m) if Marcenaria.respond_to?(:aplicar_fundo_branco)
        view = m.active_view
        c0 = view.camera
        cam_orig = Sketchup::Camera.new(c0.eye, c0.target, c0.up, c0.perspective?)
        c0.perspective? ? (cam_orig.fov = c0.fov) : (cam_orig.height = c0.height)
        tags = [Pontos::TAG_ELET, Pontos::TAG_HID, Pontos::TAG_ETQ, Marcenaria::TAG_FRENTES, Marcenaria::TAG_IGNORAR] + Marcenaria::TAGS_GERADAS
        vis = tags.map { |n| [n, Marcenaria.tag(n).visible?] }.to_h
        ro = m.rendering_options
        mostra_cortes = ro['DisplaySectionPlanes']
        fill_orig = Marcenaria.ro_tem?(ro, 'SectionCutFilled') ? ro['SectionCutFilled'] : nil
        fill_cor_orig = Marcenaria.ro_tem?(ro, 'SectionCutFillColor') ? ro['SectionCutFillColor'] : nil
        ocultos_imovel = []
        ocultos = []
        revelados = nil
        nomes = []

        begin
          # Isola o imóvel/ambiente selecionado (mantendo também os pontos desta disciplina)
          cams_im = Pontos.caminhos_imovel
          if !cams_im.empty?
            cams_pts = pontos(cat).map { |p| Marcenaria.encontrar_caminho(m.entities, p['g']) }.compact
            ocultos_imovel = Marcenaria.ocultar_exceto(cams_im + cams_pts)
            revelados = Marcenaria.revelar(cams_im + cams_pts)
          end

          # Na planta baixa, oculta caixas 3D e textos 3D dos pontos pois o LayOut desenha os símbolos vetoriais limpos
          Marcenaria.tag(Pontos::TAG_ELET).visible = false
          Marcenaria.tag(Pontos::TAG_HID).visible = false
          Marcenaria.tag(Pontos::TAG_ETQ).visible = false
          Marcenaria.tag(Marcenaria::TAG_FRENTES).visible = true
          Marcenaria.tag(Marcenaria::TAG_IGNORAR).visible = true
          Marcenaria::TAGS_GERADAS.each { |n| Marcenaria.tag(n).visible = false }
          ro['DisplaySectionPlanes'] = false
          Marcenaria.ro_set(ro, 'HideConstructionGeometry', true)
          Marcenaria.ro_set(ro, 'SectionCutFilled', true)
          Marcenaria.ro_set(ro, 'SectionCutFillColor', Sketchup::Color.new(72, 70, 68))
          asp = view.vpwidth.to_f / [view.vpheight, 1].max

          # Planta de pontos: corte horizontal arquitetônico (padrão 1,45 m acima do piso do imóvel)
          c = pl['centro']
          zc = pl['zf'] + pl['corte'].to_f.m.to_f
          sp = corte(Geom::Point3d.new(c.x, c.y, zc), inverter ? Z_AXIS : Z_AXIS.reverse, cat)
          sp.activate
          cam = Sketchup::Camera.new(Geom::Point3d.new(c.x, c.y, zc + 50.m.to_f), Geom::Point3d.new(c.x, c.y, pl['zf']), Y_AXIS)
          cam.perspective = false
          cam.height = [pl['prof'], pl['larg'] / asp].max * 1.08
          view.camera = cam
          n = nome_cena(cat, 'Planta de pontos')
          pg_pl = m.pages.add(n)
          if pg_pl && pg_pl.respond_to?(:rendering_options)
            Marcenaria.ro_set(pg_pl.rendering_options, 'HideConstructionGeometry', true)
          end
          nomes << n

          # Vistas das paredes (aqui mantém os símbolos 3D visíveis para ver as alturas na parede)
          if com_vistas
            Marcenaria.tag(Pontos::TAG_ELET).visible = (cat == 'eletrica')
            Marcenaria.tag(Pontos::TAG_HID).visible = (cat == 'hidraulica')
            Marcenaria.tag(Pontos::TAG_ETQ).visible = true
            Marcenaria.buscar_moveis(m.entities).each do |mv|
              next if mv.hidden?
              mv.hidden = true
              ocultos << mv
            end
            paredes(cat).each do |w|
              nrm = w['n']
              spw = corte(w['centro'] + escalar(nrm, 0.15.m.to_f), inverter ? nrm : nrm.reverse, cat)
              spw.activate
              cam = Sketchup::Camera.new(w['centro'] + escalar(nrm, 30.m.to_f), w['centro'], Z_AXIS)
              cam.perspective = false
              cam.height = [w['alt'], w['larg'] / asp].max * 1.1
              view.camera = cam
              n = nome_cena(cat, w['nome'])
              m.pages.add(n)
              nomes << n
            end
          end
        ensure
          ocultos.each { |e| e.hidden = false if e.valid? }
          ocultos_imovel.each { |e| e.hidden = false if e.valid? }
          Marcenaria.restaurar_revelados(revelados)
          m.entities.active_section_plane = nil
          ro['DisplaySectionPlanes'] = mostra_cortes
          ro['SectionCutFilled'] = fill_orig unless fill_orig.nil?
          ro['SectionCutFillColor'] = fill_cor_orig unless fill_cor_orig.nil?
          vis.each { |k, v| Marcenaria.tag(k).visible = v }
          view.camera = cam_orig
        end
        m.set_attribute(Marcenaria::DICT_CFG, "cenas_#{cat}", JSON.generate(nomes))
        nomes
      end

      # Resumo para o carimbo: "TUG H=0,30m - 4 un"
      def self.resumo(cat)
        cont = Hash.new(0)
        pontos(cat).each do |p|
          p['d']['itens'].each do |it|
            t = Biblioteca::TIPOS[it['tipo']] || {}
            sig = [t['sigla'], it['obs']].compact.reject { |s| s.to_s.empty? }.join(' ')
            cont[[sig, it['h'].to_f.round(2)]] += 1
          end
        end
        cont.sort_by { |(s, h), _| [s, h] }.map { |(s, h), q| "#{s} H=#{Biblioteca.fmt(h)}m - #{q} un" }
      end
    end
  end
end
