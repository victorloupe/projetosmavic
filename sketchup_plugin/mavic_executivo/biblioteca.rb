# encoding: UTF-8
require 'json'
require 'fileutils'

module MAVIC
  module Executivo
    module Biblioteca
      # forma: placa (tomada), placa_pequena, quadrado, circulo, circulo_grande
      TIPOS = {
        'tug'   => { 'nome' => 'Tomada de uso geral',      'sigla' => 'TUG',  'cat' => 'eletrica',   'cor' => [40, 40, 40],    'forma' => 'placa' },
        'tue'   => { 'nome' => 'Tomada de uso específico', 'sigla' => 'TUE',  'cat' => 'eletrica',   'cor' => [200, 40, 40],   'forma' => 'placa' },
        'int'   => { 'nome' => 'Interruptor',              'sigla' => 'INT',  'cat' => 'eletrica',   'cor' => [130, 130, 130], 'forma' => 'placa_pequena' },
        'luz'   => { 'nome' => 'Ponto de luz (parede)',    'sigla' => 'PL',   'cat' => 'eletrica',   'cor' => [230, 175, 30],  'forma' => 'circulo' },
        'tv'    => { 'nome' => 'Ponto de TV',              'sigla' => 'TV',   'cat' => 'eletrica',   'cor' => [60, 90, 160],   'forma' => 'placa' },
        'dados' => { 'nome' => 'Ponto de rede/dados',      'sigla' => 'RJ45', 'cat' => 'eletrica',   'cor' => [30, 140, 140],  'forma' => 'placa' },
        'af'    => { 'nome' => 'Água fria',                'sigla' => 'AF',   'cat' => 'hidraulica', 'cor' => [26, 140, 216],  'forma' => 'circulo' },
        'aq'    => { 'nome' => 'Água quente',              'sigla' => 'AQ',   'cat' => 'hidraulica', 'cor' => [214, 58, 47],   'forma' => 'circulo' },
        'esg'   => { 'nome' => 'Esgoto',                   'sigla' => 'EG',   'cat' => 'hidraulica', 'cor' => [217, 130, 35],  'forma' => 'circulo_grande' },
        'reg'   => { 'nome' => 'Registro',                 'sigla' => 'R',    'cat' => 'hidraulica', 'cor' => [184, 46, 168],  'forma' => 'quadrado' },
        'gas'   => { 'nome' => 'Gás',                      'sigla' => 'G',    'cat' => 'hidraulica', 'cor' => [212, 160, 23],  'forma' => 'circulo' }
      }.freeze

      def self.item(tipo, h, dx = 0.0, obs = nil)
        it = { 'tipo' => tipo, 'h' => h, 'dx' => dx }
        it['obs'] = obs if obs
        it
      end

      def self.preset(id, cat, nome, rotulo, itens)
        { 'id' => id, 'cat' => cat, 'nome' => nome, 'rotulo' => rotulo, 'itens' => itens }
      end

      # Alturas de referência (m), medidas a partir do piso acabado.
      def self.padrao
        e = 'eletrica'
        h = 'hidraulica'
        [
          preset('tomada_baixa',  e, 'Tomada baixa',               'TOMADA',       [item('tug', 0.30)]),
          preset('tomada_media',  e, 'Tomada média',               'TOMADA',       [item('tug', 1.10)]),
          preset('tomada_alta',   e, 'Tomada alta',                'TOMADA',       [item('tug', 2.00)]),
          preset('eletrod',       e, 'Eletrodomésticos (bancada)', 'ELETROD.',     [item('tug', 1.10)]),
          preset('interruptor',   e, 'Interruptor',                'INTERRUPTOR',  [item('int', 1.10)]),
          preset('arandela',      e, 'Arandela',                   'ARANDELA',     [item('luz', 1.80)]),
          preset('tv',            e, 'TV (tomada + antena)',       'TV',           [item('tv', 1.20, -0.10), item('tug', 1.20, 0.10)]),
          preset('rede',          e, 'Ponto de rede',              'REDE',         [item('dados', 0.30)]),
          preset('geladeira',     e, 'Geladeira',                  'GELADEIRA',    [item('tug', 1.10)]),
          preset('microondas',    e, 'Micro-ondas',                'MICRO-ONDAS',  [item('tue', 1.80)]),
          preset('coifa',         e, 'Coifa / depurador',          'COIFA',        [item('tug', 2.10)]),
          preset('cooktop',       e, 'Cooktop elétrico/indução',   'COOKTOP',      [item('tue', 0.60)]),
          preset('forno',         e, 'Forno elétrico',             'FORNO',        [item('tue', 0.60)]),
          preset('lava_loucas',   e, 'Máq. lavar louça',           'MÁQ. LOUÇA',   [item('tue', 0.60)]),
          preset('lava_roupas',   e, 'Máq. lavar roupa',           'MÁQ. LAVAR',   [item('tue', 1.10)]),
          preset('secadora',      e, 'Secadora',                   'SECADORA',     [item('tue', 1.10)]),
          preset('filtro_el',     e, 'Purificador / filtro',       'FILTRO',       [item('tug', 1.30)]),
          preset('ar_split',      e, 'Ar-condicionado (split)',    'AR-COND.',     [item('tue', 2.20)]),
          preset('chuveiro_el',   e, 'Chuveiro elétrico',          'CHUVEIRO',     [item('tue', 2.20)]),

          preset('pia_cozinha',   h, 'Pia de cozinha',             'PIA',          [item('af', 0.60, -0.10), item('esg', 0.50, 0.10)]),
          preset('pia_cozinha_aq', h, 'Pia de cozinha (AF + AQ)',  'PIA',          [item('af', 0.60, -0.10), item('aq', 0.60, 0.10), item('esg', 0.45, 0.0)]),
          preset('lavatorio',     h, 'Lavatório (cuba)',           'LAVATÓRIO',    [item('af', 0.60, -0.10), item('esg', 0.50, 0.10)]),
          preset('bacia',         h, 'Bacia c/ caixa acoplada',    'BACIA',        [item('af', 0.20, -0.15)]),
          preset('ducha_hig',     h, 'Ducha higiênica',            'DUCHA HIG.',   [item('af', 0.60)]),
          preset('chuveiro',      h, 'Chuveiro',                   'CHUVEIRO',     [item('af', 2.20), item('reg', 1.10)]),
          preset('chuveiro_aq',   h, 'Chuveiro (AF + AQ)',         'CHUVEIRO',     [item('af', 2.20, 0.0, 'SAÍDA'), item('reg', 1.10, -0.10, 'AF'), item('reg', 1.10, 0.10, 'AQ')]),
          preset('tanque',        h, 'Tanque',                     'TANQUE',       [item('af', 1.00), item('esg', 0.45)]),
          preset('maq_lavar_h',   h, 'Máq. lavar roupa',           'MÁQ. LAVAR',   [item('af', 1.00, -0.10), item('esg', 0.80, 0.10)]),
          preset('maq_louca_h',   h, 'Máq. lavar louça',           'MÁQ. LOUÇA',   [item('af', 0.30, -0.10), item('esg', 0.50, 0.10)]),
          preset('filtro_h',      h, 'Filtro / purificador',       'FILTRO',       [item('af', 1.30)]),
          preset('geladeira_h',   h, 'Geladeira (água)',           'GELADEIRA',    [item('af', 0.30)]),
          preset('registro',      h, 'Registro de gaveta',         'REGISTRO',     [item('reg', 1.80)]),
          preset('gas',           h, 'Ponto de gás',               'GÁS',          [item('gas', 0.60)])
        ]
      end

      def self.fmt(m)
        format('%.2f', m.to_f).sub('.', ',')
      end

      def self.texto_etiqueta(preset)
        itens = preset['itens'] || []
        rotulo = (preset['rotulo'] || preset['nome'] || '').to_s.upcase
        if itens.size == 1 && itens[0]['obs'].to_s.empty?
          "#{rotulo}\nH=#{fmt(itens[0]['h'])}m"
        else
          linhas = itens.map do |it|
            sig = TIPOS[it['tipo']] ? TIPOS[it['tipo']]['sigla'] : it['tipo'].to_s.upcase
            nome = [sig, it['obs']].compact.reject { |s| s.to_s.empty? }.join(' ')
            "#{nome} H=#{fmt(it['h'])}m"
          end
          ([rotulo] + linhas).join("\n")
        end
      end

      # ---- persistência da biblioteca do usuário ----
      def self.pasta_usuario
        base = ENV['APPDATA'] || File.join(Dir.home, 'Library', 'Application Support')
        dir = File.join(base, 'MAVIC Executivo')
        FileUtils.mkdir_p(dir)
        dir
      end

      def self.arquivo
        File.join(pasta_usuario, 'biblioteca.json')
      end

      def self.carregar
        return padrao unless File.exist?(arquivo)
        lista = JSON.parse(File.read(arquivo, encoding: 'UTF-8'))
        ids = lista.map { |p| p['id'] }
        padrao.each { |p| lista << p unless ids.include?(p['id']) }
        lista
      rescue StandardError
        padrao
      end

      def self.salvar(lista)
        File.open(arquivo, 'w:UTF-8') { |f| f.write(JSON.pretty_generate(lista)) }
      end

      def self.restaurar
        File.delete(arquivo) if File.exist?(arquivo)
        padrao
      end
    end
  end
end
