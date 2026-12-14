# encoding: UTF-8
require 'sketchup.rb'
require 'json'

module MAVIC
  module Executivo
    PASTA = File.dirname(__FILE__).freeze

    require File.join(PASTA, 'sessao')
    require File.join(PASTA, 'biblioteca')
    require File.join(PASTA, 'pontos')
    require File.join(PASTA, 'ferramenta')
    require File.join(PASTA, 'marcenaria')
    require File.join(PASTA, 'pontos_cenas')
    require File.join(PASTA, 'prancha')
    require File.join(PASTA, 'bolinhas')
    require File.join(PASTA, 'painel')
    require File.join(PASTA, 'login')
    require File.join(PASTA, 'atualizador')

    unless file_loaded?(__FILE__)
      menu = UI.menu('Extensions').add_submenu('MAVIC Executivo')
      menu.add_item('Abrir painel') { Painel.abrir }
      menu.add_separator
      menu.add_item('Exportar lista de pontos (CSV)') do
        Sessao.logado? ? Pontos.exportar_csv : Login.abrir { Pontos.exportar_csv }
      end
      menu.add_separator
      menu.add_item('Verificar atualização') { Atualizador.verificar_manual }
      item_auto = menu.add_item('Atualização automática') { Atualizador.alternar_auto }
      menu.set_validation_proc(item_auto) { Atualizador.auto? ? MF_CHECKED : MF_UNCHECKED }
      menu.add_separator
      item_sair = menu.add_item('Sair da conta') { Login.sair }
      menu.set_validation_proc(item_sair) { Sessao.logado? ? MF_ENABLED : MF_GRAYED }

      cmd = UI::Command.new('MAVIC Executivo') { Painel.abrir }
      icone = Sketchup.platform == :platform_win ? 'painel.svg' : 'painel.png'
      cmd.small_icon = File.join(PASTA, 'icones', icone)
      cmd.large_icon = File.join(PASTA, 'icones', icone)
      cmd.tooltip = 'MAVIC Executivo'
      cmd.status_bar_text = 'Pontos hidráulicos e elétricos com alturas'

      tb = UI::Toolbar.new('MAVIC Executivo')
      tb.add_item(cmd)
      tb.restore

      Bolinhas.aplicar(Sketchup.active_model)
      Atualizador.iniciar

      file_loaded(__FILE__)
    end
  end
end
