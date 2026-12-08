# frozen_string_literal: true

# rubocop:disable Gitlab/BoundedContexts -- the PermissionTypes::Organization already exists in CE, this is just the EE extension
module EE
  module Types
    module PermissionTypes
      module Organization
        extend ActiveSupport::Concern

        prepended do
          ability_field :read_ci_cd_analytics,
            experiment: { milestone: '19.7' }

          ability_field :read_cycle_analytics,
            experiment: { milestone: '19.7' }

          ability_field :read_dora4_analytics,
            experiment: { milestone: '19.7' }

          ability_field :read_pro_ai_analytics,
            experiment: { milestone: '19.7' }
        end
      end
    end
  end
end
# rubocop:enable Gitlab/BoundedContexts
