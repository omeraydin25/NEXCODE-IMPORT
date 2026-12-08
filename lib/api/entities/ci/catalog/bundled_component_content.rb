# frozen_string_literal: true

module API
  module Entities
    module Ci
      module Catalog
        class BundledComponentContent < BundledComponent
          expose :spec, documentation: { type: 'Hash', example: { inputs: { stage: { default: 'test' } } } }
          expose :content,
            documentation: { type: 'String', example: '{"format_version":1}' } do |_component, options|
            options[:content]
          end
        end
      end
    end
  end
end
