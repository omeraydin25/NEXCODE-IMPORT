# frozen_string_literal: true

module Mcp
  module Tools
    module Projects
      class ListProjectsTool < Mcp::Tools::Base::GraphqlTool
        include Mcp::Tools::Concerns::ResourceFinder
        include Mcp::Tools::Concerns::CursorPagination

        ARCHIVED_DEFAULT = 'exclude'
        DEFAULT_MIN_ACCESS_LEVEL = 'GUEST'

        register_version VERSIONS[:v0_1_0], {
          graphql_operation: load_graphql('projects/list_projects.query.graphql')
        }

        def governed_containers
          [group]
        end

        def build_variables
          archived_state = params[:archived] || ARCHIVED_DEFAULT
          group_path = group_full_path

          {
            search: params[:search],
            namespaceFullPath: use_group_branch? ? nil : group_path,
            groupFullPath: use_group_branch? ? group_path : '',
            visibilityLevel: params[:visibility],
            archived: archived_state.upcase,
            includeArchived: archived_state != 'exclude',
            archivedOnly: archived_state == 'only',
            minAccessLevel: effective_min_access_level,
            useGroupBranch: use_group_branch?,
            first: paginated_first,
            after: params[:after]
          }.compact
        end

        private

        def group_full_path
          group&.full_path
        end

        def group
          find_parent_by_id_or_path!(:group, params[:group_id]) if params[:group_id].present?
        end

        # @note Query.projects can't traverse subgroups, so group_id alone uses Group.projects.
        #   That resolver has no access-level or visibility argument, so those filters use Query.projects.
        def use_group_branch?
          params[:group_id].present? && params[:min_access_level].blank? && params[:visibility].blank?
        end

        # Replicates the old "defaults to your own projects" behavior: without
        # group_id, an unset min_access_level floors at guest so a bare call or a
        # search doesn't scan every project on the instance. With group_id, an
        # unset min_access_level leaves the listing unrestricted (matches
        # Group.projects, which has no access-level concept at all).
        def effective_min_access_level
          return params[:min_access_level].upcase if params[:min_access_level].present?
          return DEFAULT_MIN_ACCESS_LEVEL if params[:group_id].blank?

          nil
        end

        def process_result(result)
          processed_result = super
          return processed_result if processed_result[:isError]

          projects = extract_projects(processed_result[:structuredContent])
          return ::Mcp::Tools::Base::Response.error('Operation returned no data') unless projects

          # Unwrap GIDs to numeric IDs so the output chains directly back into
          # project_id inputs, matching the get_project/list_groups convention.
          projects['nodes']&.each do |node|
            node['id'] = ::GlobalID.parse(node['id']).model_id.to_i
          end

          projects = projects.merge('subgroupsIncluded' => use_group_branch?) if params[:group_id].present?

          formatted_content = [{ type: 'text', text: Gitlab::Json.dump(projects) }]
          ::Mcp::Tools::Base::Response.success(formatted_content, projects)
        end

        def extract_projects(structured_content)
          return structured_content unless use_group_branch?

          structured_content&.dig('projects')
        end
      end
    end
  end
end
