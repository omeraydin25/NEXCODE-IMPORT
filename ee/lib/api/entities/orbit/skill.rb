# frozen_string_literal: true

module API
  module Entities
    module Orbit
      class Skill < Grape::Entity
        expose(:name, documentation: {
          type: 'String', example: 'orbit',
          desc: 'Skill name.'
        }) { |skill| skill['name'] }
        expose(:version, documentation: {
          type: 'String', example: '0.29.0',
          desc: 'Skill version.'
        }) { |skill| skill['version'] }
        expose(:compatibility, documentation: {
          type: 'String', example: 'Orbit CLI',
          desc: 'Environment requirements from the skill manifest.'
        }) do |skill|
          skill['compatibility']
        end
        expose(:server_version, documentation: {
          type: 'String', example: '0.31.0',
          desc: 'Version of the deployed Orbit service.'
        }) do |skill|
          skill['server_version']
        end
        expose :files, using: ::API::Entities::Orbit::SkillFile, documentation: {
          type: '::API::Entities::Orbit::SkillFile', is_array: true,
          desc: 'Files in the skill tree.'
        } do |skill|
          skill['files']
        end
      end
    end
  end
end
