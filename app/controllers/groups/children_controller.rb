# frozen_string_literal: true

module Groups
  class ChildrenController < Groups::ApplicationController
    include Gitlab::Utils::StrongMemoize
    include RendersMemberAccess
    extend ::Gitlab::Utils::Override

    before_action :validate_per_page

    skip_cross_project_access_check :index

    feature_category :groups_and_projects

    # TODO: Set to higher urgency after resolving https://gitlab.com/gitlab-org/gitlab/-/issues/331494
    urgency :low, [:index]

    def index
      return render_404 if parent.nil?

      respond_to do |format|
        format.json do
          serializer = GroupChildSerializer
            .new(current_user: current_user)
            .with_pagination(request, response)

          serializer.expand_hierarchy(parent) if expand_hierarchy?

          render json: serializer.represent(children, {
            upto_preloaded_ancestors_only: expand_inactive_hierarchy?
          })
        end
      end
    end

    private

    override :has_project_list?
    def has_project_list?
      true
    end

    def parent_id_param
      params.permit(:parent_id)[:parent_id]
    end

    def per_page_params
      params.permit(:per_page)
    end
    strong_memoize_attr :per_page_params

    def parent
      parent_id = parent_id_param
      return @group unless parent_id.present?

      GroupFinder.new(current_user).execute(id: parent_id)
    end
    strong_memoize_attr :parent

    def children
      descendants = GroupDescendantsFinder.new(
        current_user: current_user,
        parent_group: parent,
        params: descendants_params
      ).execute

      projects = descendants.select { |child| child.is_a?(Project) }
      preload_max_member_access_for_collection(Project, projects)
      preload_project_policy_data(projects)

      descendants
    end
    strong_memoize_attr :children

    def preload_project_policy_data(projects)
      return if projects.empty?

      Preloaders::ProjectPolicyPreloader.new(projects, current_user).execute
      return unless current_user

      # Only Project#member reads this association here, so it holds the current user's row alone.
      ActiveRecord::Associations::Preloader.new(
        records: projects,
        associations: :project_members,
        scope: ProjectMember.with_user(current_user)
      ).call

      # ProjectMemberPolicy reads both (ProjectMember#project is `source`), so reuse the loaded records.
      ActiveRecord::Associations::Preloader.new(
        records: projects.flat_map(&:project_members),
        associations: [:source, :user],
        available_records: [*projects, current_user]
      ).call
    end

    def descendants_params
      safe_params.merge(
        sort: safe_params[:sort] || @group_projects_sort,
        active: Gitlab::Utils.to_boolean(safe_params[:active]),
        archived: Gitlab::Utils.to_boolean(safe_params[:archived], default: safe_params[:archived]),
        not_aimed_for_deletion: Gitlab::Utils.to_boolean(safe_params[:not_aimed_for_deletion])
      ).compact
    end
    strong_memoize_attr :descendants_params

    def expand_inactive_hierarchy?
      descendants_params[:active] == false
    end

    def expand_hierarchy?
      descendants_params[:filter] || expand_inactive_hierarchy?
    end

    def validate_per_page
      return unless per_page_params.key?(:per_page)

      per_page = begin
        Integer(per_page_params[:per_page])
      rescue ArgumentError, TypeError
        0
      end

      respond_to do |format|
        format.json do
          render status: :bad_request, json: { message: 'per_page does not have a valid value' } if per_page < 1
        end
      end
    end
  end
end
