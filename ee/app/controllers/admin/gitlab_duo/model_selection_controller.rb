# frozen_string_literal: true

module Admin
  module GitlabDuo
    class ModelSelectionController < Admin::ApplicationController
      feature_category :"self-hosted_models"
      urgency :low

      before_action :authorize_feature!
      before_action :authorize_model_management!

      def index; end

      private

      def authorize_feature!
        return render_404 if saas?
        return if can_any?(current_user, %i[read_ai_self_hosted_model read_model_selection])

        render_404
      end

      def authorize_model_management!
        vueroute = params.permit(:vueroute)[:vueroute]

        if vueroute&.start_with?('models/new')
          render_404 unless can?(current_user, :create_ai_self_hosted_model)
        elsif vueroute&.match?(%r{\Amodels/\d+/edit\z})
          render_404 unless can?(current_user, :update_ai_self_hosted_model)
        end
      end

      def saas?
        ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
      end
    end
  end
end
