# encoding: UTF-8
require 'json'

module MAVIC
  module Executivo
    module Pontos
      DICT     = 'mavic_ponto'.freeze
      DICT_CFG = 'mavic_executivo'.freeze
      TAG_ELET = 'MAVIC - Pontos elétricos'.freeze
      TAG_HID  = 'MAVIC - Pontos hidráulicos'.freeze
      TAG_ETQ  = 'MAVIC - Etiquetas de pontos'.freeze
      POL_M    = 0.0254

      CONFIG_PADRAO = { 'ref' => 'parede', 'piso' => 0.0, 'afast' => 40 }.freeze

      def self.model
        Sketchup.active_model
      end

      # ---------- configuração por arquivo .skp ----------
      def self.config
        txt = model.get_attribute(DICT_CFG, 'config')
        cfg = txt ? JSON.parse(txt) : {}
        CONFIG_PADRAO.merge(cfg)
      rescue StandardError
        CONFIG_PADRAO.dup
      end

      def self.salvar_config(cfg)
        model.set_attribute(DICT_CFG, 'config', JSON.generate(CONFIG_PADRAO.merge(cfg)))
      end

      # ---------- imóvel / ambiente selecionado para plantas de pontos ----------
      def self.imovel_cfg
        txt = model.get_attribute(DICT_CFG, 'imovel')
        h = txt ? JSON.parse(txt) : {}
        { 'pids' => [], 'nome' => '', 'corte' => 1.45 }.merge(h)
      rescue StandardError
        { 'pids' => [], 'nome' => '', 'corte' => 1.45 }
      end

      def self.salvar_imovel_cfg(h)
        atual = imovel_cfg.merge(h)
        model.set_attribute(DICT_CFG, 'imovel', JSON.generate(atual))
        @imovel_bb_cache = nil
        atual
      end

      def self.entidades_imovel
        pids = imovel_cfg['pids'] || []
        pids.map { |pid| por_pid(pid) }.compact.select { |e| e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance) }
      end

      def self.caminhos_imovel
        entidades_imovel.map { |e| Marcenaria.encontrar_caminho(model.entities, e) }.compact
      end

      def self.limites_imovel(forcar: false)
        m = model
        pids = imovel_cfg['pids'] || []
        return nil if pids.empty?
        chave = [m.guid, pids]
        if !forcar && @imovel_bb_cache && @imovel_bb_cache[0] == chave
          return @imovel_bb_cache[1]
        end
        caminhos = caminhos_imovel
        if caminhos.empty?
          @imovel_bb_cache = [chave, nil]
          return nil
        end
        bb = Geom::BoundingBox.new
        caminhos.each do |cam|
          w = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
          db = cam.last.definition.bounds
          8.times { |i| bb.add(db.corner(i).transform(w)) }
        end
        res = bb.empty? ? nil : bb
        @imovel_bb_cache = [chave, res]
        res
      end

      def self.definir_imovel(opts = {})
        m = model
        if opts['usar_tudo']
          salvar_imovel_cfg('pids' => [], 'nome' => opts['nome'].to_s.strip, 'corte' => [(opts['corte'] || 1.45).to_f, 0.3].max.round(2))
          return info_imovel
        end
        sel = m.selection.to_a.select { |e| e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance) }
        # Evita selecionar um ponto MAVIC como se fosse o imóvel
        sel.reject! { |e| e.is_a?(Sketchup::Group) && e.get_attribute(DICT, 'dados') }
        if sel.empty?
          if opts['somente_config'] && !entidades_imovel.empty?
            salvar_imovel_cfg(
              'nome' => opts['nome'].to_s.strip,
              'corte' => [(opts['corte'] || imovel_cfg['corte'] || 1.45).to_f, 0.3].max.round(2)
            )
            return info_imovel
          end
          UI.messagebox('Selecione no SketchUp o grupo ou componente do imóvel / ambiente (ex.: apartamento, pavimento ou cômodo) antes de clicar em Definir.')
          return info_imovel
        end
        nome = opts['nome'].to_s.strip
        if nome.empty?
          primeiro = sel.first
          nome = primeiro.name.to_s.strip
          nome = primeiro.definition.name.to_s.strip if nome.empty? && primeiro.respond_to?(:definition)
          nome = 'Imóvel' if nome.empty? || nome =~ /\AGroup#\d+\z/i
        end
        corte_h = (opts['corte'] || imovel_cfg['corte'] || 1.45).to_f
        corte_h = 1.45 if corte_h <= 0.2
        salvar_imovel_cfg('pids' => sel.map(&:persistent_id), 'nome' => nome, 'corte' => corte_h.round(2))
        info_imovel
      end

      def self.localizar_imovel
        ents = entidades_imovel
        return if ents.empty?
        m = model
        m.selection.clear
        ents.each { |e| m.selection.add(e) }
        m.active_view.zoom(ents)
      end

      def self.corte_trabalho_ativo?
        sp = model.entities.active_section_plane
        sp && sp.valid? && sp.get_attribute(Marcenaria::DICT_GER, 'tipo') == 'Corte trabalho'
      rescue StandardError
        false
      end

      def self.alternar_corte_trabalho
        m = model
        m.start_operation('MAVIC - Corte de planta', true)
        estava = corte_trabalho_ativo?
        m.entities.to_a.each do |e|
          next unless e.valid? && e.is_a?(Sketchup::SectionPlane)
          e.erase! if e.get_attribute(Marcenaria::DICT_GER, 'tipo') == 'Corte trabalho'
        end
        unless estava
          bb = limites_imovel || m.bounds
          if bb && !bb.empty?
            cfg = imovel_cfg
            zc = bb.min.z.to_f + (cfg['corte'].to_f > 0.2 ? cfg['corte'].to_f : 1.45).m.to_f
            c = bb.center
            sp = m.entities.add_section_plane([Geom::Point3d.new(c.x, c.y, zc), Z_AXIS.reverse])
            sp.set_attribute(Marcenaria::DICT_GER, 'tipo', 'Corte trabalho')
            sp.name = 'MAVIC Corte planta' if sp.respond_to?(:name=)
            sp.activate
            m.rendering_options['DisplaySectionPlanes'] = false
          end
        end
        m.commit_operation
        !estava
      rescue StandardError
        m.abort_operation
        false
      end

      def self.info_imovel
        cfg = imovel_cfg
        ents = entidades_imovel
        bb = limites_imovel
        sel = model.selection.to_a.select do |e|
          (e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)) &&
            !(e.is_a?(Sketchup::Group) && e.get_attribute(DICT, 'dados'))
        end
        sel_nome = ''
        if sel.any?
          p0 = sel.first
          sel_nome = p0.name.to_s.strip
          sel_nome = p0.definition.name.to_s.strip if sel_nome.empty? && p0.respond_to?(:definition)
          sel_nome = 'Grupo selecionado' if sel_nome.empty?
        end
        {
          'definido' => !ents.empty?,
          'nome' => cfg['nome'].to_s,
          'qtd' => ents.size,
          'corte' => (cfg['corte'] || 1.45).to_f.round(2),
          'larg' => bb ? (bb.width.to_f * POL_M).round(2) : 0.0,
          'prof' => bb ? (bb.height.to_f * POL_M).round(2) : 0.0,
          'alt' => bb ? (bb.depth.to_f * POL_M).round(2) : 0.0,
          'zf' => bb ? (bb.min.z.to_f * POL_M).round(2) : 0.0,
          'corte_ativo' => corte_trabalho_ativo?,
          'sel_valida' => !sel.empty?,
          'sel_qtd' => sel.size,
          'sel_nome' => sel_nome
        }
      rescue StandardError
        { 'definido' => false, 'nome' => '', 'qtd' => 0, 'corte' => 1.45, 'sel_valida' => false, 'sel_qtd' => 0, 'sel_nome' => '' }
      end

      # ---------- tags e materiais ----------
      def self.tag(nome)
        model.layers[nome] || model.layers.add(nome)
      end

      def self.tag_categoria(cat)
        tag(cat == 'eletrica' ? TAG_ELET : TAG_HID)
      end

      def self.material(tipo)
        t = Biblioteca::TIPOS[tipo]
        nome = "MAVIC #{t['sigla']}"
        mat = model.materials[nome]
        unless mat
          mat = model.materials.add(nome)
          mat.color = Sketchup::Color.new(*t['cor'])
        end
        mat
      end

      # ---------- símbolos (definições reaproveitadas) ----------
      def self.definicao(tipo)
        t = Biblioteca::TIPOS[tipo] || Biblioteca::TIPOS['tug']
        nome = "MAVIC Ponto #{t['sigla']}"
        d = model.definitions[nome]
        return d if d && d.valid? && d.entities.size > 0

        d ||= model.definitions.add(nome)
        ents = d.entities
        face =
          case t['forma']
          when 'placa'          then retangulo(ents, 6.cm, 10.cm)
          when 'placa_pequena'  then retangulo(ents, 5.cm, 8.cm)
          when 'quadrado'       then retangulo(ents, 6.cm, 6.cm)
          when 'circulo_grande' then circulo(ents, 4.5.cm)
          else circulo(ents, 3.cm)
          end
        face.reverse! if face.normal.z < 0
        face.pushpull(1.5.cm)
        mat = material(tipo)
        ents.grep(Sketchup::Face).each do |f|
          f.material = mat
          f.back_material = mat
        end
        d
      end

      def self.retangulo(ents, w, h)
        ents.add_face([-w / 2, -h / 2, 0], [w / 2, -h / 2, 0], [w / 2, h / 2, 0], [-w / 2, h / 2, 0])
      end

      def self.circulo(ents, r)
        ents.add_face(ents.add_circle(ORIGIN, Z_AXIS, r, 24))
      end

      # ---------- inserir / montar / atualizar ----------
      # origem: ponto no piso, na face da parede (coordenadas do mundo)
      # eixo_x: horizontal ao longo da parede; normal: saindo da parede
      def self.inserir(preset, origem, eixo_x, normal, parede_s0 = nil, parede_s1 = nil)
        m = model
        m.start_operation('MAVIC - Inserir ponto', true)
        cima = normal * eixo_x
        tr_mundo = Geom::Transformation.axes(origem, eixo_x, cima, normal)
        tr_local = m.edit_transform.inverse * tr_mundo

        dados = limpar(preset)
        if !parede_s0.nil? && !parede_s1.nil? && (parede_s1 - parede_s0) >= 0.25
          dados['p_s0'] = parede_s0.to_f.round(3)
          dados['p_s1'] = parede_s1.to_f.round(3)
        end
        g = m.active_entities.add_group
        montar(g, dados)
        g.transformation = tr_local
        g.name = dados['nome'].to_s
        g.set_attribute(DICT, 'dados', JSON.generate(dados))
        g.set_attribute(DICT, 'cat', dados['cat'])
        g.layer = tag_categoria(dados['cat'])
        m.commit_operation
        g
      rescue StandardError => e
        m.abort_operation
        UI.messagebox("Não foi possível inserir o ponto:\n#{e.message}")
        nil
      end

      def self.limpar(preset)
        {
          'id'     => preset['id'].to_s,
          'cat'    => preset['cat'].to_s,
          'nome'   => preset['nome'].to_s,
          'rotulo' => (preset['rotulo'] || preset['nome']).to_s,
          'itens'  => (preset['itens'] || []).map do |it|
            h = { 'tipo' => it['tipo'].to_s, 'h' => it['h'].to_f.round(3), 'dx' => it['dx'].to_f.round(3) }
            h['obs'] = it['obs'].to_s unless it['obs'].to_s.empty?
            h
          end
        }
      end

      def self.montar(grupo, dados)
        ents = grupo.entities
        ents.clear!
        itens = dados['itens']
        itens.each do |it|
          tr = Geom::Transformation.new(Geom::Point3d.new(it['dx'].to_f.m, it['h'].to_f.m, 1.mm))
          ents.add_instance(definicao(it['tipo']), tr)
        end
        hmax = itens.map { |it| it['h'].to_f }.max || 0.0
        dxm  = itens.empty? ? 0.0 : itens.map { |it| it['dx'].to_f }.sum / itens.size
        afast = config['afast'].to_f.cm
        txt = ents.add_text(Biblioteca.texto_etiqueta(dados),
                            Geom::Point3d.new(dxm.m, hmax.m + 6.cm, 1.5.cm),
                            Geom::Vector3d.new(0, 15.cm, afast))
        txt.layer = tag(TAG_ETQ)
        grupo
      end

      def self.atualizar(grupo, itens_novos)
        dados = JSON.parse(grupo.get_attribute(DICT, 'dados'))
        itens_novos.each_with_index do |n, i|
          next unless dados['itens'][i]
          dados['itens'][i]['h'] = n['h'].to_f.round(3) if n.key?('h')
          dados['itens'][i]['dx'] = n['dx'].to_f.round(3) if n.key?('dx')
        end
        model.start_operation('MAVIC - Alterar altura', true)
        montar(grupo, dados)
        grupo.set_attribute(DICT, 'dados', JSON.generate(dados))
        model.commit_operation
      end

      # ---------- leitura dos pontos do modelo ----------
      def self.coletar(ents = model.entities, tr = Geom::Transformation.new, saida = [], nivel = 0, sem_ponto = nil)
        # Atalho instantâneo: se nenhuma tag de pontos MAVIC existe no arquivo, retorna [] em 0ms!
        if nivel.zero? && saida.empty? && model && ents.equal?(model.entities)
          return saida unless model.layers[TAG_ELET] || model.layers[TAG_HID]
        end
        return saida if nivel > 8
        sem_ponto ||= {}
        ents.each do |e|
          next unless e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
          tr_e = tr * e.transformation
          if e.is_a?(Sketchup::Group) && e.get_attribute(DICT, 'dados')
            saida << [e, tr_e]
          else
            d = e.definition
            next if d.nil? || sem_ponto[d.object_id]
            antes = saida.size
            coletar(d.entities, tr_e, saida, nivel + 1, sem_ponto)
            sem_ponto[d.object_id] = true if saida.size == antes
          end
        end
        saida
      end

      def self.lista
        coletar.map do |g, tr|
          dados = JSON.parse(g.get_attribute(DICT, 'dados')) rescue nil
          next unless dados
          o = tr.origin
          dados.merge('pid' => g.persistent_id,
                      'x' => (o.x.to_f * POL_M).round(2),
                      'y' => (o.y.to_f * POL_M).round(2))
        end.compact
      end

      def self.por_pid(pid)
        e = model.find_entity_by_persistent_id(pid.to_i)
        e && e.valid? ? e : nil
      end

      def self.excluir(pid)
        e = por_pid(pid)
        return unless e
        model.start_operation('MAVIC - Excluir ponto', true)
        e.erase!
        model.commit_operation
      end

      def self.localizar(pid)
        e = por_pid(pid)
        return unless e
        model.selection.clear
        model.selection.add(e)
        model.active_view.zoom(e)
      end

      def self.alternar_tag(nome, visivel)
        t = model.layers[nome]
        t.visible = visivel if t
      end

      # ---------- exportação ----------
      def self.exportar_csv
        pts = lista
        if pts.empty?
          UI.messagebox('Nenhum ponto MAVIC neste modelo.')
          return
        end
        dir_base = model.path.to_s.empty? ? Dir.home : File.dirname(model.path.to_s)
        nome_arq = "Pontos - #{File.basename(model.path.to_s, '.skp')}.csv".sub('Pontos - .csv', 'Pontos.csv')
        caminho = UI.savepanel('Exportar lista de pontos', dir_base, nome_arq)
        return unless caminho
        caminho += '.csv' unless caminho.downcase.end_with?('.csv')

        linhas = [%w[Categoria Ponto Item Tipo Altura_m X_m Y_m].join(';')]
        pts.sort_by { |p| [p['cat'], p['nome']] }.each do |p|
          cat = p['cat'] == 'eletrica' ? 'Elétrica' : 'Hidráulica'
          p['itens'].each do |it|
            t = Biblioteca::TIPOS[it['tipo']] || {}
            item = [t['sigla'], it['obs']].compact.reject { |s| s.to_s.empty? }.join(' ')
            linhas << [cat, p['nome'], item, t['nome'], Biblioteca.fmt(it['h']),
                       Biblioteca.fmt(p['x']), Biblioteca.fmt(p['y'])].join(';')
          end
        end
        File.open(caminho, 'w:UTF-8') { |f| f.write("﻿" + linhas.join("\r\n")) }
        UI.messagebox("Lista exportada:\n#{caminho}")
      end
    end
  end
end
