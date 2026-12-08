# frozen_string_literal: true

module Projects
  class SavedViewsController < Projects::ApplicationController
    before_action :authenticate_user!

    feature_category :planning_views

    before_action do
      push_force_frontend_feature_flag(:glql_load_on_click, Banzai::FeatureFlags.glql_load_on_click_enabled?(project))
      push_force_frontend_feature_flag(:planning_view_boards,
        Feature.enabled?(:planning_view_boards, current_user) ||
          Feature.enabled?(:planning_view_boards_group, project.root_ancestor))
      push_force_frontend_feature_flag(:planning_view_boards_group,
        Feature.enabled?(:planning_view_boards_group, project.root_ancestor))
      push_frontend_feature_flag(:planning_view_board_ai_sessions, current_user)
      push_frontend_feature_flag(:work_item_board_total_weight, project.root_ancestor)
      push_frontend_feature_flag(:planning_view_table, current_user)
      push_frontend_feature_flag(:work_item_inline_comments, project.root_ancestor)
    end

    def show
      render 'projects/work_items/index'
    end
  end
end
