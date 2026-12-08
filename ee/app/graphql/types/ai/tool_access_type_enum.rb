# frozen_string_literal: true

module Types
  module Ai
    class ToolAccessTypeEnum < BaseEnum
      graphql_name 'AiToolAccessType'
      description 'Access type of an AI tool rule'

      value 'WEB_ACCESS', value: :web_access, description: 'Web surface access.'
      value 'LOCAL_ACCESS', value: :local_access, description: 'Local or IDE surface access.'
      value 'BACKGROUND_ACCESS', value: :background_access, description: 'Background-flow surface access.'
      value 'EXTERNAL_SURFACE_ACCESS', value: :messaging_access,
        experiment: { milestone: '19.7' },
        description: 'External surfaces for GitLab Duo access, such as GitLab Duo in Slack.'
    end
  end
end
