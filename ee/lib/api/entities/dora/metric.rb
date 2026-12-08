# frozen_string_literal: true

module API
  module Entities
    module Dora
      class Metric < Grape::Entity
        expose :date, documentation: { type: 'Date', example: '2021-03-01', nullable: true }
        expose :value, documentation: { type: 'Float', example: 3, nullable: true }
      end
    end
  end
end
