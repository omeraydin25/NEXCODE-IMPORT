# frozen_string_literal: true

module Gitlab
  module Graphql
    # Class-level `feature_category` declaration for GraphQL types, interfaces,
    # resolvers, and mutations. Extend a class (or an interface's
    # `definition_methods`) with this module.
    module FeatureCategory
      # rubocop:disable Gitlab/ModuleWithInstanceVariables -- extended onto classes, so this is class-level DSL state
      # @param name [Symbol, String, nil] sets the category when given
      # @return [String, nil] the category declared on this class or its nearest ancestor
      def feature_category(name = nil)
        @feature_category = name.to_s if name

        @feature_category || inherited_feature_category
      end
      # rubocop:enable Gitlab/ModuleWithInstanceVariables

      private

      # @note Interfaces are modules, so they have no superclass to inherit from.
      # @return [String, nil]
      def inherited_feature_category
        return unless respond_to?(:superclass)

        superclass.try(:feature_category)
      end
    end
  end
end
