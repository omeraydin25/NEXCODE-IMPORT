# frozen_string_literal: true

module API
  module Entities
    module Orbit
      class SkillFile < Grape::Entity
        expose(:path, documentation: {
          type: 'String', example: 'SKILL.md',
          desc: 'Normalized path relative to the skill root.'
        }) { |skill_file| skill_file['path'] }
        expose(:sha256, documentation: {
          type: 'String', example: 'abc123',
          desc: 'SHA-256 hash of the file content.'
        }) { |skill_file| skill_file['sha256'] }
        expose(:content, documentation: {
          type: 'String', example: '# Orbit skill',
          desc: 'UTF-8 file content.'
        }) do |skill_file|
          skill_file['content']
        end
      end
    end
  end
end
