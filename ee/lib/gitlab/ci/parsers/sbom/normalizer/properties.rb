# frozen_string_literal: true

module Gitlab
  module Ci
    module Parsers
      module Sbom
        class Normalizer
          module Properties
            # @note The values come in the order the component lists the properties. A property without a value is
            #   left out.
            def self.values(component_data)
              Array(component_data['properties'])
                .select { |property| yield(property['name'].to_s) }
                .filter_map { |property| property['value'] }
            end
          end
        end
      end
    end
  end
end
