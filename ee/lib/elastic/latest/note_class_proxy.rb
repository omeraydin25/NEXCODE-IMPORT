# frozen_string_literal: true

module Elastic
  module Latest
    class NoteClassProxy < ApplicationClassProxy
      extend ::Gitlab::Utils::Override

      NOTEABLE_TYPE_TO_FEATURE = {
        Issue: :issues,
        MergeRequest: :merge_requests,
        Snippet: :snippets,
        Commit: :repository
      }.freeze

      def es_type
        'note'
      end

      def elastic_search(query, options: {})
        search(::Search::Elastic::NoteQueryBuilder.build(query: query, options: options), options)
      end

      # rubocop: disable CodeReuse/ActiveRecord
      def preload_indexing_data(relation)
        preloaded_data = relation
          .includes(:author,
            noteable: [:assignees, :namespace, :group, { project: :namespace, target_project: :namespace }],
            project: [
              :project_feature, :route,
              { namespace: %i[namespace_settings namespace_settings_with_ancestors_inherited_settings] }
            ]
          )

        project_notes, namespace_notes = preloaded_data.partition(&:for_project_noteable?)

        projects = project_notes.filter_map { |n| n.noteable&.try(:project) || n.noteable&.try(:target_project) }.uniq
        namespaces = namespace_notes.filter_map { |n| n.noteable&.try(:namespace) }.uniq

        ::Namespaces::Preloaders::ProjectRootAncestorPreloader.new(projects).execute
        ::Namespaces::Preloaders::NamespaceRootAncestorPreloader.new(namespaces).execute

        preloaded_data
      end
      # rubocop: enable CodeReuse/ActiveRecord
    end
  end
end
