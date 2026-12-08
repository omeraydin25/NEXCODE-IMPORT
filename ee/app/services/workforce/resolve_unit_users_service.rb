# frozen_string_literal: true

module Workforce
  # Resolves workforce units to the unique matched GitLab users of the units and their descendants.
  class ResolveUnitUsersService
    # Provisional until the ClickHouse spike in https://gitlab.com/gitlab-org/gitlab/-/work_items/639643.
    MAX_USERS = 1_000

    # @param token_authorizer [#call, nil] called with a tenant group; returns whether the request's token may read
    #   its hierarchy. The GraphQL caller supplies it, because only it has the token.
    def initialize(current_user, unit_gids, organization:, token_authorizer: nil)
      @current_user = current_user
      @unit_gids = unit_gids
      @organization = organization
      @token_authorizer = token_authorizer
      @token_results = {}
    end

    def execute
      # Safe to skip authorization: an empty selection returns no data.
      return ServiceResponse.success(payload: { user_ids: [] }) if unit_gids.empty?

      units = ::Workforce::Unit.id_in(unit_gids.map(&:model_id)).including_hierarchy_group
      readable = units.select { |unit| accessible?(unit) }
      readable_ids = readable.to_set(&:id)

      # Report missing and forbidden units identically to not disclose which ones exist.
      inaccessible = unit_gids.reject { |gid| readable_ids.include?(gid.model_id.to_i) }
      if inaccessible.any?
        return ServiceResponse.error(message: inaccessible_message(inaccessible), reason: :not_accessible)
      end

      user_ids = ::Workforce::Person.matched_user_ids_in_unit_subtrees(readable, limit: MAX_USERS + 1)
      if user_ids.size > MAX_USERS
        return ServiceResponse.error(message: too_many_users_message, reason: :too_many_users)
      end

      ServiceResponse.success(payload: { user_ids: user_ids })
    end

    private

    attr_reader :current_user, :unit_gids, :organization, :token_authorizer

    def accessible?(unit)
      hierarchy = unit.hierarchy
      return false unless in_organization?(hierarchy)
      return false unless Ability.allowed?(current_user, :read_workforce_hierarchy, hierarchy)

      token_permits?(hierarchy)
    end

    def in_organization?(hierarchy)
      organization && (hierarchy.group&.organization_id || hierarchy.organization_id) == organization.id
    end

    def token_permits?(hierarchy)
      return true unless token_authorizer

      @token_results.fetch(hierarchy.id) do
        @token_results[hierarchy.id] = token_authorizer.call(hierarchy.group)
      end
    end

    def inaccessible_message(gids)
      format(s_('Workforce|The following workforce units are not accessible: %{unit_ids}'),
        unit_ids: gids.map(&:to_s).join(', '))
    end

    def too_many_users_message
      format(s_('Workforce|The selected workforce units have more than %{limit} users. Select fewer units.'),
        limit: MAX_USERS)
    end
  end
end
