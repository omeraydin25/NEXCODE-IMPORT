# frozen_string_literal: true

module Workforce
  module IdentityMatching
    # The human members of a tenant and their confirmed emails, read once per run. Emails stay in memory and
    # are never stored or logged.
    class TenantUsers
      BATCH_SIZE = Workforce::UserLookup::BATCH_SIZE

      # @return [Set<Integer>]
      attr_reader :user_ids
      # @return [Hash{String => Integer}] lowercase email to user ID
      attr_reader :user_id_by_email

      # @param root_group [Group]
      def initialize(root_group)
        @user_ids = Set.new
        @user_id_by_email = {}

        Workforce::UserLookup.tenant_member_ids(root_group).each_slice(BATCH_SIZE) do |member_ids|
          human_ids, emails = Workforce::UserLookup.human_users_with_confirmed_emails(member_ids)
          user_ids.merge(human_ids)
          user_id_by_email.merge!(emails)
        end
      end
    end
  end
end
