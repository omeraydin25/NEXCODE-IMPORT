# frozen_string_literal: true

module Groups
  module Observability
    class BaseController < Groups::ApplicationController
      before_action :authenticate_user!
      before_action :authorize_request_access!

      feature_category :observability
      urgency :low

      private

      def observability_setting
        ::Observability::GroupO11ySetting.observability_setting_for(group)
      end
      strong_memoize_attr :observability_setting

      def feature_flag_group
        return group if observability_setting.nil? || observability_setting.group_id == group.id

        observability_setting.group
      end

      def authorize_request_access!
        return render_404 unless ::Feature.enabled?(:observability_sass_features, feature_flag_group)

        return if Ability.allowed?(current_user, :create_observability_access_request, group)

        render_404
      end
    end
  end
end
