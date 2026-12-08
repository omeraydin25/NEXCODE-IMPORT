# frozen_string_literal: true

class Groups::PushRulesController < Groups::ApplicationController
  include Gitlab::Utils::StrongMemoize

  layout 'group'

  before_action :push_rule
  before_action :authorize_create_push_rule!, unless: -> { push_rule.persisted? }
  before_action :authorize_update_push_rule!, if: -> { push_rule.persisted? }

  respond_to :html

  feature_category :repository_services

  def update
    service_response = PushRules::CreateOrUpdateService
      .new(container: group, current_user: current_user, params: push_rule_params)
      .execute

    if service_response.success?
      flash[:notice] = _('Push rule updated successfully.')
    else
      flash[:alert] = service_response.message
    end

    redirect_to group_settings_repository_path(group, anchor: 'js-push-rules')
  end

  private

  def push_rule_params
    allowed_fields = %i[deny_delete_tag commit_message_regex commit_message_negative_regex
      branch_name_regex author_email_regex
      member_check file_name_regex max_file_size prevent_secrets]

    allowed_fields << :reject_unsigned_commits if can?(current_user, :change_reject_unsigned_commits, group)

    allowed_fields << :commit_committer_check if can?(current_user, :change_commit_committer_check, group)

    allowed_fields << :commit_committer_name_check if can?(current_user, :change_commit_committer_name_check, group)

    allowed_fields << :reject_non_dco_commits if can?(current_user, :change_reject_non_dco_commits, group)

    params.require(:push_rule).permit(allowed_fields)
  end

  def push_rule
    strong_memoize(:push_rule) do
      GroupPushRuleFinder.new(group).execute || group.build_group_push_rule
    end
  end

  def authorize_create_push_rule!
    render_404 unless can?(current_user, :create_push_rule, group)
  end

  def authorize_update_push_rule!
    render_404 unless can?(current_user, :update_push_rule, group)
  end
end
