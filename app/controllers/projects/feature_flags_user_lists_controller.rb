# frozen_string_literal: true

class Projects::FeatureFlagsUserListsController < Projects::ApplicationController
  before_action :authorize_read_feature_flag_user_list!, only: [:index, :show]
  before_action :authorize_create_feature_flag_user_list!, only: :new
  before_action :authorize_update_feature_flag_user_list!, only: :edit
  before_action :user_list, only: [:edit, :show]

  feature_category :feature_flags
  urgency :low

  def index; end

  def new; end

  def edit; end

  def show; end

  private

  def user_list
    @user_list = project.operations_feature_flags_user_lists.find_by_iid!(user_list_params[:iid])
  end

  def user_list_params
    params.permit(:iid)
  end
end
