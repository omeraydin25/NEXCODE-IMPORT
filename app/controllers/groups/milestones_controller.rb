# frozen_string_literal: true

class Groups::MilestonesController < Groups::ApplicationController
  include MilestoneActions

  before_action :milestone, only: [:edit, :show, :update, :issues, :merge_requests, :participants, :labels, :destroy]
  before_action :authorize_create_milestone!, only: [:new, :create]
  before_action :authorize_update_milestone!, only: [:edit, :update]
  before_action :authorize_delete_milestone!, only: :destroy

  feature_category :team_planning
  urgency :low

  def index
    respond_to do |format|
      format.html do
        @milestone_states = Milestone.states_count(group_projects_with_access, [group])
        @milestones = milestones.page(milestones_finder_params[:page])
      end
      format.json do
        render json: milestones.to_json(only: [:id, :title, :due_date], methods: :name)
      end
    end
  end

  def new
    @noteable = @milestone = Milestone.new
  end

  def create
    @milestone = Milestones::CreateService.new(group, current_user, milestone_params).execute

    if @milestone.persisted?
      redirect_to milestone_path(@milestone)
    else
      render "new"
    end
  end

  def show; end

  def edit; end

  def update
    Milestones::UpdateService.new(@milestone.parent, current_user, milestone_params).execute(@milestone)

    respond_to do |format|
      format.html do
        if @milestone.valid?
          redirect_to milestone_path(@milestone)
        else
          render :edit
        end
      end

      format.json do
        if @milestone.valid?
          head :no_content
        else
          render json: { errors: @milestone.errors.full_messages }, status: :unprocessable_entity
        end
      end
    end
  rescue ActiveRecord::StaleObjectError
    respond_to do |format|
      format.html do
        @conflict = true
        render :edit
      end

      format.json do
        render json: {
          errors: [
            format(
              _("Someone edited this %{model_name} at the same time you did. " \
                "Please refresh your browser and make sure your changes will not unintentionally remove theirs."),
              model_name: _('milestone')
            )
          ]
        }, status: :conflict
      end
    end
  end

  def destroy
    Milestones::DestroyService.new(group, current_user).execute(@milestone)

    flash[:toast] = _('Milestone deleted.')

    respond_to do |format|
      format.html { redirect_to group_milestones_path(group), status: :see_other }
      format.json { render json: { redirect_url: group_milestones_path(group) } }
    end
  end

  private

  def authorize_create_milestone!
    render_404 unless can?(current_user, :create_milestone, group)
  end

  def authorize_update_milestone!
    render_404 unless can?(current_user, :update_milestone, group)
  end

  def authorize_delete_milestone!
    render_404 unless can?(current_user, :delete_milestone, group)
  end

  def milestone_params
    params.require(:milestone)
    .permit(
      :description,
      :due_date,
      :lock_version,
      :start_date,
      :state_event,
      :title
    )
  end

  def milestones
    MilestonesFinder.new(search_params).execute
  end

  def milestone
    @noteable = @milestone ||= group.milestones.find_by_iid(milestones_finder_params[:id])

    render_404 unless @milestone
  end

  def search_params
    groups = request.format.json? ? group_ids(include_ancestors: true) : group_ids

    @sort = milestones_finder_params[:sort] || 'due_date_asc'
    params.permit(:state, :search_title).merge(sort: @sort, group_ids: groups, project_ids: group_projects_with_access)
  end

  def milestones_finder_params
    params.permit(:id, :page, :sort)
  end

  # @note One relation per source instead of GroupProjectsFinder's UNION, which PostgreSQL can't
  #   flatten inside `project_id IN (...)`. Projects in the group's tree are left out of the shared
  #   relation so none is listed twice. See Milestone.for_projects_and_groups.
  # @return [Array<ActiveRecord::Relation>]
  def group_projects_with_access
    own = projects_finder(exclude_shared: true)
    shared = projects_finder(only_shared: true).outside_group_and_its_subgroups(group)

    [own, shared].map { |projects| projects.with_issues_or_mrs_available_for_user(current_user).without_order }
  end

  def projects_finder(source)
    GroupProjectsFinder.new(
      group: group,
      current_user: current_user,
      options: source.merge(include_subgroups: true)
    ).execute
  end

  def group_ids(include_ancestors: false)
    if include_ancestors
      group.self_and_hierarchy.public_or_visible_to_user(current_user).select(:id)
    else
      group.self_and_descendants.public_or_visible_to_user(current_user).select(:id)
    end
  end
end

Groups::MilestonesController.prepend_mod_with('Groups::MilestonesController')
