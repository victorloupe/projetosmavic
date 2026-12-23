# encoding: UTF-8
# MAVIC Executivo - pontos hidráulicos, elétricos e executivo de marcenaria
# Autor: Victor Lourenço - MAVIC Arquitetura e Engenharia

require 'sketchup.rb'
require 'extensions.rb'

module MAVIC
  module Executivo
    PLUGIN_ID = 'mavic_executivo'.freeze
    VERSION   = '0.28.10'.freeze

    unless file_loaded?(__FILE__)
      ext = SketchupExtension.new('MAVIC Executivo', File.join(PLUGIN_ID, 'main'))
      ext.description = 'Pontos hidráulicos e elétricos com alturas e executivo de marcenaria.'
      ext.version     = VERSION
      ext.creator     = 'Victor Lourenço - MAVIC Arquitetura e Engenharia'
      ext.copyright   = '2026 MAVIC Arquitetura e Engenharia'
      Sketchup.register_extension(ext, true)
      file_loaded(__FILE__)
    end
  end
end
