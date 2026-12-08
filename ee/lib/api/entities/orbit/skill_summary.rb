# frozen_string_literal: true

module API
  module Entities
    module Orbit
      class SkillSummary < Grape::Entity
        expose(:name, documentation: {
          type: 'String', example: 'orbit',
          desc: 'Skill name.'
        }) { |skill| skill['name'] }
        expose(:version, documentation: {
          type: 'String', example: '0.29.0',
          desc: 'Skill version from the manifest.'
        }) { |skill| skill['version'] }
        expose(:compatibility, documentation: {
          type: 'String', example: 'Orbit CLI',
          desc: 'Environment requirements from the skill manifest.'
        }) do |skill|
          skill['compatibility']
        end
        expose(:description, documentation: {
          type: 'String', example: 'Use the glab orbit CLI.',
          desc: 'Description from the skill manifest.'
        }) do |skill|
          skill['description']
        end
      end
    end
  end
end
