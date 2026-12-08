# frozen_string_literal: true

module Workforce
  module IdentityMatching
    # Proposes the tenant user whose confirmed primary or secondary email is the person's work email.
    class ConfirmedEmailStrategy
      # @param people [Array<Workforce::Sync::Normalizer::Person>]
      # @param tenant_users [Workforce::IdentityMatching::TenantUsers]
      # @return [Hash{String => Integer}] `{ external_xid => user_id }`
      def call(people, tenant_users)
        people.each_with_object({}) do |person, matches|
          user_id = person.email && tenant_users.user_id_by_email[person.email]
          matches[person.external_xid] = user_id if user_id
        end
      end
    end
  end
end
