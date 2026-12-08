# frozen_string_literal: true

module API
  module Entities
    module Security
      module DependencyFirewall
        class CachedPackagesEvaluation < Grape::Entity
          expose :outcome, documentation: { type: 'String', example: 'blocked',
                                            values: %w[allowed warned blocked] }
          expose :evaluated, documentation: { type: 'Integer', format: 'int64', example: 42 }
          expose :findings, using: ::API::Entities::Security::DependencyFirewall::CachedPackageFinding,
            documentation: { is_array: true }
        end
      end
    end
  end
end
