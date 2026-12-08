# frozen_string_literal: true

module EE
  module API
    module Entities
      module Clusters
        module Agent
          extend ActiveSupport::Concern

          prepended do
            expose :is_receptive, documentation: { type: 'Boolean', desc: 'If `true`, the agent is a receptive agent.' }
          end
        end
      end
    end
  end
end
