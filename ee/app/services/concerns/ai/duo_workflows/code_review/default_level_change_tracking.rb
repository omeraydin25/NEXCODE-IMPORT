# frozen_string_literal: true

module Ai
  module DuoWorkflows
    module CodeReview
      module DefaultLevelChangeTracking
        private

        def track_duo_code_review_default_level_changed(settings, scope, **context)
          return unless settings.saved_change_to_duo_code_review_default_depth?

          old_level, new_level = settings.saved_change_to_duo_code_review_default_depth
          # Only group settings can be NULL, which means the group uses the level it inherits.
          if old_level.nil? || new_level.nil?
            inherited_level = inherited_duo_code_review_default_level(settings)
            old_level ||= inherited_level
            new_level ||= inherited_level
          end

          return if old_level == new_level

          track_internal_event(
            'duo_code_review_default_level_changed',
            user: current_user,
            **context,
            additional_properties: { label: new_level, property: scope }
          )
        end

        def inherited_duo_code_review_default_level(settings)
          parent = settings.namespace.parent
          return ::Gitlab::CurrentSettings.duo_code_review_default_depth unless parent

          parent.namespace_settings.duo_code_review_default_depth
        end
      end
    end
  end
end
