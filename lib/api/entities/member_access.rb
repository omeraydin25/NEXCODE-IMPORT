# frozen_string_literal: true

module API
  module Entities
    class MemberAccess < Grape::Entity
      expose :access_level, documentation: { desc: 'Access level of the current user.' }
      expose :notification_level,
        documentation: {
          type: 'Integer', nullable: true, desc: 'Notification level of the current user.'
        } do |member, options|
        ::NotificationSetting.levels[member.notification_setting.level] if member.notification_setting
      end
    end
  end
end
