# frozen_string_literal: true

module Ai
  module ModelSelection
    module AutoRouting
      def self.enabled?(user, namespace:)
        return false unless Feature.enabled?(:duo_developer_model_routing, user)
        return false unless feature_preview_enabled?(namespace)

        auto_model_routing_enabled?(namespace)
      end

      def self.feature_preview_enabled?(namespace)
        if ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
          return !!namespace&.root_ancestor&.duo_beta_flows_enabled?
        end

        ::Gitlab::CurrentSettings.instance_level_ai_beta_features_enabled?
      end
      private_class_method :feature_preview_enabled?

      def self.auto_model_routing_enabled?(namespace)
        if ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
          return false unless namespace

          return !!namespace.root_ancestor.ai_settings.auto_model_routing_enabled
        end

        !!::Gitlab::CurrentSettings.auto_model_routing_enabled
      end
      private_class_method :auto_model_routing_enabled?
    end
  end
end
