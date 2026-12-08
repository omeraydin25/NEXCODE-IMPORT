# frozen_string_literal: true

module Ai
  module Catalog
    # Preloads what `Ai::Catalog::ItemPolicy` reads before the item types authorize each node.
    module ItemPolicyPreloading
      extend ActiveSupport::Concern

      included do
        # Public items are readable without loading their project, so preloading them only adds queries.
        before_connection_authorization do |items, current_user|
          ::Ai::Catalog::Preloaders::ItemPolicyPreloader.new(items.reject(&:visibility_public?), current_user).execute
        end
      end
    end
  end
end
