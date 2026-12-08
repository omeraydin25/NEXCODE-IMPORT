# frozen_string_literal: true

module EE
  module AbilityPrepend
    extend ActiveSupport::Concern

    class_methods do
      def users_that_can_read_project(users, project)
        preload_namespace_bans(users)
        super
      end

      def users_that_can_read_group(users, group)
        preload_namespace_bans(users)
        super
      end

      private

      def preload_namespace_bans(users)
        ActiveRecord::Associations::Preloader.new(records: users, associations: { namespace_bans: :namespace }).call
      end
    end
  end
end
