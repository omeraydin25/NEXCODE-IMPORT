# frozen_string_literal: true

module EE
  module API
    module Helpers
      module AwardEmoji
        extend ActiveSupport::Concern
        extend ::Gitlab::Utils::Override

        class_methods do
          extend ::Gitlab::Utils::Override

          override :awardables
          def awardables
            super.concat([
              {
                type: 'epic', resource: :groups, find_by: :iid, feature_category: :portfolio_management,
                tier: :premium
              }
            ])
          end

          override :awardable_id_desc
          def awardable_id_desc
            'ID (`iid` for merge requests/issues/epics, `id` for snippets) of an awardable.'
          end
        end

        # rubocop: disable CodeReuse/ActiveRecord
        override :awardable
        def awardable
          super

          @awardable ||= # rubocop:disable Gitlab/ModuleWithInstanceVariables
            (user_group.epics.find_by!(iid: params[:epic_iid]) if params.include?(:epic_iid))
        end
        # rubocop: enable CodeReuse/ActiveRecord
      end
    end
  end
end
