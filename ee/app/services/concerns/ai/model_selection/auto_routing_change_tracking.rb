# frozen_string_literal: true

module Ai
  module ModelSelection
    module AutoRoutingChangeTracking
      private

      # @note `defaulted` separates the value Feature preview writes from an admin's choice,
      #   so defaults are not counted as opt-ins.
      def track_auto_model_routing_setting_changed(settings, scope, defaulted: false, **context)
        return unless settings.saved_change_to_auto_model_routing_enabled?

        track_internal_event(
          'auto_model_routing_setting_changed',
          user: current_user,
          **context,
          additional_properties: {
            label: scope,
            property: defaulted ? 'default_on_feature_preview' : 'explicit',
            value: settings.auto_model_routing_enabled ? 1 : 0
          }
        )
      end
    end
  end
end
