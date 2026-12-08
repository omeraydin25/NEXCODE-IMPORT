# frozen_string_literal: true

require_relative '../../tooling/danger/pipeline_config'

module Danger
  class PipelineConfig < ::Danger::Plugin
    include Tooling::Danger::PipelineConfig
  end
end
