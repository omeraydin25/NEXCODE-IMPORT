# frozen_string_literal: true

require_relative '../../tooling/danger/api_entities'

module Danger
  class ApiEntities < ::Danger::Plugin
    # Put the helper code somewhere it can be tested
    include Tooling::Danger::ApiEntities
  end
end
