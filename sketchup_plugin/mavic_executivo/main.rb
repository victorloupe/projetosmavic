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
    require File.join(PASTA, 'auto')
    require File.join(PASTA, 'ferramenta_marcenaria')
    require File.join(PASTA, 'pontos_cenas')
    require File.join(PASTA, 'prancha')
    require File.join(PASTA, 'bolinhas')
    require File.join(PASTA, 'limpeza')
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
      menu.add_item('Limpar executivo gerado (cotas, legendas e cenas)') do
        if UI.messagebox("Remover cotas, legendas, simbologia, cortes e cenas criados pelo MAVIC?\n\nSeus móveis definidos e pontos elétricos/hidráulicos serão mantidos.\n(Você pode desfazer com Ctrl+Z.)", MB_YESNO) == IDYES
          Limpeza.executar('gerados')
          Painel.enviar_estado if Painel.visivel?
        end
      end
      menu.add_item('Limpar tudo do MAVIC neste arquivo') do
        if UI.messagebox("Remover TUDO que o MAVIC Executivo criou neste arquivo (gerados, cenas, marcações, pontos e tags)?\n\nA geometria do seu projeto não será apagada.\n(Você pode desfazer com Ctrl+Z.)", MB_YESNO) == IDYES
          Limpeza.executar('tudo')
          Painel.enviar_estado if Painel.visivel?
        end
      end
      menu.add_separator
      item_aut = menu.add_item('Atualizar cenas automaticamente') do
        AutoCenas.ligar(!AutoCenas.ligado?)
        Painel.enviar_estado if Painel.visivel?
      end
      menu.set_validation_proc(item_aut) { AutoCenas.ligado? ? MF_CHECKED : MF_UNCHECKED }
      menu.add_separator
      menu.add_item('Verificar atualização') { Atualizador.verificar_manual }
      item_auto = menu.add_item('Atualizar o plugin sozinho') { Atualizador.alternar_auto }
      menu.set_validation_proc(item_auto) { Atualizador.auto? ? MF_CHECKED : MF_UNCHECKED }
      menu.add_separator
      item_sair = menu.add_item('Sair da conta') { Login.sair }
      menu.set_validation_proc(item_sair) { Sessao.logado? ? MF_ENABLED : MF_GRAYED }

      cmd = UI::Command.new('MAVIC Executivo') { Painel.abrir }
      icone = Sketchup.platform == :platform_win ? 'painel.svg' : 'painel.png'
      cmd.small_icon = File.join(PASTA, 'icones', icone)
      cmd.large_icon = File.join(PASTA, 'icones', icone)
      cmd.tooltip = 'MAVIC Executivo'
      cmd.status_bar_text = 'MAVIC Executivo: pontos hidráulicos, elétricos, marcenaria e caderno no LayOut'

      tb = UI::Toolbar.new('MAVIC Executivo')
      tb.add_item(cmd)
      tb.restore

      Bolinhas.aplicar(Sketchup.active_model)
      AutoCenas.iniciar
      Atualizador.iniciar

      file_loaded(__FILE__)
    end
  end
end
