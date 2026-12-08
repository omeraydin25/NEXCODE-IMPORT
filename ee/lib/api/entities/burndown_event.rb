# frozen_string_literal: true

module API
  module Entities
    class BurndownEvent < Grape::Entity
      expose :created_at, documentation: { type: 'DateTime', example: '2021-03-01T10:00:00.000Z' }
      expose :weight, documentation: { type: 'Integer', example: 2, nullable: true }
      expose :action, documentation: { type: 'String', example: 'created' }
    end
  end
end
