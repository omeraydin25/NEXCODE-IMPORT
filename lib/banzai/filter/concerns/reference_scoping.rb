# frozen_string_literal: true

module Banzai
  module Filter
    module Concerns
      module ReferenceScoping
        include ReferenceResolving

        def call
          reference_resolver.resolving { super }
        end
      end
    end
  end
end
