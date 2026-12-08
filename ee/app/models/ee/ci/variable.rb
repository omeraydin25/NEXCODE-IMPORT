# frozen_string_literal: true

module EE
  module Ci
    module Variable
      extend ActiveSupport::Concern

      prepended do
        # Variables that can become a project secret: no secret has their key as its name, and the environment scope
        # is `*` or one environment, not a wildcard pattern.
        scope :migratable_to_secrets, ->(secret_names) do
          environment_scope = arel_table[:environment_scope]

          where.not(key: secret_names)
            .where(environment_scope.eq('*').or(environment_scope.does_not_match('%*%', nil, true)))
        end
      end
    end
  end
end
