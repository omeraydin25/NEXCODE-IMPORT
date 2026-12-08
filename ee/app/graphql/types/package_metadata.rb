# frozen_string_literal: true

module Types
  # rubocop: disable Gitlab/BoundedContexts -- this namespace is already established, embedding it deeper into another namespace would make things inconsistent.
  module PackageMetadata
    AI_WORKFLOW_SCOPES = [:api, :read_api, :ai_workflows].freeze
  end
  # rubocop: enable Gitlab/BoundedContexts
end
