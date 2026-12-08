# frozen_string_literal: true

module RuboCop
  module Cop
    module Gitlab
      # Flags domain code in the `lib/` directories this cop is scoped to. Domain code models GitLab's own
      # product and belongs under `app/`. `lib/` is for generic code that could be extracted into a gem.
      #
      # `Include` lists the directories to check, such as `lib/onboarding/`. Zeitwerk maps each of them
      # to the namespace it defines, so the path is enough to tell what the file contains.
      #
      # @example
      #   # bad
      #   # lib/onboarding/feature_library/catalog.rb
      #   module Onboarding
      #     module FeatureLibrary
      #       class Catalog
      #       end
      #     end
      #   end
      #
      #   # good
      #   # app/models/onboarding/feature_library/catalog.rb
      #   module Onboarding
      #     module FeatureLibrary
      #       class Catalog
      #       end
      #     end
      #   end
      class DomainCodeInLib < RuboCop::Cop::Base
        MSG = 'Define domain code under `app/` or `ee/app/`, not `lib/`. ' \
          'See https://gitlab.com/gitlab-org/gitlab/-/work_items/640120.'

        # @note Flags the first definition, so an inline `rubocop:disable` around it can allow an exception.
        def on_new_investigation
          definition = processed_source.ast&.each_node(:module, :class)&.first
          add_offense(definition.loc.name) if definition
        end
      end
    end
  end
end
