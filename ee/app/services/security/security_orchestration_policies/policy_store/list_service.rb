# frozen_string_literal: true

module Security
  module SecurityOrchestrationPolicies
    module PolicyStore
      class ListService < BaseService
        MAX_OFFSET = ::Gitlab::PolicyStore::Ports::PolicyRepository::MAX_OFFSET

        # The REST/GraphQL-facing sentinel for "no lifecycle_state filter", so a caller
        # can request every policy in one page without a boolean losing that third state.
        ALL_LIFECYCLE_STATES = 'all'

        # A group has at most this many ancestors, so a lookup for its hierarchy never names more namespaces.
        MAX_NAMESPACE_IDS = ::Namespace::NUMBER_OF_ANCESTORS_ALLOWED + 1

        def initialize(
          container:, current_user:, trigger_type: nil, ids: nil, namespace_ids: nil,
          lifecycle_state: ::Gitlab::PolicyStore::Ports::PolicyRepository::DEFAULT_LIFECYCLE_STATE, page_size: nil,
          page_token: nil)
          super(container: container, current_user: current_user)

          if namespace_ids && !container.is_a?(::Organizations::Organization)
            raise ArgumentError, 'namespace_ids applies only to an organization'
          end

          @trigger_type = trigger_type
          @ids = ids
          @requested_namespace_ids = namespace_ids&.compact&.uniq
          @requested_lifecycle_state = lifecycle_state
          @page_size = (page_size || ::Gitlab::PolicyStore::Ports::PolicyRepository::DEFAULT_PER_PAGE)
            .to_i.clamp(1, ::Gitlab::PolicyStore::Ports::PolicyRepository::MAX_PER_PAGE)
          @page_token = page_token
        end

        def execute
          return forbidden_error unless authorized?(:read_govern_policy)
          return experiment_not_active_error unless experiment_active?

          if requested_namespace_ids && requested_namespace_ids.size > MAX_NAMESPACE_IDS
            return too_many_namespaces_error
          end

          return namespace_ids_required_error if unfiltered_lookup_in_shared_organization? && namespace_scoped_trigger?

          offset = decoded_offset
          return invalid_page_token_error unless offset

          result_page = ::Gitlab::PolicyStore.list(
            organization_id: organization.id, trigger_type: trigger_type, namespace_ids: lookup_namespace_ids,
            lifecycle_state: lifecycle_state, ids: ids,
            offset: offset, per_page: page_size
          )

          ServiceResponse.success(payload: {
            policies: result_page.items, next_page_token: next_page_token(offset, result_page)
          })
        rescue ::Gitlab::PolicyStore::ValidationError => error
          ServiceResponse.error(message: error.message, reason: :invalid)
        end

        private

        attr_reader :trigger_type, :ids, :requested_namespace_ids, :requested_lifecycle_state,
          :page_size, :page_token

        # @note Temporary: the token is an encoded offset until the policy platform issues its own.
        # @see https://gitlab.com/groups/gitlab-org/-/work_items/24320
        def decoded_offset
          return 0 if page_token.blank?

          offset = Base64.urlsafe_decode64(page_token)
          offset.to_i if offset.match?(/\A\d+\z/) && offset.to_i <= MAX_OFFSET
        rescue ArgumentError
          nil
        end

        # @note No token is issued for rows past MAX_OFFSET, which the store cannot reach.
        def next_page_token(offset, result_page)
          next_offset = offset + result_page.per_page
          return unless result_page.has_next_page? && next_offset <= MAX_OFFSET

          Base64.urlsafe_encode64(next_offset.to_s)
        end

        def lookup_namespace_ids
          return readable_namespace_ids if requested_namespace_ids.nil?

          visible_namespace_ids_from(requested_namespace_ids)
        end

        def unfiltered_lookup_in_shared_organization?
          container.is_a?(::Organizations::Organization) && requested_namespace_ids.nil? &&
            organization_shared_across_tenants?
        end

        def namespace_scoped_trigger?
          ::Gitlab::PolicyStore::Triggers::NAMESPACE_SCOPED_TYPES.include?(trigger_type)
        end

        def namespace_ids_required_error
          ServiceResponse.error(
            message: s_('GovernPolicies|namespace_ids is required for this trigger in the default organization'),
            reason: :invalid
          )
        end

        def invalid_page_token_error
          ServiceResponse.error(message: s_('GovernPolicies|page_token is invalid'), reason: :invalid_page_token)
        end

        def too_many_namespaces_error
          ServiceResponse.error(
            message: format(s_('GovernPolicies|namespace_ids must contain at most %{limit} namespaces'),
              limit: MAX_NAMESPACE_IDS),
            reason: :invalid
          )
        end

        def lifecycle_state
          requested_lifecycle_state == ALL_LIFECYCLE_STATES ? nil : requested_lifecycle_state
        end
      end
    end
  end
end
