# frozen_string_literal: true

module API
  module Entities
    module Security
      module DependencyFirewall
        class CachedPackageFinding < Grape::Entity
          expose :ecosystem, documentation: { type: 'String', example: 'npm' }
          expose :name, documentation: { type: 'String', example: 'lodash' }
          expose :version, documentation: { type: 'String', example: '4.17.21' }
          expose :outcome, documentation: { type: 'String', example: 'blocked', values: %w[warned blocked] }
          expose :reason, documentation: { type: 'String',
                                           example: "Package 'lodash' violates 'deny-mit' policy" }
        end
      end
    end
  end
end
