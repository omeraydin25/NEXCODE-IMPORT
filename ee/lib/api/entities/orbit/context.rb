# frozen_string_literal: true

module API
  module Entities
    module Orbit
      class Context < Grape::Entity
        expose :version,
          documentation: { type: 'String', example: '1.4.0', desc: 'Response contract version.' }
        expose :entities, using: ::API::Entities::Orbit::ContextEntity,
          documentation: { is_array: true, desc: 'One entry for the one token sent.' }
      end
    end
  end
end
