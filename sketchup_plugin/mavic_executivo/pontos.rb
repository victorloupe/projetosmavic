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
      def self.inserir(preset, origem, eixo_x, normal)
        m = model
        m.start_operation('MAVIC - Inserir ponto', true)
        cima = normal * eixo_x
        tr_mundo = Geom::Transformation.axes(origem, eixo_x, cima, normal)
        tr_local = m.edit_transform.inverse * tr_mundo

        dados = limpar(preset)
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
      def self.coletar(ents = model.entities, tr = Geom::Transformation.new, saida = [], nivel = 0)
        return saida if nivel > 8
        ents.each do |e|
          next unless e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
          tr_e = tr * e.transformation
          if e.is_a?(Sketchup::Group) && e.get_attribute(DICT, 'dados')
            saida << [e, tr_e]
          else
            coletar(e.definition.entities, tr_e, saida, nivel + 1)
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
