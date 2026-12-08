# frozen_string_literal: true

module Workforce
  # The user queries of identity matching. They read the tenant's members once per run, so the cost grows with
  # the tenant, not with who is in the HR report, and no email is ever part of a query.
  module UserLookup
    module_function

    BATCH_SIZE = 1_000
    # Every namespace under a root group is a group or a project namespace. Batching each type separately
    # follows the (traversal_ids[1], type, id) index.
    TENANT_NAMESPACE_TYPES = [Group.sti_name, Namespaces::ProjectNamespace.sti_name].freeze

    # @note Members of the root group, its subgroups or its projects, without access requests or invites.
    #   Bots are left in, and removed by human_users_with_confirmed_emails.
    # @param root_group [Group]
    # @return [Set<Integer>]
    def tenant_member_ids(root_group)
      TENANT_NAMESPACE_TYPES.each_with_object(Set.new) do |type, member_ids|
        Namespace.by_root_id(root_group.id).where(type: type).each_batch(of: BATCH_SIZE) do |namespaces|
          # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- the members of at most BATCH_SIZE namespaces, sent
          # on in slices of BATCH_SIZE
          member_ids.merge(
            Member.without_invites_and_requests(minimal_access: true)
              .where(member_namespace_id: namespaces.select(:id)).distinct.pluck(:user_id)
          )
          # rubocop:enable Database/AvoidUsingPluckWithoutLimit
        end
      end
    end

    # @param user_ids [Array<Integer>] at most BATCH_SIZE
    # @return [Array(Array<Integer>, Hash{String => Integer})] the human users among them, and the user ID of
    #   each confirmed primary or secondary email of those users, lowercase
    def human_users_with_confirmed_emails(user_ids)
      humans = User.human.id_in(user_ids).limit(user_ids.size).pluck(:id, :email, :confirmed_at)
      human_ids = humans.map(&:first)
      primary = humans.filter_map { |id, email, confirmed_at| [email, id] if confirmed_at }
      # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- the emails of at most BATCH_SIZE users, not used in an IN list
      secondary = Email.confirmed.where(user_id: human_ids).pluck(:email, :user_id)
      # rubocop:enable Database/AvoidUsingPluckWithoutLimit

      [human_ids, (primary + secondary).to_h { |email, user_id| [email.downcase, user_id] }]
    end
  end
end
