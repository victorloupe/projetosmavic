# encoding: UTF-8
require 'json'

module MAVIC
  module Executivo
    # Limpeza segura do que o MAVIC Executivo criou no arquivo .skp
    # (inclusive itens e cenas órfãs de versões anteriores).
    module Limpeza
      NOMES_GERADOS = [
        'MAVIC Simbologia',
        'MAVIC Cotas frontal',
        'MAVIC Cotas frontal interna',
        'MAVIC Cotas planta',
        'MAVIC Cotas corte',
        'MAVIC Legendas',
        'MAVIC Identificação'
      ].freeze

      SUFIXOS_CENAS = [
        ' - Planta',
        ' - Vista frontal',
        ' - Frontal sem portas',
        ' - Corte lateral',
        ' - Perspectiva',
        ' - Perspectiva caderno',
        ' - Planta geral'
      ].freeze

      PREFIXOS_CENAS = [
        'Elétrica - Planta de pontos',
        'Elétrica - Parede ',
        'Hidráulica - Planta de pontos',
        'Hidráulica - Parede '
      ].freeze

      TODAS_TAGS = (
        [Pontos::TAG_ELET, Pontos::TAG_HID, Pontos::TAG_ETQ, Marcenaria::TAG_FRENTES, Marcenaria::TAG_IGNORAR] +
        Marcenaria::TAGS_GERADAS
      ).freeze

      def self.model
        Sketchup.active_model
      end

      def self.inst?(e)
        e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
      end

      def self.gerado_mavic?(e)
        return false unless e && e.valid?
        return true if e.get_attribute(Marcenaria::DICT_GER, 'tipo')
        if e.is_a?(Sketchup::Group)
          return true if NOMES_GERADOS.include?(e.name.to_s)
          return true if e.layer && Marcenaria::TAGS_GERADAS.include?(e.layer.name)
        elsif e.is_a?(Sketchup::SectionPlane)
          nm = e.respond_to?(:name) ? e.name.to_s : ''
          return true if nm.start_with?('MAVIC ')
        end
        false
      end

      def self.ponto_mavic?(e)
        e && e.valid? && e.is_a?(Sketchup::Group) && !e.get_attribute(Pontos::DICT, 'dados').nil?
      end

      def self.percorrer_contextos(&bloco)
        m = model
        visitados = {}
        andar = lambda do |ents|
          bloco.call(ents)
          ents.to_a.each do |e|
            next unless e.valid? && inst?(e)
            d = e.definition
            next if d.nil? || visitados[d.object_id]
            visitados[d.object_id] = true
            andar.call(d.entities)
          end
        end
        andar.call(m.entities)
      end

      def self.coletar_gerados
        achados = []
        percorrer_contextos do |ents|
          ents.to_a.each do |e|
            achados << e if gerado_mavic?(e)
          end
        end
        achados.uniq
      end

      def self.coletar_pontos
        achados = []
        percorrer_contextos do |ents|
          ents.to_a.each do |e|
            achados << e if ponto_mavic?(e)
          end
        end
        achados.uniq
      end

      def self.coletar_moveis_e_pecas
        moveis = []
        pecas = []
        percorrer_contextos do |ents|
          ents.to_a.each do |e|
            next unless e.valid? && inst?(e)
            moveis << e if e.get_attribute(Marcenaria::DICT_MOVEL, 'nome')
            pecas << e if e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
          end
        end
        [moveis.uniq, pecas.uniq]
      end

      def self.cena_mavic?(pg, registradas)
        nome = pg.name.to_s
        return true if registradas.include?(nome)
        return true if PREFIXOS_CENAS.any? { |pref| nome.start_with?(pref) }
        return true if SUFIXOS_CENAS.any? { |suf| nome.end_with?(suf) }
        false
      end

      def self.coletar_cenas(apenas_pontos: false)
        m = model
        registradas = []
        unless apenas_pontos
          moveis, = coletar_moveis_e_pecas
          moveis.each do |mv|
            cenas = JSON.parse(mv.get_attribute(Marcenaria::DICT_MOVEL, 'cenas') || '[]') rescue []
            registradas.concat(cenas)
          end
        end
        %w[eletrica hidraulica].each do |cat|
          cenas = JSON.parse(m.get_attribute(Marcenaria::DICT_CFG, "cenas_#{cat}") || '[]') rescue []
          registradas.concat(cenas)
        end
        registradas.uniq!

        m.pages.to_a.select do |pg|
          next false unless pg.valid?
          if apenas_pontos
            nome = pg.name.to_s
            registradas.include?(nome) || PREFIXOS_CENAS.any? { |pref| nome.start_with?(pref) }
          else
            cena_mavic?(pg, registradas)
          end
        end
      end

      def self.tags_mavic
        model.layers.to_a.select { |l| l.valid? && TODAS_TAGS.include?(l.name) }
      end

      def self.remover_tags(nomes)
        m = model
        padrao = m.layers[0]
        nomes.each do |nome|
          l = m.layers[nome]
          next unless l && l.valid? && l != padrao
          m.active_layer = padrao if m.active_layer == l
          if m.layers.respond_to?(:remove)
            m.layers.remove(l) rescue nil
          end
        end
        m.layers.purge_unused rescue nil
      end

      def self.apagar_entidade(e)
        return unless e && e.valid?
        e.locked = false if e.respond_to?(:locked=) && e.locked?
        e.erase!
      end

      # Coleta tudo em 1 única varredura no modelo (4x mais rápido que coletar separado)
      def self.resumo
        m = model
        gerados = {}
        moveis = {}
        pecas = {}
        pontos = {}
        percorrer_contextos do |ents|
          ents.each do |e|
            next unless e.valid?
            if gerado_mavic?(e)
              gerados[e.object_id] = true
            elsif inst?(e)
              if e.is_a?(Sketchup::Group) && !e.get_attribute(Pontos::DICT, 'dados').nil?
                pontos[e.object_id] = true
              else
                moveis[e.object_id] = e if e.get_attribute(Marcenaria::DICT_MOVEL, 'nome')
                pecas[e.object_id] = true if e.get_attribute(Marcenaria::DICT_PECA, 'funcao')
              end
            end
          end
        end

        registradas = []
        moveis.each_value do |mv|
          cenas_mv = JSON.parse(mv.get_attribute(Marcenaria::DICT_MOVEL, 'cenas') || '[]') rescue []
          registradas.concat(cenas_mv)
        end
        %w[eletrica hidraulica].each do |cat|
          cenas_pt = JSON.parse(m.get_attribute(Marcenaria::DICT_CFG, "cenas_#{cat}") || '[]') rescue []
          registradas.concat(cenas_pt)
        end
        registradas.uniq!
        n_cenas = m.pages.count { |pg| pg.valid? && cena_mavic?(pg, registradas) }
        n_tags = tags_mavic.size

        ng = gerados.size
        nm = moveis.size
        np = pecas.size
        npt = pontos.size
        {
          'gerados' => ng,
          'cenas'   => n_cenas,
          'moveis'  => nm,
          'pecas'   => np,
          'pontos'  => npt,
          'tags'    => n_tags,
          'total'   => ng + n_cenas + nm + np + npt
        }
      rescue StandardError
        { 'gerados' => 0, 'cenas' => 0, 'moveis' => 0, 'pecas' => 0, 'pontos' => 0, 'tags' => 0, 'total' => 0 }
      end

      # Limpa gerados e cenas de um único móvel (mantendo definição e marcações)
      def self.limpar_movel(movel = nil, desmarcar: false)
        movel ||= Marcenaria.movel_da_selecao
        unless movel && movel.valid?
          UI.messagebox('Selecione um móvel definido para limpar.')
          return false
        end
        m = model
        nome = movel.get_attribute(Marcenaria::DICT_MOVEL, 'nome').to_s
        m.start_operation('MAVIC - Limpar móvel', true)
        Marcenaria.limpar_gerados(movel)
        # Também remove cenas órfãs que tenham o nome deste móvel
        unless nome.empty?
          SUFIXOS_CENAS.each do |suf|
            pg = m.pages["#{nome}#{suf}"]
            m.pages.erase(pg) if pg && pg.valid?
          end
        end
        if desmarcar
          padrao = m.layers[0]
          tf = m.layers[Marcenaria::TAG_FRENTES]
          limpar_pecas = lambda do |ents, nivel|
            return if nivel > 10
            ents.to_a.each do |e|
              next unless e.valid? && inst?(e)
              e.delete_attribute(Marcenaria::DICT_PECA)
              e.layer = padrao if tf && e.layer == tf
              limpar_pecas.call(e.definition.entities, nivel + 1)
            end
          end
          limpar_pecas.call(movel.definition.entities, 0)
          movel.delete_attribute(Marcenaria::DICT_MOVEL)
        else
          movel.set_attribute(Marcenaria::DICT_MOVEL, 'cenas', '[]')
        end
        m.commit_operation
        Bolinhas.sujar(m) if defined?(Bolinhas)
        Sketchup.status_text = "MAVIC Executivo: móvel \"#{nome}\" limpo."
        true
      rescue StandardError => e
        m.abort_operation if m
        UI.messagebox("Erro ao limpar o móvel:\n#{e.message}")
        false
      end

      # modo: 'gerados' | 'cenas' | 'marcacoes' | 'pontos' | 'tudo'
      def self.executar(modo)
        m = model
        20.times { break unless m.active_path; m.close_active }

        case modo.to_s
        when 'gerados'
          m.start_operation('MAVIC - Limpar gerados e cenas', true)
          coletar_gerados.each { |e| apagar_entidade(e) }
          coletar_cenas.each { |pg| m.pages.erase(pg) if pg.valid? }
          moveis, = coletar_moveis_e_pecas
          moveis.each { |mv| mv.set_attribute(Marcenaria::DICT_MOVEL, 'cenas', '[]') if mv.valid? }
          m.delete_attribute(Marcenaria::DICT_CFG, 'cenas_eletrica')
          m.delete_attribute(Marcenaria::DICT_CFG, 'cenas_hidraulica')
          m.entities.active_section_plane = nil if m.entities.respond_to?(:active_section_plane=)
          remover_tags(Marcenaria::TAGS_GERADAS)
          m.commit_operation
          Sketchup.status_text = 'MAVIC Executivo: cotas, legendas, simbologia, cortes e cenas removidos.'

        when 'cenas'
          m.start_operation('MAVIC - Limpar cenas', true)
          coletar_cenas.each { |pg| m.pages.erase(pg) if pg.valid? }
          moveis, = coletar_moveis_e_pecas
          moveis.each { |mv| mv.set_attribute(Marcenaria::DICT_MOVEL, 'cenas', '[]') if mv.valid? }
          m.delete_attribute(Marcenaria::DICT_CFG, 'cenas_eletrica')
          m.delete_attribute(Marcenaria::DICT_CFG, 'cenas_hidraulica')
          m.commit_operation
          Sketchup.status_text = 'MAVIC Executivo: cenas removidas.'

        when 'marcacoes'
          m.start_operation('MAVIC - Limpar marcações de marcenaria', true)
          coletar_gerados.each do |e|
            tipo = e.get_attribute(Marcenaria::DICT_GER, 'tipo').to_s
            apagar_entidade(e) unless tipo.start_with?('Pontos ')
          end
          moveis, pecas = coletar_moveis_e_pecas
          padrao = m.layers[0]
          tf = m.layers[Marcenaria::TAG_FRENTES]
          ti = m.layers[Marcenaria::TAG_IGNORAR]
          pecas.each do |e|
            next unless e.valid?
            e.delete_attribute(Marcenaria::DICT_PECA)
            e.layer = padrao if (tf && e.layer == tf) || (ti && e.layer == ti)
          end
          moveis.each do |mv|
            next unless mv.valid?
            cenas = JSON.parse(mv.get_attribute(Marcenaria::DICT_MOVEL, 'cenas') || '[]') rescue []
            cenas.each { |n| pg = m.pages[n]; m.pages.erase(pg) if pg && pg.valid? }
            mv.delete_attribute(Marcenaria::DICT_MOVEL)
          end
          remover_tags(Marcenaria::TAGS_GERADAS + [Marcenaria::TAG_FRENTES])
          m.commit_operation
          Sketchup.status_text = 'MAVIC Executivo: marcações de móveis e peças removidas.'

        when 'pontos'
          m.start_operation('MAVIC - Limpar pontos', true)
          coletar_pontos.each { |e| apagar_entidade(e) }
          coletar_gerados.each do |e|
            tipo = e.get_attribute(Marcenaria::DICT_GER, 'tipo').to_s
            apagar_entidade(e) if tipo.start_with?('Pontos ')
          end
          coletar_cenas(apenas_pontos: true).each { |pg| m.pages.erase(pg) if pg.valid? }
          m.delete_attribute(Marcenaria::DICT_CFG, 'cenas_eletrica')
          m.delete_attribute(Marcenaria::DICT_CFG, 'cenas_hidraulica')
          remover_tags([Pontos::TAG_ELET, Pontos::TAG_HID, Pontos::TAG_ETQ])
          m.commit_operation
          Sketchup.status_text = 'MAVIC Executivo: pontos elétricos e hidráulicos removidos.'

        when 'tudo'
          m.start_operation('MAVIC - Limpar tudo do arquivo', true)
          coletar_gerados.each { |e| apagar_entidade(e) }
          coletar_pontos.each { |e| apagar_entidade(e) }
          coletar_cenas.each { |pg| m.pages.erase(pg) if pg.valid? }
          moveis, pecas = coletar_moveis_e_pecas
          padrao = m.layers[0]
          tf = m.layers[Marcenaria::TAG_FRENTES]
          ti = m.layers[Marcenaria::TAG_IGNORAR]
          pecas.each do |e|
            next unless e.valid?
            e.delete_attribute(Marcenaria::DICT_PECA)
            e.layer = padrao if (tf && e.layer == tf) || (ti && e.layer == ti)
          end
          moveis.each { |mv| mv.delete_attribute(Marcenaria::DICT_MOVEL) if mv.valid? }
          m.attribute_dictionaries.delete(Marcenaria::DICT_CFG) if m.attribute_dictionaries && m.attribute_dictionaries[Marcenaria::DICT_CFG]
          m.entities.active_section_plane = nil if m.entities.respond_to?(:active_section_plane=)
          remover_tags(TODAS_TAGS)
          m.commit_operation
          Sketchup.status_text = 'MAVIC Executivo: limpeza total concluída (Ctrl+Z para desfazer).'
        end
        Bolinhas.sujar(m) if defined?(Bolinhas)
        true
      rescue StandardError => e
        m.abort_operation if m
        UI.messagebox("Erro na limpeza:\n#{e.message}")
        false
      end
    end
  end
end
