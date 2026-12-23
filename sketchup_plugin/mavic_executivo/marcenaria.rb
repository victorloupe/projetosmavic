# encoding: UTF-8
require 'digest'
require 'json'

module MAVIC
  module Executivo
    # Executivo de marcenaria: marca as peças do móvel e gera simbologia,
    # cotas, legendas de material, corte lateral e cenas.
    module Marcenaria
      DICT_MOVEL = 'mavic_movel'.freeze
      DICT_PECA  = 'mavic_peca'.freeze
      DICT_GER   = 'mavic_gerado'.freeze
      DICT_CFG   = 'mavic_executivo'.freeze

      TAG_FRENTES     = 'MAVIC - Portas e frentes'.freeze
      TAG_IGNORAR     = 'MAVIC - Decoração / Ignorados'.freeze
      TAG_SIMB        = 'MAVIC - Simbologia de abertura'.freeze
      TAG_LEG         = 'MAVIC - Legendas de material'.freeze
      TAG_COT_PLANTA  = 'MAVIC - Cotas planta'.freeze
      TAG_COT_FRONTAL = 'MAVIC - Cotas frontal'.freeze
      TAG_COT_CORTE   = 'MAVIC - Cotas corte'.freeze
      TAG_COT_CORTE_B = 'MAVIC - Cotas corte BB'.freeze
      TAG_COT_INTERNA = 'MAVIC - Cotas frontal interna'.freeze
      TAG_ID          = 'MAVIC - Identificação de móveis'.freeze
      TAG_ELETRO      = 'MAVIC - Eletrodomésticos'.freeze
      TAG_ELETRO_OCULTO = 'MAVIC - Eletrodomésticos ocultos'.freeze
      # tags em que o MAVIC coloca as peças marcadas (ao desmarcar, a peça volta para a tag padrão)
      TAGS_PECAS = [TAG_FRENTES, TAG_IGNORAR, TAG_ELETRO, TAG_ELETRO_OCULTO].freeze
      TAGS_GERADAS = [TAG_SIMB, TAG_LEG, TAG_COT_PLANTA, TAG_COT_FRONTAL, TAG_COT_CORTE, TAG_COT_CORTE_B, TAG_COT_INTERNA, TAG_ID].freeze
      # cenas que o executivo cria (o caderno confere se todas existem)
      CENAS = ['Planta', 'Vista frontal', 'Frontal sem portas', 'Corte lateral', 'Perspectiva', 'Perspectiva caderno'].freeze

      POL_MM = 25.4

      FUNCOES = {
        'caixaria'     => { 'nome' => 'Caixaria',                        'grupo' => 'Caixaria',          'frente' => false, 'texto' => nil },
        'porta_esq'    => { 'nome' => 'Porta de abrir - dobradiça esq.', 'grupo' => 'Portas',            'frente' => true,  'texto' => 'PORTA DE ABRIR' },
        'porta_dir'    => { 'nome' => 'Porta de abrir - dobradiça dir.', 'grupo' => 'Portas',            'frente' => true,  'texto' => 'PORTA DE ABRIR' },
        'basculante'   => { 'nome' => 'Porta basculante',                'grupo' => 'Portas',            'frente' => true,  'texto' => 'BASCULANTE' },
        'correr'       => { 'nome' => 'Porta de correr',                 'grupo' => 'Portas de correr',  'frente' => true,  'texto' => 'PORTA DE CORRER' },
        'gaveta'       => { 'nome' => 'Gaveta',                          'grupo' => 'Frentes de gaveta', 'frente' => true,  'texto' => 'GAVETA' },
        'gavetao'      => { 'nome' => 'Gavetão',                         'grupo' => 'Frentes de gaveta', 'frente' => true,  'texto' => 'GAVETÃO' },
        'prateleira'   => { 'nome' => 'Prateleira',                      'grupo' => 'Prateleiras',       'frente' => false, 'texto' => nil },
        'fundo'        => { 'nome' => 'Fundo',                           'grupo' => 'Fundo',             'frente' => false, 'texto' => nil },
        'tamponamento' => { 'nome' => 'Tamponamento',                    'grupo' => 'Tamponamento',      'frente' => false, 'texto' => nil },
        'painel'       => { 'nome' => 'Painel / Ripado',                 'grupo' => 'Painel / Ripado',   'frente' => false, 'texto' => nil },
        'mesa'         => { 'nome' => 'Mesa / Tampo de mesa',            'grupo' => 'Mesa',              'frente' => false, 'texto' => nil },
        'nomeada'      => { 'nome' => 'Peça com nome (você escreve)',    'grupo' => 'Outras peças',      'frente' => false, 'texto' => nil },
        'decoracao'    => { 'nome' => 'Decoração (só na perspectiva)',   'grupo' => 'Decoração',         'frente' => false, 'texto' => nil },
        'eletro'       => { 'nome' => 'Eletrodoméstico',                 'grupo' => 'Eletrodoméstico',   'frente' => false, 'texto' => nil },
        'ignorar'      => { 'nome' => 'Ignorar (TV, decoração, etc.)',   'grupo' => 'Ignorar',           'frente' => false, 'texto' => nil }
      }.freeze

      # Funções que ficam FORA do executivo (sem cotas, sem legenda, ocultas na planta, vistas e cortes)
      # e aparecem só na perspectiva: "ignorar" pega o bloco inteiro; "decoracao" é escolhida peça a peça
      # (como uma gaveta). Ambas vão para a tag TAG_IGNORAR, que as cenas só ligam na perspectiva.
      # "eletro" também fica fora das cotas e legendas; se aparece ou não nos desenhos depende da tag
      # (TAG_ELETRO sempre visível / TAG_ELETRO_OCULTO oculta em todas as cenas, com o nome escrito no vão).
      FORA_DO_EXECUTIVO = %w[ignorar decoracao eletro].freeze

      def self.fora_do_executivo?(fn)
        fn ? FORA_DO_EXECUTIVO.include?(fn) : false
      end

      # direção "para dentro do móvel", a partir da frente
      FRENTES = { '-y' => [0, 1, 0], '+y' => [0, -1, 0], '-x' => [1, 0, 0], '+x' => [-1, 0, 0] }.freeze

      def self.model
        Sketchup.active_model
      end

      def self.inst?(e)
        e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
      end

      def self.defn(e)
        e.definition
      end

      def self.tag(nome)
        t = model.layers[nome]
        return t if t
        t = model.layers.add(nome)
        if nome == TAG_SIMB && model.respond_to?(:line_styles) && t.respond_to?(:line_style=)
          ls = model.line_styles['Dash']
          t.line_style = ls if ls
        end
        t
      end

      def self.p(u, v, w)
        Geom::Point3d.new(u, v, w)
      end

      def self.vt(u, v, w)
        Geom::Vector3d.new(u, v, w)
      end

      def self.escalar(vec, k)
        Geom::Vector3d.new(vec.x * k, vec.y * k, vec.z * k)
      end

      # ---------------- móvel e seleção ----------------
      def self.movel_da_selecao
        model.selection.each { |e| return e if inst?(e) && e.get_attribute(DICT_MOVEL, 'nome') }
        (model.active_path || []).reverse_each { |e| return e if e.get_attribute(DICT_MOVEL, 'nome') }
        nil
      end

      def self.clamp_corte(v, padrao = 0.5)
        f = v.nil? ? padrao : v.to_f
        f = padrao if f <= 0.0 || f >= 1.0
        [[f, 0.08].max, 0.92].min.round(3)
      end

      # Onde o corte passa de verdade: no meio do módulo (entre divisórias) que contém a posição escolhida,
      # para não cair em cima de uma lateral. Módulo estreito demais: fica onde o usuário pôs.
      def self.coord_corte(pontos, a, b, pos, padrao)
        a = a.to_f
        b = b.to_f
        alvo = a + (b - a) * clamp_corte(pos, padrao)
        pts = (pontos.map(&:to_f) + [a, b]).sort.uniq
        ini = pts.select { |x| x <= alvo + 1.0e-6 }.max || a
        fim = pts.select { |x| x > alvo + 1.0e-6 }.min || b
        return alvo if (fim - ini) < 120.mm.to_f
        (ini + fim) / 2.0
      end

      def self.assinatura_cortes(cfg)
        "v3|#{cfg['corte_pos']}|#{cfg['inverter'] ? 1 : 0}|#{cfg['corte_b'] ? 1 : 0}|#{cfg['corte_b_pos']}|#{cfg['corte_b_inv'] ? 1 : 0}|#{cfg['corte_b_dir']}"
      end

      # "Impressão digital" das peças do móvel: tipo, tamanho e posição de cada peça marcada,
      # mais o tamanho e a posição do móvel. Se mudar, as cenas do executivo precisam ser refeitas.
      def self.assinatura_pecas(movel)
        partes = []
        cam = encontrar_caminho(model.entities, movel)
        if cam
          w = cam.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
          partes << w.to_a.map { |v| v.round(2) }.join(',')
        end
        lb = limites_movel(movel)
        partes << [lb.min.to_a, lb.max.to_a].flatten.map { |v| (v.to_f * 25.4).round }.join(',') unless lb.empty?
        partes << dados_movel(movel)['frente'].to_s
        ler_pecas(movel, so_marcadas: true).each do |x|
          e = x['e']
          bb = x['bb']
          extra = [e.get_attribute(DICT_PECA, 'eletro_mostrar'), e.get_attribute(DICT_PECA, 'normal'),
                   e.get_attribute(DICT_PECA, 'nome_peca')].map(&:to_s).join('/')
          partes << [e.persistent_id, x['f'], extra,
                     [bb.min.to_a, bb.max.to_a].flatten.map { |v| (v.to_f * 25.4).round }.join(',')].join(':')
        end
        Digest::MD5.hexdigest(partes.sort.join('|'))
      rescue StandardError => e
        puts "[MAVIC Executivo] Assinatura das peças: #{e.message}"
        ''
      end

      def self.dados_movel(m)
        cenas = JSON.parse(m.get_attribute(DICT_MOVEL, 'cenas') || '[]') rescue []
        cenas_exist = cenas.count { |n| model.pages[n] }
        tem_gerados = defn(m).entities.any? { |e| e.valid? && gerado?(e) }
        {
          'pid'         => m.persistent_id,
          'nome'        => m.get_attribute(DICT_MOVEL, 'nome').to_s,
          'frente'      => m.get_attribute(DICT_MOVEL, 'frente') || '-y',
          'inverter'    => m.get_attribute(DICT_MOVEL, 'inverter') ? true : false,
          'corte_pos'   => clamp_corte(m.get_attribute(DICT_MOVEL, 'corte_pos'), 0.5),
          'corte_b'     => m.get_attribute(DICT_MOVEL, 'corte_b') ? true : false,
          'corte_b_pos' => clamp_corte(m.get_attribute(DICT_MOVEL, 'corte_b_pos'), 0.75),
          'corte_b_inv' => m.get_attribute(DICT_MOVEL, 'corte_b_inv') ? true : false,
          # direção do Corte BB: 'long' = paralelo à frente (corta o móvel no comprimento) | 'trans' = como o AA
          'corte_b_dir' => m.get_attribute(DICT_MOVEL, 'corte_b_dir') == 'trans' ? 'trans' : 'long',
          'cenas'       => cenas_exist,
          'gerados'     => tem_gerados
        }
      end

      def self.listar_moveis(moveis = nil)
        lista = moveis || buscar_moveis(model.entities)
        lista.map { |mv| dados_movel(mv) }
             .sort_by { |d| d['nome'].downcase }
      rescue StandardError
        []
      end

      def self.por_pid(pid)
        e = model.find_entity_by_persistent_id(pid.to_i)
        e && e.valid? && inst?(e) ? e : nil
      end

      def self.localizar_movel(pid)
        e = por_pid(pid)
        return unless e
        m = model
        20.times { break unless m.active_path; m.close_active }
        m.selection.clear
        m.selection.add(e)
        m.active_view.zoom(e)
      end

      def self.info_selecao(moveis_lista = nil)
        sel = model.selection.to_a.select { |e| inst?(e) }
        movel = movel_da_selecao
        {
          'n'             => sel.count { |e| !e.get_attribute(DICT_MOVEL, 'nome') },
          'movel'         => movel ? dados_movel(movel) : nil,
          'moveis'        => listar_moveis(moveis_lista),
          'pode_definir'  => sel.size == 1 && !sel[0].get_attribute(DICT_MOVEL, 'nome'),
          'nome_sugerido' => sel.size == 1 ? sel[0].name.to_s : '',
          'funcoes'       => sel.map { |e| e.get_attribute(DICT_PECA, 'funcao') }.compact.uniq
        }
      rescue StandardError
        { 'n' => 0, 'movel' => nil, 'moveis' => [], 'pode_definir' => false, 'funcoes' => [] }
      end

      def self.definir_movel(d)
        sel = model.selection.to_a.select { |e| inst?(e) }
        return UI.messagebox('Selecione um único grupo ou componente (o móvel inteiro).') unless sel.size == 1
        m = sel[0]
        nome = d['nome'].to_s.strip
        nome = 'Móvel' if nome.empty?
        model.start_operation('MAVIC - Definir móvel', true)
        if m.respond_to?(:make_unique) && (m.is_a?(Sketchup::Group) || m.definition.count_used_instances > 1)
          m.make_unique
        end
        m.set_attribute(DICT_MOVEL, 'nome', nome)
        m.set_attribute(DICT_MOVEL, 'frente', FRENTES.key?(d['frente']) ? d['frente'] : '-y')
        m.set_attribute(DICT_MOVEL, 'inverter', d['inverter'] ? true : false)
        m.name = nome if m.is_a?(Sketchup::Group)
        model.commit_operation
      end

      def self.configurar_movel(d)
        m = movel_da_selecao
        return unless m
        model.start_operation('MAVIC - Configurar móvel', true)
        nome = d['nome'].to_s.strip
        unless nome.empty?
          m.set_attribute(DICT_MOVEL, 'nome', nome)
          m.name = nome if m.is_a?(Sketchup::Group)
        end
        m.set_attribute(DICT_MOVEL, 'frente', d['frente']) if FRENTES.key?(d['frente'])
        m.set_attribute(DICT_MOVEL, 'inverter', d['inverter'] ? true : false) if d.key?('inverter')
        m.set_attribute(DICT_MOVEL, 'corte_pos', clamp_corte(d['corte_pos'], 0.5)) if d.key?('corte_pos')
        m.set_attribute(DICT_MOVEL, 'corte_b', d['corte_b'] ? true : false) if d.key?('corte_b')
        m.set_attribute(DICT_MOVEL, 'corte_b_pos', clamp_corte(d['corte_b_pos'], 0.75)) if d.key?('corte_b_pos')
        m.set_attribute(DICT_MOVEL, 'corte_b_inv', d['corte_b_inv'] ? true : false) if d.key?('corte_b_inv')
        m.set_attribute(DICT_MOVEL, 'corte_b_dir', d['corte_b_dir'] == 'trans' ? 'trans' : 'long') if d.key?('corte_b_dir')
        model.commit_operation
      end

      def self.marcar(funcao)
        sel = model.selection.to_a.select { |e| inst?(e) && !e.get_attribute(DICT_MOVEL, 'nome') }
        if sel.empty?
          UI.messagebox('Entre no móvel (duplo clique) e selecione as peças.')
          return
        end
        extra = {}
        extra = perguntar_extra(funcao, sel.first)
        return unless extra
        model.start_operation('MAVIC - Marcar peças', true)
        sel.each { |e| aplicar_funcao(e, funcao, extra) }
        model.commit_operation
      end

      def self.tag_de_peca?(layer)
        layer && TAGS_PECAS.include?(layer.name)
      end

      # Grava a função na peça e põe na tag certa. fn = 'limpar' remove a marcação.
      def self.aplicar_funcao(e, fn, extra = {})
        padrao = model.layers[0]
        if fn == 'limpar'
          e.delete_attribute(DICT_PECA)
          e.layer = padrao if tag_de_peca?(e.layer)
          return
        end
        return unless FUNCOES[fn]
        e.set_attribute(DICT_PECA, 'funcao', fn)
        %w[eletro_mostrar eletro_nome].each { |k| e.delete_attribute(DICT_PECA, k) } unless fn == 'eletro'
        if fn == 'nomeada'
          e.set_attribute(DICT_PECA, 'nome_peca', extra['nome'].to_s)
        else
          e.delete_attribute(DICT_PECA, 'nome_peca')
        end
        if FUNCOES[fn]['frente']
          e.layer = tag(TAG_FRENTES)
        elsif fn == 'eletro'
          mostrar = extra['mostrar'] != false
          e.set_attribute(DICT_PECA, 'eletro_mostrar', mostrar)
          e.set_attribute(DICT_PECA, 'eletro_nome', extra['nome'].to_s)
          e.layer = tag(mostrar ? TAG_ELETRO : TAG_ELETRO_OCULTO)
        elsif fora_do_executivo?(fn)
          e.layer = tag(TAG_IGNORAR)
        elsif tag_de_peca?(e.layer)
          e.layer = padrao
        end
      end

      # Perguntas extras de algumas marcações. Devolve o hash extra ({} se não precisa) ou nil se cancelar.
      def self.perguntar_extra(fn, e = nil)
        case fn
        when 'eletro' then perguntar_eletro(e)
        when 'nomeada' then perguntar_nome_peca(e)
        else {}
        end
      end

      # Peça com nome livre (ex.: BANCO, APARADOR, NICHO): o nome aparece nas bolinhas e nas legendas.
      def self.perguntar_nome_peca(e = nil)
        atual = e && e.valid? ? e.get_attribute(DICT_PECA, 'nome_peca').to_s : ''
        atual = nome_sugerido(e) if atual.empty?
        res = UI.inputbox(['Nome da peça (ex.: BANCO, APARADOR, NICHO)'], [atual], 'Peça com nome')
        return nil unless res
        nome = res[0].to_s.strip.upcase
        nome = 'PEÇA' if nome.empty?
        { 'nome' => nome }
      end

      # Grupo da peça nas legendas: a peça com nome usa o próprio nome
      def self.grupo_peca(x)
        if x['f'] == 'nomeada' && x['e'] && x['e'].valid?
          n = x['e'].get_attribute(DICT_PECA, 'nome_peca').to_s.strip
          return n.capitalize unless n.empty?
        end
        grupo_de(x['f'])
      end

      # Pergunta se o eletrodoméstico aparece nos desenhos; se não, pede o nome que vai escrito no vão.
      # Devolve { 'mostrar' => bool, 'nome' => texto } ou nil se cancelar.
      def self.perguntar_eletro(e = nil)
        r = UI.messagebox("Eletrodoméstico\n\nMostrar este eletrodoméstico nos desenhos (planta, vistas, cortes e perspectiva)?\n\n" \
                          "Sim: aparece desenhado, sem cotas.\nNão: some dos desenhos e o nome dele fica escrito no vão.", MB_YESNOCANCEL)
        return nil if r == IDCANCEL
        return { 'mostrar' => true, 'nome' => nome_sugerido(e) } if r == IDYES
        res = UI.inputbox(['Nome do eletrodoméstico (ex.: GELADEIRA, FORNO, COOKTOP)'], [nome_sugerido(e)], 'Eletrodoméstico')
        return nil unless res
        nome = res[0].to_s.strip.upcase
        nome = 'ELETRODOMÉSTICO' if nome.empty?
        { 'mostrar' => false, 'nome' => nome }
      end

      def self.nome_sugerido(e)
        return '' unless e && e.valid?
        atual = e.get_attribute(DICT_PECA, 'eletro_nome').to_s
        return atual unless atual.empty?
        n = e.name.to_s.strip
        n = e.definition.name.to_s.strip if n.empty? && e.is_a?(Sketchup::ComponentInstance)
        n = '' if n =~ /\A(Group|Grupo|Component|Componente)#?\s*\d*\z/i
        n.sub(/#\d+\z/, '').upcase
      rescue StandardError
        ''
      end

      # Eletrodomésticos marcados como "não aparece" dentro do móvel (para escrever o nome no vão)
      def self.eletros_ocultos(movel)
        tf = quadro(dados_movel(movel)['frente'])
        inv = tf.inverse
        out = []
        andar = lambda do |ents, tr, nivel|
          return if nivel > 10
          ents.each do |e|
            next unless inst?(e) && !gerado?(e) && !e.hidden?
            t = tr * e.transformation
            fn = e.get_attribute(DICT_PECA, 'funcao')
            if fn == 'eletro'
              next if e.get_attribute(DICT_PECA, 'eletro_mostrar') != false
              out << { 'e' => e, 'bb' => caixa(e, inv * t), 'nome' => e.get_attribute(DICT_PECA, 'eletro_nome').to_s }
            elsif fn.nil?
              andar.call(defn(e).entities, t, nivel + 1)
            end
          end
        end
        andar.call(defn(movel).entities, Geom::Transformation.new, 0)
        out
      rescue StandardError
        []
      end

      # ---------------- leitura das peças ----------------
      def self.quadro(frente)
        f = Geom::Vector3d.new(*(FRENTES[frente] || FRENTES['-y']))
        r = f * Z_AXIS
        r.normalize!
        Geom::Transformation.axes(ORIGIN, r, f, Z_AXIS)
      end

      # ---------------- orientação própria de cada frente ----------------
      # Móvel em L/U: portas e gavetas do outro lado não olham para a "frente" do móvel.
      # Devolve a normal para fora (horizontal) da peça, no mesmo espaço de t; nil = usa a frente do móvel.
      def self.normal_frente(e, t, q)
        v = e.get_attribute(DICT_PECA, 'normal')
        up = Z_AXIS.transform(q)
        up.normalize! if up.length > 0
        if v.is_a?(Array) && v.size == 3
          n = Geom::Vector3d.new(*v.map(&:to_f)).transform(t)
          n = n - escalar(up, n % up)
          return n.normalize if n.length > 1.0e-6
        end
        bb = caixa(e, q.inverse * t)
        return nil if bb.empty?
        # só gira quando a peça está "de lado" (fina no eixo X do móvel)
        return nil unless bb.width.to_f < bb.height.to_f * 0.5
        rw = X_AXIS.transform(q)
        rw.normalize!
        centro = bb.center.transform(q)
        meia = bb.width.to_f / 2.0 + 1.mm.to_f
        d_pos = distancia_livre(centro.offset(rw, meia), rw, e)
        d_neg = distancia_livre(centro.offset(rw.reverse, meia), rw.reverse, e)
        d_pos >= d_neg ? rw : rw.reverse
      rescue StandardError
        nil
      end

      # Distância até o próximo obstáculo real (pula a própria peça e os desenhos gerados do MAVIC)
      def self.distancia_livre(pt, dir, peca)
        total = 0.0
        p0 = pt
        6.times do
          r = model.raytest([p0, dir], true) rescue nil
          return Float::INFINITY unless r
          hit, caminho = r
          d = p0.distance(hit).to_f
          if (caminho || []).any? { |x| x == peca || (inst?(x) && gerado?(x)) } || d < 0.5.mm.to_f
            total += d + 1.mm.to_f
            p0 = hit.offset(dir, 1.mm.to_f)
            next
          end
          return total + d
        end
        Float::INFINITY
      end

      # Quadro (como quadro(frente)) da própria peça: X = largura, Y = para dentro, Z = altura.
      def self.quadro_peca(e, t, q)
        quadro_por_normal(q, normal_frente(e, t, q))
      end

      def self.quadro_por_normal(q, n)
        return q unless n
        up = Z_AXIS.transform(q)
        up.normalize!
        f = n.reverse
        r = f * up
        return q if r.length < 1.0e-6
        r.normalize!
        Geom::Transformation.axes(ORIGIN.transform(q), r, f, up)
      rescue StandardError
        q
      end

      # Grava na peça para onde ela olha (no sistema da própria peça), a partir do lado que a câmera vê.
      def self.gravar_normal_frente(e, t, q, cam_dir)
        bb = caixa(e, q.inverse * t)
        return if bb.empty?
        eixo = bb.width.to_f < bb.height.to_f ? X_AXIS.transform(q) : Y_AXIS.transform(q)
        eixo.normalize!
        n = (eixo % cam_dir) > 0 ? eixo.reverse : eixo
        nl = n.transform(t.inverse)
        return if nl.length < 1.0e-9
        nl.normalize!
        e.set_attribute(DICT_PECA, 'normal', [nl.x.to_f.round(5), nl.y.to_f.round(5), nl.z.to_f.round(5)])
      rescue StandardError
        nil
      end

      def self.gerado?(e)
        e.get_attribute(DICT_GER, 'tipo') ? true : false
      end

      def self.tem_filhos?(e)
        defn(e).entities.any? { |c| inst?(c) && !gerado?(c) }
      end

      # Detecta blocos densos/decorativos (plantas com muitas folhas, adegas com dezenas de garrafas,
      # bandejas com taças, etc.) para não explodir centenas de subpeças desnecessárias.
      def self.bloco_decorativo?(e)
        d = defn(e)
        return false unless d
        total = 0
        por_def = Hash.new(0)
        d.entities.each do |c|
          next unless inst?(c) && !gerado?(c)
          return false if c.get_attribute(DICT_PECA, 'funcao')
          total += 1
          return true if total > 40
          cd = c.definition
          if cd
            cnt = (por_def[cd.object_id] += 1)
            return true if cnt >= 8
          end
        end
        false
      end

      # Verifica (com memoização por definição) se há alguma peça marcada dentro de e.
      def self.contem_marcadas?(e, sem_marcadas = {}, nivel = 0)
        return false if nivel > 10
        d = defn(e)
        return false unless d
        return false if sem_marcadas[d.object_id]
        d.entities.each do |c|
          next unless inst?(c) && !gerado?(c) && !c.hidden?
          fn = c.get_attribute(DICT_PECA, 'funcao')
          next if fora_do_executivo?(fn)
          return true if fn
          return true if contem_marcadas?(c, sem_marcadas, nivel + 1)
        end
        sem_marcadas[d.object_id] = true
        false
      end

      # Peça = instância marcada ou instância sem sub-instâncias (pula ignoradas e não explode decoração).
      # Cada item: [instância, transformação, material herdado dos grupos acima (ou nil)]
      def self.pecas(ents, tr, out = [], nivel = 0, so_marcadas: false, sem_marcadas: nil, herdado: nil)
        return out if nivel > 10
        sem_marcadas ||= {}
        ents.each do |e|
          next unless inst?(e)
          next if gerado?(e) || e.hidden?
          fn = e.get_attribute(DICT_PECA, 'funcao')
          next if fora_do_executivo?(fn)
          t = tr * e.transformation
          herd_filhos = e.material || herdado
          if so_marcadas
            if fn
              out << [e, t, herdado]
            else
              d = defn(e)
              next if d.nil? || sem_marcadas[d.object_id]
              antes = out.size
              pecas(d.entities, t, out, nivel + 1, so_marcadas: true, sem_marcadas: sem_marcadas, herdado: herd_filhos)
              sem_marcadas[d.object_id] = true if out.size == antes
            end
          elsif fn || !tem_filhos?(e)
            out << [e, t, herdado]
          elsif bloco_decorativo?(e) && !contem_marcadas?(e, sem_marcadas, nivel + 1)
            out << [e, t, herdado]
          else
            pecas(defn(e).entities, t, out, nivel + 1, so_marcadas: false, sem_marcadas: sem_marcadas, herdado: herd_filhos)
          end
        end
        out
      end

      def self.caixa(e, t)
        bb = Geom::BoundingBox.new
        # peça com decoração/ignorados dentro (ex.: vaso agrupado na prateleira): mede sem eles
        if tem_filhos?(e) && contem_filtro_limites?(e)
          acumular_limites(defn(e).entities, t, bb, 1)
          return bb unless bb.empty?
        end
        db = defn(e).bounds
        8.times { |i| bb.add(db.corner(i).transform(t)) }
        bb
      end

      def self.somar_areas(ents, areas, herdado, nivel, contador = nil)
        contador ||= [0]
        ents.each do |x|
          break if contador[0] >= 1500
          if x.is_a?(Sketchup::Face)
            contador[0] += 1
            # face pintada só no verso (face invertida) também conta
            mat = x.material || x.back_material || herdado
            areas[mat] += x.area if mat
          elsif inst?(x) && nivel < 6 && !x.hidden? && !gerado?(x) && !fora_do_executivo?(x.get_attribute(DICT_PECA, 'funcao'))
            somar_areas(defn(x).entities, areas, x.material || herdado, nivel + 1, contador)
          end
        end
      end

      # Material que mais cobre a peça (por área). herdado = material pintado num grupo acima da peça.
      def self.material_de(e, herdado = nil)
        areas = Hash.new(0.0)
        somar_areas(defn(e).entities, areas, e.material || herdado, 0, [0])
        par = areas.max_by { |_, a| a }
        par ? par[0] : nil
      end

      def self.grupo_de(fn)
        fn && FUNCOES[fn] ? FUNCOES[fn]['grupo'] : 'Caixaria'
      end

      # Material escolhido à mão para um grupo de peças (quando o plugin não acha nenhum na peça)
      def self.materiais_grupo
        txt = model.get_attribute(DICT_CFG, 'materiais_grupo')
        txt ? JSON.parse(txt) : {}
      rescue StandardError
        {}
      end

      # Material da peça lida por ler_pecas: o da própria peça (ou herdado); se não houver, o escolhido para o grupo.
      def self.material_peca(x, mg = nil)
        return x['mat'] if x.key?('mat')
        mat = material_de(x['e'], x['herd'])
        unless mat
          nome = (mg || materiais_grupo)[grupo_de(x['f'])]
          mat = nome ? model.materials[nome] : nil
          x['manual'] = true if mat
        end
        x['mat'] = mat
      end

      def self.espessura(e, bb)
        return nil if tem_filhos?(e)
        mm = [bb.width, bb.height, bb.depth].map { |x| x.to_f * POL_MM }.min.round
        mm > 0 ? mm : nil
      end

      def self.ler_pecas(movel, so_marcadas: false)
        tf = quadro(dados_movel(movel)['frente'])
        inv = tf.inverse
        if so_marcadas
          marcadas = pecas(defn(movel).entities, Geom::Transformation.new, [], 0, so_marcadas: true, herdado: movel.material).map do |e, t, h|
            { 'e' => e, 'bb' => caixa(e, inv * t), 'f' => e.get_attribute(DICT_PECA, 'funcao'), 'herd' => h }
          end
          return marcadas unless marcadas.empty?
        end
        pecas(defn(movel).entities, Geom::Transformation.new, herdado: movel.material).map do |e, t, h|
          bb = caixa(e, inv * t)
          { 'e' => e, 'bb' => bb, 'f' => e.get_attribute(DICT_PECA, 'funcao'), 'herd' => h }
        end
      end

      # Verifica (com cache por definição) se há algum filho ignorado ou gerado dentro de e.
      # Se NÃO houver, acumular_limites pode usar defn(e).bounds direto (8 cantos em vez de 50.000 vértices!).
      def self.contem_filtro_limites?(e, cache = {}, nivel = 0)
        return false if nivel > 10
        d = defn(e)
        return false unless d
        return cache[d.object_id] if cache.key?(d.object_id)
        achei = false
        d.entities.each do |c|
          next unless c.valid?
          if c.is_a?(Sketchup::SectionPlane) || c.is_a?(Sketchup::ConstructionLine) || c.is_a?(Sketchup::ConstructionPoint)
            achei = true
            break
          elsif inst?(c)
            if gerado?(c) || c.hidden? || fora_do_executivo?(c.get_attribute(DICT_PECA, 'funcao')) || contem_filtro_limites?(c, cache, nivel + 1)
              achei = true
              break
            end
          end
        end
        cache[d.object_id] = achei
      end

      # Limites reais do móvel inteiro (no quadro local): ultra-rápido — usa bounds da definição
      # sempre que não houver filhos ignorados/gerados dentro, evitando varrer milhares de vértices.
      def self.acumular_limites(ents, tr, bb, nivel = 0, filtro_cache = nil)
        return if nivel > 10
        filtro_cache ||= {}
        ents.each do |e|
          next unless e.valid? && !e.hidden?
          if e.is_a?(Sketchup::Face)
            fb = e.bounds
            8.times { |i| bb.add(fb.corner(i).transform(tr)) } unless fb.empty?
          elsif inst?(e)
            next if gerado?(e)
            fn_e = e.get_attribute(DICT_PECA, 'funcao')
            next if fora_do_executivo?(fn_e)
            t = tr * e.transformation
            # peça marcada com decoração dentro também é varrida, para a decoração não aumentar as cotas
            if contem_filtro_limites?(e, filtro_cache, nivel + 1)
              acumular_limites(defn(e).entities, t, bb, nivel + 1, filtro_cache)
            else
              db = defn(e).bounds
              8.times { |i| bb.add(db.corner(i).transform(t)) } unless db.empty?
            end
          end
        end
      end

      # Aproxima/afasta a câmera em perspectiva até os pontos ocuparem a fração pedida do quadro, centralizados.
      # asp = largura/altura do quadro onde a cena vai aparecer
      def self.enquadrar_perspectiva(cam, pts, asp, ocupacao = 0.9)
        return cam if pts.nil? || pts.empty?
        dir = cam.target - cam.eye
        dir.normalize!
        dir_r = dir * cam.up
        return cam if dir_r.length < 1.0e-6
        dir_r.normalize!
        dir_u = dir_r * dir
        dir_u.normalize!
        asp = [asp.to_f, 0.2].max
        t = Math.tan(cam.fov.to_f * Math::PI / 360.0)
        # o ângulo de visão do SketchUp é vertical, a não ser que a câmera diga o contrário
        if cam.respond_to?(:fov_is_height?) && !cam.fov_is_height?
          th = t
          tv = t / asp
        else
          tv = t
          th = t * asp
        end
        c = Geom::Point3d.new(pts.map(&:x).sum / pts.size, pts.map(&:y).sum / pts.size, pts.map(&:z).sum / pts.size)
        raio = pts.map { |pt| pt.distance(c) }.max.to_f
        d = [raio / [tv, th].min, 1.0].max
        8.times do
          olho = c.offset(dir, -d)
          xs = []
          ys = []
          pts.each do |pt|
            v = pt - olho
            z = v.dot(dir)
            next if z <= 1.0e-3
            xs << v.dot(dir_r) / z
            ys << v.dot(dir_u) / z
          end
          break if xs.empty?
          xc = (xs.max + xs.min) / 2.0
          yc = (ys.max + ys.min) / 2.0
          c = c.offset(dir_r, xc * d) if xc.abs > 1.0e-6
          c = c.offset(dir_u, yc * d) if yc.abs > 1.0e-6
          preench = [(xs.max - xs.min) / 2.0 / th, (ys.max - ys.min) / 2.0 / tv].max
          break if preench <= 0
          d *= preench / ocupacao
        end
        cam.set(c.offset(dir, -d), c, dir_u)
        cam
      rescue StandardError => e
        puts "[MAVIC Executivo] Enquadrar perspectiva: #{e.message}"
        cam
      end

      def self.limites_movel(movel)
        inv = quadro(dados_movel(movel)['frente']).inverse
        bb = Geom::BoundingBox.new
        acumular_limites(defn(movel).entities, inv, bb, 0, {})
        bb
      end

      # Coleta planos horizontais (Z) e verticais (X) apenas de faces soltas estruturais
      # (cada plano vertical leva junto a faixa de altura: [x, z de baixo, z de cima])
      # (pula blocos decorativos e malhas high-poly com centenas de faces curvas)
      def self.planos_soltos(ents, tr, xs, zs, nivel = 0)
        return if nivel > 2
        min_vao = 350.mm.to_f
        faces_vistas = 0
        ents.each do |e|
          next unless e.valid? && !e.hidden?
          if e.is_a?(Sketchup::Face)
            faces_vistas += 1
            break if faces_vistas > 350
            # Filtra rapidamente pela normal antes de transformar vértices
            n = e.normal.transform(tr)
            next if n.length.zero?
            n.normalize!
            eh_horiz = n.z.abs > 0.99
            eh_vert_x = n.x.abs > 0.99
            next unless eh_horiz || eh_vert_x
            fb = e.bounds
            fbb = Geom::BoundingBox.new
            8.times { |i| fbb.add(fb.corner(i).transform(tr)) }
            if eh_horiz && fbb.depth.to_f < 2.mm.to_f && fbb.width.to_f > min_vao && fbb.height.to_f > 180.mm.to_f
              zs << fbb.min.z.to_f
            elsif eh_vert_x && fbb.width.to_f < 2.mm.to_f && fbb.depth.to_f > min_vao && fbb.height.to_f > 180.mm.to_f
              xs << [fbb.min.x.to_f, fbb.min.z.to_f, fbb.max.z.to_f]
            end
          elsif inst?(e) && nivel < 2
            next if gerado?(e)
            fn = e.get_attribute(DICT_PECA, 'funcao')
            next if fora_do_executivo?(fn)
            if tem_filhos?(e) && !fn && !bloco_decorativo?(e)
              db = defn(e).bounds
              next if db.empty? || db.diagonal.to_f < 700.mm.to_f
              planos_soltos(defn(e).entities, tr * e.transformation, xs, zs, nivel + 1)
            end
          end
        end
      end

      # ---------------- materiais ----------------
      def self.materiais_cfg
        txt = model.get_attribute(DICT_CFG, 'materiais')
        txt ? JSON.parse(txt) : {}
      rescue StandardError
        {}
      end

      def self.materiais_ocultos
        txt = model.get_attribute(DICT_CFG, 'materiais_ocultos')
        txt ? JSON.parse(txt) : []
      rescue StandardError
        []
      end

      def self.salvar_materiais(d)
        if d.is_a?(Hash) && (d.key?('desc') || d.key?('ocultos'))
          desc = d['desc'] || {}
          ocultos = d['ocultos']
          atual = materiais_cfg.merge(desc)
          model.set_attribute(DICT_CFG, 'materiais', JSON.generate(atual))
          if ocultos.is_a?(Array)
            # só troca os materiais deste móvel; os ocultos de outros móveis continuam ocultos
            listados = d['listados'].is_a?(Array) ? d['listados'] : nil
            ocultos = ((listados ? materiais_ocultos - listados : []) + ocultos).uniq
            model.set_attribute(DICT_CFG, 'materiais_ocultos', JSON.generate(ocultos))
          end
          if d['grupos'].is_a?(Hash)
            mg = materiais_grupo
            d['grupos'].each { |g, n| n.to_s.empty? ? mg.delete(g) : mg[g] = n.to_s }
            model.set_attribute(DICT_CFG, 'materiais_grupo', JSON.generate(mg))
          end
        else
          atual = materiais_cfg.merge(d || {})
          model.set_attribute(DICT_CFG, 'materiais', JSON.generate(atual))
        end
      end

      # Nome da textura (arquivo da imagem), limpo: "MDF_Freijo-Natural_01.jpg" -> "MDF Freijo Natural 01".
      # Nomes genéricos de imagem (ex.: "image", "textura", só números) não servem e voltam nil.
      def self.nome_textura(mat)
        tex = mat.respond_to?(:texture) ? mat.texture : nil
        return nil unless tex && tex.respond_to?(:filename)
        base = File.basename(tex.filename.to_s.tr('\\', '/'), '.*')
        base = base.tr('_-', '  ').gsub(/\s+/, ' ').strip
        return nil if base.empty? || base =~ /\A[\d\s]+\z/ || base =~ /\A(image|imagem|img|texture|textura|tex|material|mat)\s*\d*\z/i
        base
      rescue StandardError
        nil
      end

      # Descrição padrão do material: nome da textura, se houver; senão o nome do material.
      # O que o usuário digitar no painel tem prioridade (fica salvo no modelo).
      def self.desc_material(mat, cfg = materiais_cfg)
        salvo = cfg[mat.name].to_s.strip
        return salvo unless salvo.empty?
        nome_textura(mat) || mat.display_name.to_s
      end

      # Lista para o painel: materiais achados nas peças do móvel (todas, marcadas ou não) +
      # uma linha por grupo de peças em que nenhum material foi achado, para escolher à mão.
      def self.lista_materiais(movel = movel_da_selecao, so_marcadas: true)
        return nil unless movel
        cfg = materiais_cfg
        ocultos = materiais_ocultos
        mg = materiais_grupo
        mats = {}
        sem = Hash.new(0)
        manuais = {}
        ler_pecas(movel, so_marcadas: false).each do |x|
          mat = material_peca(x, mg)
          grupo = grupo_de(x['f'])
          unless mat
            sem[grupo] += 1
            next
          end
          manuais[grupo] = true if x['manual']
          item = mats[mat.name] ||= {
            'nome'     => mat.name,
            'exibicao' => mat.display_name,
            'desc'     => desc_material(mat, cfg),
            'textura'  => nome_textura(mat).to_s,
            'cor'      => [mat.color.red, mat.color.green, mat.color.blue],
            'esps'     => [],
            'qtd'      => 0,
            'grupos'   => [],
            'ativo'    => !ocultos.include?(mat.name)
          }
          item['qtd'] += 1
          item['grupos'] << grupo unless item['grupos'].include?(grupo)
          esp = espessura(x['e'], x['bb'])
          item['esps'] << esp if esp && esp >= 3 && esp <= 120 && !item['esps'].include?(esp)
        end
        mats.values.each { |m| m['esps'].sort! }
        lista = mats.values.sort_by { |m| [-m['qtd'], m['exibicao'].downcase] }
        # grupos sem material achado (ou com material escolhido à mão, para poder trocar)
        pend = (sem.keys + manuais.keys).uniq
        unless pend.empty?
          opcoes = model.materials.to_a.select(&:valid?).map do |m|
            { 'nome' => m.name, 'exibicao' => (nome_textura(m) || m.display_name).to_s }
          end.sort_by { |o| o['exibicao'].downcase }
          pend.sort.each do |g|
            lista << { 'escolher' => true, 'grupo' => g, 'qtd' => sem[g], 'atual' => mg[g].to_s, 'opcoes' => opcoes }
          end
        end
        lista
      end

      # ---------------- gerar ----------------
      # Transformação que leva o conteúdo de ent (definição) para o mundo, respeitando o grupo aberto:
      # enquanto um grupo está aberto para edição, o que está dentro dele já vem em coordenadas do mundo
      # (mesma regra das etiquetas 3D). Sem nada aberto, é o produto do caminho inteiro.
      def self.tr_conteudo(ent)
        cam = encontrar_caminho(model.entities, ent) || [ent]
        ap = model.active_path || []
        return Geom::Transformation.new if ap.include?(ent)
        k = ap.empty? ? -1 : (cam.index(ap.last) || -1)
        cam[(k + 1)..-1].inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
      rescue StandardError
        Geom::Transformation.new
      end

      # Caixa do conteúdo de ent no mesmo espaço usado por tr_conteudo
      def self.caixa_conteudo(ent)
        bb = Geom::BoundingBox.new
        defn(ent).entities.each do |e|
          next unless e.valid? && (e.is_a?(Sketchup::Face) || e.is_a?(Sketchup::Edge) || inst?(e))
          next if inst?(e) && (gerado?(e) || e.hidden?)
          b = e.bounds
          bb.add(b) unless b.empty?
        end
        bb.empty? ? defn(ent).bounds : bb
      end

      # Onde cada lado do móvel aparece na tela agora: { 'baixo' => '-y', 'cima' => '+y', 'esq' => '-x', 'dir' => '+x' }
      # 'baixo' = lado virado para você. Gira junto com a câmera.
      def self.lados_na_tela(ent, view = model.active_view)
        w = tr_conteudo(ent)
        cam = view.camera
        up = Z_AXIS
        fwd = cam.direction
        fwd = Geom::Vector3d.new(fwd.x, fwd.y, 0)
        if fwd.length < 0.15
          # olhando de cima: "para frente" na tela é o up da câmera
          u = cam.up
          fwd = Geom::Vector3d.new(u.x, u.y, 0)
        end
        return nil if fwd.length < 1.0e-6
        fwd.normalize!
        dir = fwd * up
        dir.normalize!
        slots = {}
        FRENTES.each do |f, v|
          n = Geom::Vector3d.new(-v[0], -v[1], -v[2]).transform(w)
          n = Geom::Vector3d.new(n.x, n.y, 0)
          next if n.length < 1.0e-6
          n.normalize!
          ang = Math.atan2(n % dir, -(n % fwd)) * 180.0 / Math::PI
          slot = { 0 => 'baixo', 90 => 'dir', 180 => 'cima', -180 => 'cima', -90 => 'esq' }[(ang / 90.0).round * 90]
          slots[slot] = f if slot && !slots.key?(slot)
        end
        slots.size == 4 ? slots : nil
      rescue StandardError
        nil
      end

      def self.encontrar_caminho(ents, alvo, caminho = [], nivel = 0, sem_alvo = nil)
        sem_alvo ||= {}
        ents.each do |e|
          next unless inst?(e)
          return caminho + [e] if e == alvo
          next if nivel > 10
          d = defn(e)
          next if d.nil? || sem_alvo[d.object_id]
          r = encontrar_caminho(d.entities, alvo, caminho + [e], nivel + 1, sem_alvo)
          return r if r
          sem_alvo[d.object_id] = true
        end
        nil
      end

      def self.limpar_gerados(movel)
        defn(movel).entities.to_a.each do |e|
          next unless e.valid?
          next unless (inst?(e) || e.is_a?(Sketchup::SectionPlane)) && gerado?(e)
          e.locked = false if inst?(e)
          e.erase!
        end
        nomes = JSON.parse(movel.get_attribute(DICT_MOVEL, 'cenas') || '[]') rescue []
        nomes.each do |n|
          pg = model.pages[n]
          model.pages.erase(pg) if pg && pg.valid?
        end
      end

      def self.grupo_aux(ents, tipo, tag_nome)
        g = ents.add_group
        g.set_attribute(DICT_GER, 'tipo', tipo)
        g.name = "MAVIC #{tipo}"
        g.layer = tag(tag_nome)
        g
      end

      def self.finalizar_aux(g, tf)
        if g.entities.size.zero?
          g.erase!
        else
          g.transformation = tf
          g.locked = true
        end
      end

      def self.unicos(vals, tol = 8.mm)
        out = []
        tol_f = tol.to_f
        vals.map(&:to_f).sort.each { |v| out << v if out.empty? || (v - out.last) > tol_f }
        out
      end

      def self.dim(ents, a, b, off)
        return if a.distance(b) < 10.mm
        d = ents.add_dimension_linear(a, b, off)
        if d
          d.arrow_type = Sketchup::Dimension::ARROW_SLASH if defined?(Sketchup::Dimension::ARROW_SLASH) && d.respond_to?(:arrow_type=)
          if defined?(Sketchup::Dimension::TEXT_ABOVE) && d.respond_to?(:aligned_text_position=)
            d.aligned_text_position = Sketchup::Dimension::TEXT_ABOVE
          elsif defined?(Sketchup::Dimension::TEXT_CENTERED) && d.respond_to?(:aligned_text_position=)
            d.aligned_text_position = Sketchup::Dimension::TEXT_CENTERED
          end
        end
        d
      end

      def self.material_texto
        nome = 'MAVIC Texto'
        mat = model.materials[nome]
        unless mat
          mat = model.materials.add(nome)
          mat.color = Sketchup::Color.new(35, 33, 30)
        end
        mat
      end

      # Texto vetorial nítido e centralizado na frente da peça (nunca vaza nem falha no LayOut)
      def self.texto_centralizado(ents, texto, um, v, wm, larg_peca, alt_peca)
        alt_txt = [[alt_peca * 0.17, 46.mm.to_f].min, 26.mm.to_f].max
        tg = ents.add_group
        tg.entities.add_3d_text(texto.to_s, TextAlignCenter, 'Arial', true, false, alt_txt, 0.3, 0.0, true, 0.0)
        bb = tg.bounds
        if bb.empty?
          tg.erase!
          return
        end
        mat = material_texto
        tg.entities.grep(Sketchup::Face).each do |fc|
          fc.material = mat
          fc.back_material = mat
        end
        # Mantém as arestas visíveis para renderização vetorial nítida no LayOut HYBRID_RENDER

        max_w = [larg_peca * 0.68, 20.mm.to_f].max
        esc = bb.width.to_f > max_w ? (max_w / bb.width.to_f) : 1.0
        cx = bb.center.x
        cy = bb.center.y
        tr_c = Geom::Transformation.translation(vt(-cx, -cy, 0))
        tr_s = Geom::Transformation.scaling(esc, esc, 1.0)
        tr_r = Geom::Transformation.rotation(ORIGIN, X_AXIS, 90.degrees)
        tr_p = Geom::Transformation.translation(p(um, v - 1.5.mm, wm))
        tg.transformation = tr_p * tr_r * tr_s * tr_c
      rescue StandardError
        t = ents.add_text(texto.to_s, p(um, v - 1.mm, wm))
        t.display_leader = false if t.respond_to?(:display_leader=)
      end

      # Gera (ou refaz) o executivo de um móvel. Devolve true quando deu certo.
      # opts['auto'] = chamado pela atualização automática: sem mensagens, sem mexer na seleção e
      # numa operação transparente (o Ctrl+Z desfaz a edição do usuário junto com a atualização).
      def self.gerar(opts, movel = nil)
        auto = opts['auto'] ? true : false
        avisar = lambda { |msg| auto ? puts("[MAVIC Executivo] #{msg.tr("\n", ' ')}") : UI.messagebox(msg) }
        movel ||= movel_da_selecao
        unless movel && movel.valid?
          avisar.call('Selecione o móvel (grupo definido como móvel) ou entre nele.')
          return false
        end
        m = model
        20.times { break unless m.active_path; m.close_active } unless auto
        caminho = encontrar_caminho(m.entities, movel)
        unless caminho
          avisar.call('Não encontrei o móvel no modelo.')
          return false
        end

        cfg = dados_movel(movel)
        nome = cfg['nome']
        tf = quadro(cfg['frente'])
        ents = defn(movel).entities
        so_marcadas = opts.key?('so_marcadas') ? (opts['so_marcadas'] ? true : false) : true

        # confere antes de abrir a operação: abortar uma operação transparente não deve mexer na edição do usuário
        if limites_movel(movel).empty? && ler_pecas(movel, so_marcadas: false).empty?
          avisar.call("O móvel \"#{nome}\" está vazio ou todas as peças foram ignoradas.")
          return false
        end

        m.start_operation(auto ? 'MAVIC - Atualizar executivo' : 'MAVIC - Gerar executivo', true, false, auto)
        limpar_gerados(movel)
        geral = limites_movel(movel)
        lista_todas = ler_pecas(movel, so_marcadas: false)
        lista_leg = ler_pecas(movel, so_marcadas: so_marcadas)
        if geral.empty? && lista_todas.empty?
          m.abort_operation
          avisar.call("O móvel \"#{nome}\" está vazio ou todas as peças foram ignoradas.")
          return false
        end
        if geral.empty?
          lista_todas.each { |x| geral.add(x['bb']) }
        end

        gerar_simbologia(ents, tf, lista_todas) if opts['simbologia']
        sp = nil
        sp_b = nil
        # onde e para que lado os cortes olham (mesma conta das cotas e da prancha)
        dc_corte = calcular_cadeias_cotas(movel, tf, lista_todas, geral) || {}
        inv_aa = dc_corte.key?('inverter') ? dc_corte['inverter'] : cfg['inverter']
        inv_bb = dc_corte.key?('corte_b_inv') ? dc_corte['corte_b_inv'] : cfg['corte_b_inv']
        if opts['cotas']
          gerar_cotas(ents, tf, lista_todas, geral, inv_aa, movel)
        end
        if opts['cenas']
          sp = criar_corte(ents, tf, geral, inv_aa, cfg['corte_pos'], 'Corte lateral', 'trans', dc_corte['corte_u'])
          sp_b = criar_corte(ents, tf, geral, inv_bb, cfg['corte_b_pos'], 'Corte BB', cfg['corte_b_dir'], dc_corte['corte_b_c']) if cfg['corte_b']
        end
        gerar_legendas(ents, tf, lista_leg, geral) if opts['legendas']

        nomes = opts['cenas'] ? gerar_cenas(movel, caminho, tf, geral, sp, nome, inv_aa, sp_b, inv_bb, cfg['corte_b_dir']) : []
        movel.set_attribute(DICT_MOVEL, 'cenas', JSON.generate(nomes))
        movel.set_attribute(DICT_MOVEL, 'corte_sig', assinatura_cortes(cfg)) if opts['cenas']
        movel.set_attribute(DICT_MOVEL, 'pecas_sig', assinatura_pecas(movel)) if opts['cenas']
        m.commit_operation
        unless auto
          m.selection.clear
          m.selection.add(movel) if caminho.size == 1
        end
        unless nomes.empty? || opts['silencioso'] || auto
          UI.messagebox("Executivo gerado: #{nome}\n#{nomes.size} cenas criadas.\n\nClique nas abas das cenas no topo do SketchUp para ver cada vista.")
        end
        true
      rescue StandardError => e
        m.abort_operation if m
        if auto
          puts "[MAVIC Executivo] Atualização automática de \"#{nome}\": #{e.message}"
        else
          UI.messagebox("Erro ao gerar o executivo:\n#{e.message}")
        end
        puts e.backtrace.first(6).join("\n")
        false
      end

      # ---- estado das cenas do móvel (atualização automática e caderno) ----
      OPCOES_PADRAO = { 'cenas' => true, 'cotas' => true, 'simbologia' => true, 'legendas' => true, 'so_marcadas' => true }.freeze

      def self.opcoes_geracao
        txt = model.get_attribute(DICT_CFG, 'opcoes_geracao')
        OPCOES_PADRAO.merge(txt ? JSON.parse(txt) : {})
      rescue StandardError
        OPCOES_PADRAO.dup
      end

      def self.salvar_opcoes_geracao(d)
        return unless d.is_a?(Hash)
        limpo = OPCOES_PADRAO.keys.map { |k| [k, d.key?(k) ? (d[k] ? true : false) : opcoes_geracao[k]] }.to_h
        model.set_attribute(DICT_CFG, 'opcoes_geracao', JSON.generate(limpo))
      end

      # As cenas do móvel faltam ou não batem mais com as peças / cortes?
      def self.desatualizado?(mv)
        cfg = dados_movel(mv)
        nome = cfg['nome']
        cenas = JSON.parse(mv.get_attribute(DICT_MOVEL, 'cenas') || '[]') rescue []
        requeridas = CENAS + (cfg['corte_b'] ? ['Corte BB'] : [])
        return true unless requeridas.all? { |c| cenas.include?("#{nome} - #{c}") && model.pages["#{nome} - #{c}"] }
        return true unless mv.get_attribute(DICT_MOVEL, 'corte_sig').to_s == assinatura_cortes(cfg)
        mv.get_attribute(DICT_MOVEL, 'pecas_sig').to_s != assinatura_pecas(mv)
      rescue StandardError
        false
      end

      # A atualização automática cuida do móvel? Sim para móvel novo ou já gerado;
      # não quando o usuário limpou as cenas dele de propósito (lista de cenas gravada vazia).
      def self.auto_elegivel?(mv)
        c = mv.get_attribute(DICT_MOVEL, 'cenas')
        c.nil? || c.to_s.strip != '[]'
      end

      # ---- simbologia de abertura na face frontal ----
      def self.gerar_simbologia(ents, tf, lista)
        g = grupo_aux(ents, 'Simbologia', TAG_SIMB)
        e = g.entities
        lista.each do |x|
          f = x['f']
          next unless f && FUNCOES[f] && FUNCOES[f]['frente']
          bb = x['bb']
          v = bb.min.y - 2.mm
          u0 = bb.min.x
          u1 = bb.max.x
          w0 = bb.min.z
          w1 = bb.max.z
          um = (u0 + u1) / 2.0
          wm = (w0 + w1) / 2.0
          case f
          when 'porta_esq'
            e.add_line(p(u1, v, w1), p(u0, v, wm))
            e.add_line(p(u1, v, w0), p(u0, v, wm))
          when 'porta_dir'
            e.add_line(p(u0, v, w1), p(u1, v, wm))
            e.add_line(p(u0, v, w0), p(u1, v, wm))
          when 'basculante'
            e.add_line(p(u0, v, w0), p(um, v, w1))
            e.add_line(p(u1, v, w0), p(um, v, w1))
          when 'correr'
            a = (u1 - u0) * 0.3
            s = [(u1 - u0) * 0.06, 40.mm.to_f].min
            wa = wm - 60.mm
            e.add_line(p(um - a, v, wa), p(um + a, v, wa))
            e.add_line(p(um + a, v, wa), p(um + a - s, v, wa + s * 0.6))
            e.add_line(p(um + a, v, wa), p(um + a - s, v, wa - s * 0.6))
            e.add_line(p(um - a, v, wa), p(um - a + s, v, wa + s * 0.6))
            e.add_line(p(um - a, v, wa), p(um - a + s, v, wa - s * 0.6))
          end
          # Os textos ("GAVETA", "PORTA", etc.) são desenhados com fonte vetorial nítida direto no LayOut
        end
        finalizar_aux(g, tf)
      end

      # Constrói cadeia de cotas limpa entre min_v e max_v, sem micro-cotas que encavalem texto
      def self.cadeia_limpa(vals, min_v, max_v, tol_min = 120.mm)
        tol = tol_min.to_f
        return [min_v, max_v] if (max_v - min_v) <= tol * 1.4
        inter = vals.map(&:to_f).select { |v| v > min_v + tol && v < max_v - tol }.sort
        out = [min_v]
        inter.each { |v| out << v if (v - out.last) >= tol }
        out << max_v
        out
      end

      # Trecho [x0, x1] da peça que se enxerga de frente: o que passa por trás de outra peça mais à frente
      # (painel, tamponamento) não conta, senão a cota marca uma borda que ninguém vê. nil = toda coberta.
      def self.trecho_visivel(x, lista)
        bb = x['bb']
        a = bb.min.x.to_f
        b = bb.max.x.to_f
        folga = 5.mm.to_f
        alt = (bb.max.z - bb.min.z).to_f
        lista.each do |o|
          next if o.equal?(x)
          ob = o['bb']
          next unless ob.min.y.to_f < bb.min.y.to_f - folga
          next if [ob.max.z, bb.max.z].min.to_f - [ob.min.z, bb.min.z].max.to_f < alt * 0.9
          oa = ob.min.x.to_f
          obx = ob.max.x.to_f
          return nil if oa <= a + folga && obx >= b - folga
          if oa <= a + folga && obx > a
            a = obx
          elsif obx >= b - folga && oa < b
            b = oa
          end
          return nil if b - a < folga
        end
        [a, b]
      end

      # Agrupa as frentes em fileiras (de baixo para cima). Porta que toma quase a altura toda entra em todas.
      def self.fileiras_frentes(frentes, w0, w1)
        altas, normais = frentes.partition { |x| (x['bb'].max.z - x['bb'].min.z).to_f > (w1 - w0) * 0.6 }
        return (altas.empty? ? [] : [altas]) if normais.empty?
        fil = []
        normais.sort_by { |x| x['bb'].min.z.to_f }.each do |x|
          a = x['bb'].min.z.to_f
          b = x['bb'].max.z.to_f
          ult = fil.last
          if ult && a < ult['fim'] - 30.mm.to_f
            ult['itens'] << x
            ult['fim'] = [ult['fim'], b].max
          else
            fil << { 'fim' => b, 'itens' => [x] }
          end
        end
        fil.map { |f| f['itens'] + altas }
      end

      # Todas as divisões de `a` já aparecem em `b`?
      def self.cadeia_repetida?(a, b, tol = 20.mm)
        a[1...-1].to_a.all? { |x| b.any? { |y| (x - y).abs < tol.to_f } }
      end

      # Calcula todas as cadeias de cotas limpas de um móvel (usado tanto no SketchUp quanto nas cotas vetoriais do LayOut)
      def self.calcular_cadeias_cotas(movel, tf = nil, lista = nil, geral = nil)
        cfg = dados_movel(movel)
        tf ||= quadro(cfg['frente'])
        geral ||= limites_movel(movel)
        lista ||= ler_pecas(movel, so_marcadas: false)
        if geral.empty?
          lista.each { |x| geral.add(x['bb']) }
        end
        return nil if geral.empty?

        u0 = geral.min.x.to_f
        u1 = geral.max.x.to_f
        v0 = geral.min.y.to_f
        v1 = geral.max.y.to_f
        w0 = geral.min.z.to_f
        w1 = geral.max.z.to_f

        marcadas_frente = lista.select { |x| x['f'] && FUNCOES[x['f']] && FUNCOES[x['f']]['frente'] }
        estruturais = lista.select { |x| %w[caixaria tamponamento painel prateleira].include?(x['f']) }
        paineis = lista.select { |x| x['f'] == 'painel' }
        soltas_x = []
        soltas_z = []
        planos_soltos(defn(movel).entities, tf.inverse, soltas_x, soltas_z, 0) if movel

        base_front =
          if !marcadas_frente.empty?
            marcadas_frente + estruturais
          elsif !estruturais.empty?
            estruturais
          else
            f = lista.select { |x| x['bb'].min.y <= v0 + 40.mm && x['bb'].diagonal.to_f > 250.mm.to_f }
            f.empty? ? lista.select { |x| x['bb'].diagonal.to_f > 250.mm.to_f } : f
          end

        # cada cadeia horizontal mede uma fileira só (balcão, basculantes, aéreos...): juntar bordas de fileiras
        # diferentes cria trechos minúsculos que não são medida de nada
        visiveis = {}.compare_by_identity
        marcadas_frente.each { |x| visiveis[x] = trecho_visivel(x, lista) }
        na_vista = marcadas_frente.select { |x| visiveis[x] }
        if na_vista.empty?
          na_vista = marcadas_frente
          marcadas_frente.each { |x| visiveis[x] = [x['bb'].min.x.to_f, x['bb'].max.x.to_f] }
        end
        cadeia_fileira = lambda do |itens|
          pts = unicos(itens.flat_map { |x| visiveis[x] }, 25.mm)
          pts.unshift(u0) if !pts.empty? && (pts.first - u0) >= 120.mm.to_f
          pts << u1 if !pts.empty? && (u1 - pts.last) >= 120.mm.to_f
          pts
        end
        fileiras = fileiras_frentes(na_vista, w0, w1).map { |f| cadeia_fileira.call(f) }
        # móvel só com aéreo não tem fileira de baixo separada: a primeira fileira sempre vai embaixo
        us_frente =
          if fileiras.any?
            fileiras.first
          else
            cadeia_limpa(base_front.flat_map { |x| [x['bb'].min.x, x['bb'].max.x] }, u0, u1, 130.mm)
          end
        us_topo = [u0, u1]
        us_meio = [u0, u1]
        if fileiras.size > 1
          # em cima: a fileira mais alta colada no móvel e, por fora, a do meio (a mais dividida, se houver várias);
          # o que repete as divisões de outra cadeia não é cotado de novo
          altas = fileiras[1..-1].reverse.reject { |c| c.size <= 2 || cadeia_repetida?(c, us_frente) }
          if altas.any?
            us_topo = altas.first
            meio = altas[1..-1].reject { |c| cadeia_repetida?(c, us_topo) }.max_by(&:size)
            us_meio = meio if meio
          end
        else
          topo = cadeia_limpa(paineis.flat_map { |x| [x['bb'].min.x, x['bb'].max.x] } + soltas_x.map(&:first), u0, u1, 180.mm)
          us_topo = topo unless us_frente.size > 2 && cadeia_repetida?(topo, us_frente, 40.mm)
        end

        # alturas da vista frontal: bordas das frentes; peças de estrutura só onde não há frente na mesma altura
        ws =
          if marcadas_frente.empty?
            cadeia_limpa(base_front.flat_map { |x| [x['bb'].min.z, x['bb'].max.z] } + soltas_z, w0, w1, 140.mm)
          else
            faixas = na_vista.map { |x| [x['bb'].min.z.to_f, x['bb'].max.z.to_f] }
            bordas = [w0, w1] + faixas.flatten.select { |z| z > w0 + 40.mm.to_f && z < w1 - 40.mm.to_f }
            bordas = unicos(bordas, 30.mm)
            bordas[-1] = w1
            extras = estruturais.flat_map { |x| [x['bb'].min.z.to_f, x['bb'].max.z.to_f] } + soltas_z
            extras.sort.each do |z|
              next if z <= w0 || z >= w1 || faixas.any? { |a, b| z > a && z < b }
              bordas << z if bordas.all? { |q| (q - z).abs >= 140.mm.to_f }
            end
            bordas.sort
          end
        vs = cadeia_limpa(
          (marcadas_frente + estruturais).flat_map { |x| [x['bb'].min.y, x['bb'].max.y] },
          v0, v1, 220.mm
        )

        internas = lista.reject { |x| x['f'] && FUNCOES[x['f']] && FUNCOES[x['f']]['frente'] }
        lim = 45.mm.to_f
        verticais = internas.select { |x| x['bb'].width.to_f < lim && x['bb'].depth.to_f > 100.mm.to_f }
        horizontais = internas.select { |x| x['bb'].depth.to_f < lim && x['bb'].width.to_f > 100.mm.to_f }
        ui = cadeia_limpa(verticais.flat_map { |x| [x['bb'].min.x, x['bb'].max.x] } + soltas_x.map(&:first), u0, u1, 150.mm)
        # vista interna: divisões da metade de cima e da metade de baixo em cadeias separadas, sem as que ficam
        # atrás de um painel que cobre a altura toda
        tapumes = internas.select do |x|
          x['bb'].width.to_f >= lim && x['bb'].width.to_f < (u1 - u0) * 0.6 &&
            x['bb'].min.y.to_f <= v0 + 60.mm.to_f && x['bb'].depth.to_f >= (w1 - w0) * 0.85
        end.map { |x| [x['bb'].min.x.to_f, x['bb'].max.x.to_f] }
        divisoes = verticais.flat_map do |x|
          [x['bb'].min.x, x['bb'].max.x].map { |q| [q.to_f, x['bb'].min.z.to_f, x['bb'].max.z.to_f] }
        end + soltas_x
        divisoes = divisoes.reject { |q, _, _| tapumes.any? { |a, b| q > a + 5.mm.to_f && q < b - 5.mm.to_f } }
        w_meio = (w0 + w1) / 2.0
        meia_cadeia = lambda do |cima|
          sel = divisoes.select do |_, za, zb|
            (zb - za) > (w1 - w0) * 0.6 || (cima ? (za + zb) / 2.0 >= w_meio : (za + zb) / 2.0 < w_meio)
          end
          cadeia_limpa(tapumes.flatten + sel.map(&:first), u0, u1, 100.mm)
        end
        ui_cima = meia_cadeia.call(true)
        ui_baixo = meia_cadeia.call(false)
        ui_baixo = [u0, u1] if ui_cima.size > 2 && cadeia_repetida?(ui_baixo, ui_cima)
        wi = cadeia_limpa(horizontais.flat_map { |x| [x['bb'].min.z, x['bb'].max.z] } + soltas_z + marcadas_frente.map { |x| x['bb'].max.z }, w0, w1, 130.mm)

        # posição real dos cortes (meio do módulo) e lado: por padrão o corte olha para o lado com mais móvel;
        # "inverter" troca esse lado
        pts_u = ui.size > 2 ? ui : us_frente
        corte_u = coord_corte(pts_u, u0, u1, cfg['corte_pos'], 0.5)
        mais_a_direita = (corte_u - u0) < (u1 - corte_u) - 1.0e-6
        inv_aa = mais_a_direita ^ (cfg['inverter'] ? true : false)
        dir_b = cfg['corte_b_dir'] == 'trans' ? 'trans' : 'long'
        if dir_b == 'long'
          corte_b_c = coord_corte(vs, v0, v1, cfg['corte_b_pos'], 0.75)
          inv_bb = cfg['corte_b_inv'] ? true : false
        else
          corte_b_c = coord_corte(pts_u, u0, u1, cfg['corte_b_pos'], 0.75)
          inv_bb = ((corte_b_c - u0) < (u1 - corte_b_c) - 1.0e-6) ^ (cfg['corte_b_inv'] ? true : false)
        end
        {
          'corte_u'     => corte_u,
          'corte_b_c'   => corte_b_c,
          'geral'       => geral,
          'u0' => u0, 'u1' => u1, 'v0' => v0, 'v1' => v1, 'w0' => w0, 'w1' => w1,
          'us_frente'   => us_frente,
          'us_topo'     => us_topo,
          'us_meio'     => us_meio,
          'ui_cima'     => ui_cima,
          'ui_baixo'    => ui_baixo,
          'ws'          => ws,
          'vs'          => vs,
          'ui'          => ui,
          'wi'          => wi,
          'inverter'    => inv_aa,
          'corte_pos'   => cfg['corte_pos'],
          'corte_b'     => cfg['corte_b'] ? true : false,
          'corte_b_pos' => cfg['corte_b_pos'],
          'corte_b_inv' => inv_bb,
          'corte_b_dir' => cfg['corte_b_dir'] == 'trans' ? 'trans' : 'long'
        }
      end

      # ---- cotas (3D no SketchUp, com afastamento confortável para não invadir o móvel) ----
      def self.gerar_cotas(ents, tf, lista, geral, inverter, movel = nil)
        dc = calcular_cadeias_cotas(movel, tf, lista, geral)
        return unless dc
        off1 = 260.mm
        off2 = 500.mm
        u0, u1, v0, v1, w0, w1 = dc['u0'], dc['u1'], dc['v0'], dc['v1'], dc['w0'], dc['w1']
        us_frente = dc['us_frente']
        us_topo   = dc['us_topo']
        ws        = dc['ws']
        vs        = dc['vs']
        ui        = dc['ui_cima']
        ui_b      = dc['ui_baixo']
        us_meio   = dc['us_meio']
        wi        = dc['wi']

        # Vista frontal
        g = grupo_aux(ents, 'Cotas frontal', TAG_COT_FRONTAL)
        e = g.entities
        vf = v0 - 3.mm
        if us_frente.size > 2
          us_frente.each_cons(2) { |a, b| dim(e, p(a, vf, w0), p(b, vf, w0), vt(0, 0, -off1)) }
        end
        dim(e, p(u0, vf, w0), p(u1, vf, w0), vt(0, 0, us_frente.size > 2 ? -off2 : -off1))
        if us_topo.size > 2
          us_topo.each_cons(2) { |a, b| dim(e, p(a, vf, w1), p(b, vf, w1), vt(0, 0, off1)) }
        end
        if us_meio.size > 2
          us_meio.each_cons(2) { |a, b| dim(e, p(a, vf, w1), p(b, vf, w1), vt(0, 0, off2)) }
        end
        if ws.size > 2
          ws.each_cons(2) { |a, b| dim(e, p(u1, vf, a), p(u1, vf, b), vt(off1, 0, 0)) }
        end
        dim(e, p(u1, vf, w0), p(u1, vf, w1), vt(ws.size > 2 ? off2 : off1, 0, 0))
        finalizar_aux(g, tf)

        # Planta (Vista superior)
        g = grupo_aux(ents, 'Cotas planta', TAG_COT_PLANTA)
        e = g.entities
        wt = w1 + 3.mm
        us_pl = us_topo.size > 2 ? us_topo : us_frente
        if us_pl.size > 2
          us_pl.each_cons(2) { |a, b| dim(e, p(a, v0, wt), p(b, v0, wt), vt(0, -off1, 0)) }
        end
        dim(e, p(u0, v0, wt), p(u1, v0, wt), vt(0, us_pl.size > 2 ? -off2 : -off1, 0))
        if vs.size > 2
          vs.each_cons(2) { |a, b| dim(e, p(u1, a, wt), p(u1, b, wt), vt(off1, 0, 0)) }
        end
        dim(e, p(u1, v0, wt), p(u1, v1, wt), vt(vs.size > 2 ? off2 : off1, 0, 0))
        finalizar_aux(g, tf)

        # Vista frontal interna (sem portas e frentes): divisões, nichos e prateleiras
        g = grupo_aux(ents, 'Cotas frontal interna', TAG_COT_INTERNA)
        e = g.entities
        if ui.size > 2
          ui.each_cons(2) { |a, b| dim(e, p(a, vf, w1), p(b, vf, w1), vt(0, 0, off1)) }
        end
        dim(e, p(u0, vf, w1), p(u1, vf, w1), vt(0, 0, ui.size > 2 ? off2 : off1))
        if ui_b.size > 2
          ui_b.each_cons(2) { |a, b| dim(e, p(a, vf, w0), p(b, vf, w0), vt(0, 0, -off1)) }
        end
        if wi.size > 2
          wi.each_cons(2) { |a, b| dim(e, p(u0, vf, a), p(u0, vf, b), vt(-off1, 0, 0)) }
        end
        dim(e, p(u0, vf, w0), p(u0, vf, w1), vt(wi.size > 2 ? -off2 : -off1, 0, 0))
        finalizar_aux(g, tf)

        # Corte AA (cotas no plano do corte, do lado que fica visível)
        cotas_corte_3d(ents, tf, dc, 'trans', dc['corte_pos'], inverter, 'Cotas corte', TAG_COT_CORTE, off1, off2)
        # Corte BB: transversal (como o AA) ou longitudinal (paralelo à frente)
        if dc['corte_b']
          cotas_corte_3d(ents, tf, dc, dc['corte_b_dir'], dc['corte_b_pos'], dc['corte_b_inv'], 'Cotas corte BB', TAG_COT_CORTE_B, off1, off2)
        end
      end

      def self.cotas_corte_3d(ents, tf, dc, dir, pos, inv, nome_grupo, nome_tag, off1, off2)
        u0, u1, v0, v1, w0, w1 = dc['u0'], dc['u1'], dc['v0'], dc['v1'], dc['w0'], dc['w1']
        g = grupo_aux(ents, nome_grupo, nome_tag)
        e = g.entities
        if dir == 'long'
          # plano paralelo à frente: larguras internas embaixo e alturas internas à esquerda
          vc = (dc['corte_b_c'] || (v0 + (v1 - v0) * clamp_corte(pos, 0.5))) + (inv ? -5.mm : 5.mm)
          ui = dc['ui_baixo']
          ui_c = dc['ui_cima']
          wi = dc['wi']
          if ui.size > 2
            ui.each_cons(2) { |a, b| dim(e, p(a, vc, w0), p(b, vc, w0), vt(0, 0, -off1)) }
          end
          if ui_c.size > 2
            ui_c.each_cons(2) { |a, b| dim(e, p(a, vc, w1), p(b, vc, w1), vt(0, 0, off1)) }
          end
          dim(e, p(u0, vc, w0), p(u1, vc, w0), vt(0, 0, ui.size > 2 ? -off2 : -off1))
          if wi.size > 2
            wi.each_cons(2) { |a, b| dim(e, p(u0, vc, a), p(u0, vc, b), vt(-off1, 0, 0)) }
          end
          dim(e, p(u0, vc, w0), p(u0, vc, w1), vt(wi.size > 2 ? -off2 : -off1, 0, 0))
        else
          vs = dc['vs']
          ws = dc['ws']
          base_u = nome_tag == TAG_COT_CORTE ? dc['corte_u'] : dc['corte_b_c']
          uc = (base_u || (u0 + (u1 - u0) * clamp_corte(pos, 0.5))) + (inv ? 5.mm : -5.mm)
          if vs.size > 2
            vs.each_cons(2) { |a, b| dim(e, p(uc, a, w0), p(uc, b, w0), vt(0, 0, -off1)) }
          end
          dim(e, p(uc, v0, w0), p(uc, v1, w0), vt(0, 0, vs.size > 2 ? -off2 : -off1))
          if ws.size > 2
            ws.each_cons(2) { |a, b| dim(e, p(uc, v0, a), p(uc, v0, b), vt(0, -off1, 0)) }
          end
          dim(e, p(uc, v0, w0), p(uc, v0, w1), vt(0, ws.size > 2 ? -off2 : -off1, 0))
        end
        finalizar_aux(g, tf)
      end

      # dir 'trans': plano cruzando o comprimento (olha para o lado, como o Corte AA)
      # dir 'long': plano paralelo à frente, na profundidade pos (olha para o fundo; invertido olha para a frente)
      def self.criar_corte(ents, tf, geral, inverter, pos = 0.5, nome_tipo = 'Corte lateral', dir = 'trans', coord = nil)
        c = geral.center
        if dir == 'long'
          v_corte = coord || (geral.min.y.to_f + (geral.max.y.to_f - geral.min.y.to_f) * clamp_corte(pos, 0.5))
          pt_corte = p(c.x, v_corte, c.z)
          normal = inverter ? vt(0, -1, 0) : vt(0, 1, 0)
        else
          u_corte = coord || (geral.min.x.to_f + (geral.max.x.to_f - geral.min.x.to_f) * clamp_corte(pos, 0.5))
          pt_corte = p(u_corte, c.y, c.z)
          normal = inverter ? vt(1, 0, 0) : vt(-1, 0, 0)
        end
        sp = ents.add_section_plane([pt_corte.transform(tf), normal.transform(tf)])
        # sem tag: um plano numa tag desligada não corta nada
        sp.layer = model.layers[0] if sp.respond_to?(:layer=) && model.layers[0]
        sp.set_attribute(DICT_GER, 'tipo', nome_tipo)
        sp.name = "MAVIC #{nome_tipo}" if sp.respond_to?(:name=)
        sp
      end

      # ---- legendas de material (agrupadas e sem lixo) ----
      def self.gerar_legendas(ents, tf, lista, geral)
        cfg = materiais_cfg
        ocultos = materiais_ocultos
        grupos = {}
        lista.each do |x|
          mat = material_peca(x)
          next unless mat
          next if ocultos.include?(mat.name)
          desc = desc_material(mat, cfg).to_s.strip
          next if desc.empty?
          grupo = grupo_peca(x)
          esp = espessura(x['e'], x['bb'])
          chave = [grupo, desc]
          reg = (grupos[chave] ||= { 'x' => x, 'esps' => [] })
          reg['esps'] << esp if esp && esp >= 3 && esp <= 120 && !reg['esps'].include?(esp)
        end
        return if grupos.empty?

        g = grupo_aux(ents, 'Legendas', TAG_LEG)
        e = g.entities
        passo = [140.mm.to_f, (geral.depth.to_f / [grupos.size, 1].max)].max
        grupos.each_with_index do |((grupo, desc), reg), i|
          esps = reg['esps'].sort
          texto = "#{grupo} em #{desc}"
          if !esps.empty? && esps.size <= 2 && desc !~ /mm/i
            texto += " #{esps.join('/')}mm"
          end
          bb = reg['x']['bb']
          alvo = p((bb.min.x + bb.max.x) / 2.0, bb.min.y - 1.mm, (bb.min.z + bb.max.z) / 2.0)
          destino = p(geral.max.x + 520.mm, geral.min.y - 180.mm, geral.max.z - i * passo)
          e.add_text(texto, alvo, destino - alvo)
        end
        finalizar_aux(g, tf)
      end

      def self.ro_tem?(ro, chave)
        return false unless ro
        ro.keys.include?(chave)
      rescue StandardError
        false
      end

      def self.ro_set(ro, chave, valor)
        return unless ro && ro_tem?(ro, chave)
        ro[chave] = valor
      rescue StandardError
        nil
      end

      def self.aplicar_fundo_branco(m)
        ro = m.rendering_options
        branco = Sketchup::Color.new(255, 255, 255)
        grafite = Sketchup::Color.new(72, 68, 63)
        ro_set(ro, 'BackgroundColor', branco)
        ro_set(ro, 'SkyColor', branco)
        ro_set(ro, 'GroundColor', branco)
        ro_set(ro, 'ForegroundColor', grafite)
        ro_set(ro, 'DrawGround', false)
        ro_set(ro, 'DrawHorizon', false)
        ro_set(ro, 'DisplaySky', false)
        ro_set(ro, 'DisplayFog', false)
        ro_set(ro, 'DisplaySketchAxes', false)
        # Nunca exportar linhas guias / pontos guias nem setas de plano de corte nas cenas e pranchas
        ro_set(ro, 'HideConstructionGeometry', true)
        ro_set(ro, 'DisplaySectionPlanes', false)
        # Traços mais suaves e elegantes: desliga perfis grossos e afina corte
        ro_set(ro, 'DrawSilhouettes', false)
        ro_set(ro, 'SectionCutWidth', 1)
        ro_set(ro, 'SectionCutDrawEdges', true)
        m.styles.update_selected_style if m.styles && m.styles.respond_to?(:update_selected_style)
      rescue StandardError
        nil
      end

      # ---- cenas ----
      def self.gerar_cenas(movel, caminho, tf, geral, sp, nome, inverter, sp_b = nil, inv_b = false, dir_b = 'long')
        m = model
        aplicar_fundo_branco(m)
        view = m.active_view
        c0 = view.camera
        cam_orig = Sketchup::Camera.new(c0.eye, c0.target, c0.up, c0.perspective?)
        c0.perspective? ? (cam_orig.fov = c0.fov) : (cam_orig.height = c0.height)

        todas_tags = TAGS_GERADAS + [TAG_FRENTES, TAG_IGNORAR] + [TAG_ELETRO, TAG_ELETRO_OCULTO].select { |n| m.layers[n] }
        vis_orig = todas_tags.map { |n| [n, tag(n).visible?] }.to_h
        ro = m.rendering_options
        fill_orig = ro_tem?(ro, 'SectionCutFilled') ? ro['SectionCutFilled'] : nil
        fill_cor_orig = ro_tem?(ro, 'SectionCutFillColor') ? ro['SectionCutFillColor'] : nil
        cortes_orig = ro_tem?(ro, 'DisplaySectionCuts') ? ro['DisplaySectionCuts'] : nil
        cor_corte = Sketchup::Color.new(58, 55, 52)
        ocultos = []
        ents = defn(movel).entities
        nomes = []

        revelados = nil
        cortes_alheios = nil
        begin
          # um corte do projeto (fora do móvel) ativo agora entraria em todas as cenas e poderia sumir com o móvel
          cortes_alheios = desligar_cortes(contextos_acima([caminho]))
          ocultos = ocultar_exceto([caminho])
          # o móvel aparece na cena mesmo que a cena atual esconda a tag dele ou o grupo onde ele está
          revelados = revelar([caminho])
          w_tr = caminho.inject(Geom::Transformation.new) { |acc, e| acc * e.transformation }
          tw = w_tr * tf
          cw = geral.center.transform(tw)
          rw = X_AXIS.transform(tw).normalize
          fw = Y_AXIS.transform(tw).normalize
          up = Z_AXIS.transform(tw).normalize
          larg = geral.width.to_f
          prof = geral.height.to_f
          alt  = geral.depth.to_f
          d = [larg, prof, alt].max * 4 + 2.m.to_f
          asp = view.vpwidth.to_f / [view.vpheight, 1].max
          cantos_geral = geral.empty? ? [] : (0..7).map { |i| geral.corner(i).transform(tw) }

          cena = lambda do |titulo, olho, cima, ext_h, ext_v, tags_on, sp_ativo, persp = false|
            TAGS_GERADAS.each { |n| tag(n).visible = tags_on.include?(n) }
            tag(TAG_FRENTES).visible = !tags_on.include?(:sem_frentes)
            tag(TAG_IGNORAR).visible = persp ? true : false
            (le = m.layers[TAG_ELETRO]) && le.visible = true
            (lo = m.layers[TAG_ELETRO_OCULTO]) && lo.visible = false
            # mostrar cortes de seção sempre ligado: se estiver desligado na hora, a cena nasce sem corte
            ro_set(ro, 'DisplaySectionCuts', true)
            if sp_ativo
              sp_ativo.layer = m.layers[0] if sp_ativo.respond_to?(:layer=) && m.layers[0]
              sp_ativo.activate
              ro_set(ro, 'SectionCutFilled', true)
              ro_set(ro, 'SectionCutFillColor', cor_corte)
            else
              ents.active_section_plane = nil if ents.respond_to?(:active_section_plane=)
              ro_set(ro, 'SectionCutFilled', false)
            end
            cam = Sketchup::Camera.new(olho, cw, cima)
            # proporção livre (uma proporção travada, ex. 16:9, corta a imagem e gera tarjas)
            cam.aspect_ratio = 0.0 if cam.respond_to?(:aspect_ratio=)
            if persp
              cam.perspective = true
              cam.fov = 28
              # enquadra pelos 8 cantos reais do móvel: cabe inteiro e centralizado, até rack comprido e baixo
              ocup = persp.is_a?(Numeric) ? persp : 0.85
              enquadrar_perspectiva(cam, cantos_geral, 1.5, ocup) unless cantos_geral.empty?
            else
              cam.perspective = false
              margem = [0.22.m.to_f, [ext_h, ext_v].max * 0.08].min
              cam.height = [ext_v + margem, (ext_h + margem) / asp].max * 1.04
            end
            view.camera = cam
            n = "#{nome} - #{titulo}"
            pg_ant = m.pages[n]
            m.pages.erase(pg_ant) if pg_ant && pg_ant.valid?
            pg_nova = m.pages.add(n)
            if pg_nova && pg_nova.respond_to?(:rendering_options)
              ro_set(pg_nova.rendering_options, 'HideConstructionGeometry', true)
              ro_set(pg_nova.rendering_options, 'DisplaySectionPlanes', false)
              ro_set(pg_nova.rendering_options, 'DisplaySectionCuts', true)
              if sp_ativo
                ro_set(pg_nova.rendering_options, 'SectionCutFilled', true)
                ro_set(pg_nova.rendering_options, 'SectionCutFillColor', cor_corte)
              end
            end
            nomes << n
          end

          cena.call('Planta', cw + escalar(up, d), fw, larg, prof, [TAG_COT_PLANTA], nil)
          cena.call('Vista frontal', cw - escalar(fw, d), up, larg, alt, [TAG_COT_FRONTAL, TAG_SIMB], nil)
          cena.call('Frontal sem portas', cw - escalar(fw, d), up, larg, alt, [TAG_COT_INTERNA, :sem_frentes], nil)
          lado = inverter ? escalar(rw, -d) : escalar(rw, d)
          cena.call('Corte lateral', cw + lado, up, prof, alt, [TAG_COT_CORTE], sp)
          if sp_b
            if dir_b == 'long'
              # corte longitudinal: câmera na frente olhando para o fundo (invertido: atrás olhando para a frente)
              olho_b = inv_b ? cw + escalar(fw, d) : cw - escalar(fw, d)
              cena.call('Corte BB', olho_b, up, larg, alt, [TAG_COT_CORTE_B], sp_b)
            else
              lado_b = inv_b ? escalar(rw, -d) : escalar(rw, d)
              cena.call('Corte BB', cw + lado_b, up, prof, alt, [TAG_COT_CORTE_B], sp_b)
            end
          end

          dir = escalar(fw, -1.0) + escalar(rw, 0.75) + escalar(up, 0.55)
          dir.normalize!
          raio = geral.diagonal.to_f / 2.0
          dist = raio / Math.tan((28 / 2.0) * Math::PI / 180.0) * 0.88
          cena.call('Perspectiva', cw + escalar(dir, dist), up, 0, 0, [TAG_LEG], nil, 0.72)
          # sem as legendas 3D: no caderno as chamadas com seta são desenhadas no LayOut (enquadramento bem próximo)
          dist_cad = raio / Math.tan((28 / 2.0) * Math::PI / 180.0) * 0.72
          cena.call('Perspectiva caderno', cw + escalar(dir, dist_cad), up, 0, 0, [], nil, 0.88)
        ensure
          ocultos.each { |e| e.hidden = false if e.valid? }
          restaurar_revelados(revelados)
          religar_cortes(cortes_alheios)
          ents.active_section_plane = nil if ents && ents.respond_to?(:active_section_plane=)
          ro_set(ro, 'SectionCutFilled', fill_orig) unless fill_orig.nil?
          ro_set(ro, 'SectionCutFillColor', fill_cor_orig) unless fill_cor_orig.nil?
          ro_set(ro, 'DisplaySectionCuts', cortes_orig) unless cortes_orig.nil?
          vis_orig.each { |n, v| tag(n).visible = v }
          # Deixa a vista de trabalho limpa (cada cena já tem suas próprias tags ligadas)
          TAGS_GERADAS.each { |n| tag(n).visible = false }
          view.camera = cam_orig
        end
        nomes
      end

      # Oculta tudo, menos os móveis indicados (e os grupos que os contêm)
      # Botão "Início": volta ao modelo inteiro. Sai da edição e da ferramenta, mostra de novo o que as cenas
      # do plugin esconderam (nos níveis acima dos móveis e do ambiente), desliga os cortes dos móveis,
      # esconde as cotas 3D e enquadra tudo. Os cortes e tags do próprio projeto ficam como estão.
      def self.ir_inicio
        m = model
        return unless m
        m.select_tool(nil)
        20.times { break unless m.active_path; m.close_active }
        moveis = buscar_moveis(m.entities)
        cams = moveis.map { |mv| encontrar_caminho(m.entities, mv) }.compact
        cams += Pontos.caminhos_imovel if defined?(Pontos) && Pontos.respond_to?(:caminhos_imovel)
        m.start_operation('MAVIC - Início (mostrar tudo)', true)
        contextos_acima(cams).each do |ents|
          ents.each { |e| e.hidden = false if e.valid? && e.is_a?(Sketchup::Drawingelement) && e.hidden? }
        end
        cams.each { |cam| cam.each { |e| e.hidden = false if e.valid? && e.hidden? } }
        moveis.each do |mv|
          ents = defn(mv).entities
          ents.active_section_plane = nil if ents.respond_to?(:active_section_plane=) && ents.active_section_plane
        end
        m.commit_operation
        TAGS_GERADAS.each { |n| (l = m.layers[n]) && l.visible = false }
        [TAG_FRENTES, TAG_IGNORAR, TAG_ELETRO, TAG_ELETRO_OCULTO].each { |n| (l = m.layers[n]) && l.visible = true }
        if defined?(Pontos::TAG_ELET)
          [Pontos::TAG_ELET, Pontos::TAG_HID, Pontos::TAG_ETQ].each { |n| (l = m.layers[n]) && l.visible = true }
        end
        view = m.active_view
        c0 = view.camera
        unless c0.perspective?
          # vinha de uma vista/planta: troca por uma perspectiva de frente-direita, de cima
          bb = m.bounds
          alvo = bb.empty? ? ORIGIN : bb.center
          dir = Geom::Vector3d.new(1, -1.2, 0.9)
          dir.normalize!
          d = [bb.diagonal.to_f, 1.m.to_f].max * 2
          nova = Sketchup::Camera.new(alvo.offset(dir, d), alvo, Z_AXIS, true)
          nova.fov = 35
          view.camera = nova
        end
        view.zoom_extents
        view.invalidate
      rescue StandardError => e
        m.abort_operation rescue nil
        puts "[MAVIC Executivo] Início: #{e.message}"
      end

      # Contextos acima dos móveis (o modelo e cada grupo do caminho, sem o próprio móvel): é onde ficam
      # os cortes do projeto do usuário, que não podem entrar nas cenas do caderno
      def self.contextos_acima(caminhos)
        out = [model.entities]
        caminhos.each { |cam| cam[0..-2].each { |e| out << defn(e).entities if e.valid? } }
        out.uniq
      end

      # Desliga os cortes ativos nesses contextos; devolve o que estava ativo para restaurar depois
      def self.desligar_cortes(contextos)
        contextos.map do |c|
          next nil unless c.respond_to?(:active_section_plane) && c.active_section_plane
          antes = c.active_section_plane
          c.active_section_plane = nil
          [c, antes]
        end.compact
      rescue StandardError => e
        puts "[MAVIC Executivo] Desligar cortes: #{e.message}"
        []
      end

      def self.religar_cortes(lista)
        (lista || []).each { |c, sp| c.active_section_plane = sp if sp && sp.valid? }
      rescue StandardError => e
        puts "[MAVIC Executivo] Religar cortes: #{e.message}"
      end

      # Tags que o próprio plugin liga/desliga em cada cena (as demais seguem o modelo)
      def self.tags_proprias
        nomes = TAGS_GERADAS + [TAG_FRENTES, TAG_IGNORAR, TAG_ELETRO, TAG_ELETRO_OCULTO]
        nomes += [Pontos::TAG_ELET, Pontos::TAG_HID, Pontos::TAG_ETQ] if defined?(Pontos::TAG_ELET)
        nomes.map { |n| model.layers[n] }.compact
      end

      # Tags necessárias para ver os caminhos: a de cada grupo do caminho e as usadas dentro do último
      def self.tags_necessarias(caminhos)
        achadas = {}
        vistos = {}
        coletar = lambda do |ents, nivel|
          next if nivel > 12
          ents.each do |e|
            next unless e.valid? && e.respond_to?(:layer)
            achadas[e.layer] = true if e.layer
            next unless inst?(e)
            d = defn(e)
            next if vistos[d]
            vistos[d] = true
            coletar.call(d.entities, nivel + 1)
          end
        end
        caminhos.each do |cam|
          cam.each { |e| achadas[e.layer] = true if e.valid? && e.layer }
          ult = cam.last
          coletar.call(defn(ult).entities, 0) if ult && ult.valid? && inst?(ult)
        end
        proprias = tags_proprias
        sem_tag = model.layers[0]
        achadas.keys.reject { |l| !l.valid? || l == sem_tag || proprias.include?(l) }
      end

      # Pastas de tags (SketchUp 2021+) que contêm a tag, da mais interna para fora
      def self.pastas_da_tag(l)
        out = []
        f = l.respond_to?(:folder) ? l.folder : nil
        while f
          out << f
          f = f.respond_to?(:folder) ? f.folder : nil
        end
        out
      end

      # Deixa os caminhos visíveis agora, venha de que cena vier: liga tags e pastas e tira o "oculto"
      # dos grupos do caminho. Devolve o que mudou para restaurar depois.
      def self.revelar(caminhos)
        mud = { 'tags' => [], 'pastas' => [], 'ents' => [] }
        tags_necessarias(caminhos).each do |l|
          pastas_da_tag(l).each do |f|
            next if f.visible? || mud['pastas'].include?(f)
            f.visible = true
            mud['pastas'] << f
          end
          next if l.visible?
          l.visible = true
          mud['tags'] << l
        end
        caminhos.each do |cam|
          cam.each do |e|
            next unless e.valid? && e.respond_to?(:hidden?) && e.hidden?
            e.hidden = false
            mud['ents'] << e
          end
        end
        mud
      rescue StandardError => e
        puts "[MAVIC Executivo] Revelar: #{e.message}"
        mud || { 'tags' => [], 'pastas' => [], 'ents' => [] }
      end

      def self.restaurar_revelados(mud)
        return unless mud
        mud['ents'].each { |e| e.hidden = true if e.valid? }
        mud['tags'].each { |l| l.visible = false if l.valid? }
        mud['pastas'].each { |f| f.visible = false if f.valid? }
      rescue StandardError => e
        puts "[MAVIC Executivo] Restaurar visibilidade: #{e.message}"
      end

      def self.ocultar_exceto(caminhos)
        manter = caminhos.flatten
        moveis = caminhos.map(&:last)
        ocultos = []
        percorrer = lambda do |ents|
          ents.to_a.each do |e|
            if manter.include?(e)
              percorrer.call(defn(e).entities) unless moveis.include?(e)
            elsif e.is_a?(Sketchup::Drawingelement) && !e.hidden?
              e.hidden = true
              ocultos << e
            end
          end
        end
        percorrer.call(model.entities)
        ocultos
      end

      # Todos os móveis dentro de um conjunto de entidades.
      # Quando chamado na raiz (model.entities), faz varredura plana em model.definitions (O(definições), instantâneo!).
      def self.buscar_moveis(ents, out = [], nivel = 0, sem_movel = nil, vistos = nil)
        if nivel.zero? && out.empty? && model && ents.equal?(model.entities)
          vistos = {}
          model.entities.each do |e|
            next unless inst?(e) && e.get_attribute(DICT_MOVEL, 'nome')
            vistos[e.object_id] = true
            out << e
          end
          model.definitions.each do |d|
            next if d.image? || d.count_used_instances.zero?
            d.entities.each do |e|
              next unless inst?(e) && e.get_attribute(DICT_MOVEL, 'nome')
              next if vistos[e.object_id]
              vistos[e.object_id] = true
              out << e
            end
          end
          return out
        end
        return out if nivel > 8
        sem_movel ||= {}
        vistos ||= {}
        ents.each do |e|
          next unless inst?(e)
          if e.get_attribute(DICT_MOVEL, 'nome')
            unless vistos[e.object_id]
              vistos[e.object_id] = true
              out << e
            end
          else
            d = defn(e)
            next if d.nil? || sem_movel[d.object_id]
            antes = out.size
            buscar_moveis(d.entities, out, nivel + 1, sem_movel, vistos)
            sem_movel[d.object_id] = true if out.size == antes
          end
        end
        out
      end
    end
  end
end
