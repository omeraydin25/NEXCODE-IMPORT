# frozen_string_literal: true

module Govern
  module PolicyEngine
    class ToolCallContext
      SCHEMA_VERSION = '1-0-0'
      FACETS = %w[command file mcp other].freeze
      FACETS_WITH_OBJECT = %w[command file mcp].freeze

      def self.build(project:, trigger:, actor:, tool_call:)
        new(project: project, trigger: trigger, actor: actor, tool_call: tool_call).build
      end

      def initialize(project:, trigger:, actor:, tool_call:)
        @project = project
        @trigger = trigger
        @actor = actor
        @tool_call = tool_call
      end

      def build
        {
          'schema_version' => SCHEMA_VERSION,
          'evaluated_at' => Time.current.iso8601,
          'trigger' => trigger,
          'actor' => actor && "users/#{actor.id}",
          'organization' => { 'id' => "organizations/#{project.organization_id}" },
          'groups' => group_ancestor_ids,
          'compliance_frameworks' => compliance_framework_ids,
          'project' => {
            'id' => project.id,
            'full_path' => project.full_path,
            'personal' => project.personal?,
            'archived' => project.self_or_ancestors_archived?,
            'namespace_id' => project.namespace_id
          },
          'agent' => tool_call.slice('harness', 'session_id', 'tool_call_id'),
          'tool' => tool_call.fetch('tool')
        }.merge(facet_object).compact
      end

      private

      attr_reader :project, :trigger, :actor, :tool_call

      def facet_object
        facet = tool_call.dig('tool', 'facet')
        return {} unless FACETS_WITH_OBJECT.include?(facet)

        object = tool_call.fetch(facet)
        object = object.merge('path' => cleaned_path(object['path'])) if facet == 'file'

        { facet => object }
      end

      def cleaned_path(path)
        Pathname.new(path).cleanpath.to_s
      end

      def group_ancestor_ids
        project.group ? project.group.self_and_ancestor_ids.sort : []
      end

      def compliance_framework_ids
        project.compliance_management_frameworks.map(&:id).sort
      end
    end
  end
end
