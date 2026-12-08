# frozen_string_literal: true

module Projects
  class FeatureFlagIssuesController < Projects::ApplicationController
    include IssuableLinks

    # rubocop:disable Rails/LexicallyScopedActionFilter -- actions are defined in IssuableLinks
    before_action :authorize_read_feature_flag_issue_link!, only: :index
    before_action :authorize_create_feature_flag_issue_link!, only: :create
    before_action :authorize_delete_feature_flag_issue_link!, only: :destroy
    # rubocop:enable Rails/LexicallyScopedActionFilter

    feature_category :feature_flags
    urgency :low

    private

    def create_service
      ::FeatureFlagIssues::CreateService.new(feature_flag, current_user, create_params)
    end

    def list_service
      ::FeatureFlagIssues::ListService.new(feature_flag, current_user)
    end

    def destroy_service
      ::FeatureFlagIssues::DestroyService.new(link, current_user)
    end

    def link
      @link ||= ::FeatureFlagIssue.find(permitted_params[:id])
    end

    def feature_flag
      project.operations_feature_flags.find_by_iid(permitted_params[:feature_flag_iid])
    end

    def permitted_params
      params.permit(:id, :feature_flag_iid)
    end
  end
end
