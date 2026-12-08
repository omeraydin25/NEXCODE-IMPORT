# frozen_string_literal: true

module Ai
  # Answers Duo access questions for one user. Replaces the methods that
  # Ai::UserAuthorizable adds to User; see
  # https://gitlab.com/gitlab-org/gitlab/-/work_items/636699
  class UserAuthorizer
    include Gitlab::Utils::StrongMemoize

    AMAZON_Q_FEATURES = [
      :code_suggestions,
      :chat,
      :duo_chat, # alternate name of (classic, non-agentic) :chat
      :explain_vulnerability,
      :generate_commit_message,
      :glab_ask_git_command,
      :resolve_vulnerability,
      :review_merge_request,
      :summarize_comments,
      :troubleshoot_job,
      :generate_description,
      :summarize_review,
      :summarize_new_merge_request
    ].freeze
    CODE_SUGGESTIONS_UNIT_PRIMITIVES = %w[code_suggestions complete_code generate_code].freeze
    DAP_ACCESS_GROUP = :duo_agent_platform
    DAP_ENFORCED_UNIT_PRIMITIVES = %w[duo_agent_platform duo_chat].freeze
    # refers to add-ons listed in GitlabSubscriptions::SystemDefined::AddOn::DUO_ADD_ONS
    DUO_ADD_ONS_CACHE_KEY = 'user-%{user_id}-duo-add-ons-cache'
    DUO_FEATURE_ENABLED_THROUGH_NAMESPACE_CACHE_KEY = 'duo_feature_enabled_through_namespace'
    DUO_FEATURE_ENABLED_THROUGH_NAMESPACE_CACHE_PERIOD = 5.minutes
    DUO_PRO_ADD_ON_CACHE_KEY = 'user-%{user_id}-code-suggestions-add-on-cache'
    GROUP_WITH_AI_ENABLED_CACHE_KEY = 'group_with_ai_enabled'
    GROUP_WITH_AI_ENABLED_CACHE_PERIOD = 1.hour
    GROUP_WITH_MCP_SERVER_ENABLED_CACHE_KEY = 'group_with_mcp_server_enabled'
    GROUP_WITH_MCP_SERVER_ENABLED_CACHE_PERIOD = 1.hour
    ROOT_GROUP_IDS_CACHE_KEY = 'root_group_ids'
    ROOT_GROUP_IDS_CACHE_PERIOD = 10.minutes
    CODE_SUGGESTIONS_TURNED_OFF_BATCH_SIZE = 50

    def self.clear_group_with_ai_available_cache(ids)
      cache_keys_ai_features = Array.wrap(ids).map { |id| ["users", id, GROUP_WITH_AI_ENABLED_CACHE_KEY] }
      cache_keys_billable_duo_pro_group_ids = Array.wrap(ids).map do |id|
        ["users", id, ROOT_GROUP_IDS_CACHE_KEY]
      end

      cache_keys = cache_keys_ai_features + cache_keys_billable_duo_pro_group_ids
      ::Gitlab::Instrumentation::RedisClusterValidator.allow_cross_slot_commands do
        Rails.cache.delete_multi(cache_keys)
      end
    end

    def self.clear_group_with_mcp_server_enabled_cache(ids)
      cache_keys_mcp_server = Array.wrap(ids).map do |id|
        ["users", id, GROUP_WITH_MCP_SERVER_ENABLED_CACHE_KEY]
      end
      cache_keys_root_group_ids = Array.wrap(ids).map do |id|
        ["users", id, ROOT_GROUP_IDS_CACHE_KEY]
      end

      cache_keys = cache_keys_mcp_server + cache_keys_root_group_ids
      ::Gitlab::Instrumentation::RedisClusterValidator.allow_cross_slot_commands do
        Rails.cache.delete_multi(cache_keys)
      end
    end

    def self.duo_pro_cache_key_formatted(user_id)
      format(DUO_PRO_ADD_ON_CACHE_KEY, user_id: user_id)
    end

    # One authorizer per user per request, so memoized lookups are shared by every caller.
    def self.for(user)
      return new(user) unless user&.id

      Gitlab::SafeRequestStore.fetch([:ai_user_authorizer, user.id]) { new(user) }
    end

    def initialize(user)
      @user = user
    end

    def allowed_by_namespace_ids(...)
      user.allowed_to_use(...).namespace_ids
    end

    def allowed_to_use?(...)
      user.allowed_to_use(...).allowed?
    end

    def allowed_to_use_for_resource?(*args, resource:, **kwargs)
      auth_response = user.allowed_to_use(*args, **kwargs)

      return false unless auth_response.allowed?
      return true unless user.gitlab_com_subscription? # We only check for namespaces in SaaS

      (resource.respond_to?(:root_ancestor) &&
        auth_response.namespace_ids_from_all_addons.include?(resource.root_ancestor.id)) ||
        user.user_preference.duo_default_namespace_with_fallback.present?
    end

    def allowed_to_use_through_namespace?(ai_feature, root_namespace = nil)
      check = check_access_through_namespace(ai_feature, root_namespace)

      # nil means the check does not apply: unmapped feature or no rule
      check.nil? || check.allowed?
    end

    def any_group_with_mcp_server_enabled?
      Rails.cache.fetch(
        ['users', user.id, GROUP_WITH_MCP_SERVER_ENABLED_CACHE_KEY],
        expires_in: GROUP_WITH_MCP_SERVER_ENABLED_CACHE_PERIOD
      ) do
        ::Group.by_id(gitlab_com_root_group_ids).with_mcp_server_enabled.any?
      end
    end

    def eligible_for_self_managed_gitlab_duo_pro?
      return false if user.gitlab_com_subscription?

      user.active? && !user.bot? && !user.ghost?
    end

    def foundational_agent_available?(reference, scope = nil)
      return false unless Ability.allowed?(user, :access_duo_agentic_chat, scope || :global)

      duo_foundational_agents_container(scope)&.foundational_agent_enabled?(reference) || false
    end

    # rubocop: disable Database/AvoidUsingPluckWithoutLimit -- limited to a single user's groups
    def gitlab_com_root_group_ids
      return unless user.gitlab_com_subscription?

      Rails.cache.fetch(
        ['users', user.id, ROOT_GROUP_IDS_CACHE_KEY],
        expires_in: ROOT_GROUP_IDS_CACHE_PERIOD
      ) do
        banned_root_group_ids = ::Namespaces::NamespaceBan.where(user_id: user.id).pluck(:namespace_id)

        user.authorized_root_ancestor_ids - banned_root_group_ids
      end
    end
    # rubocop: enable Database/AvoidUsingPluckWithoutLimit -- limited to a single user's groups

    def groups_with_duo_core_enabled
      ::Namespace.id_in(gitlab_com_root_group_ids).namespace_settings_with_duo_core_features_enabled
    end

    def gitlab_credits_purchases
      @gitlab_credits_purchases ||= if ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
                                      GitlabSubscriptions::AddOnPurchase
                                        .for_gitlab_credits.for_user(user).active
                                        .includes(namespace: :ai_settings).to_a
                                    else
                                      GitlabSubscriptions::AddOnPurchase
                                        .for_gitlab_credits.for_self_managed.active.to_a
                                    end
    end

    def governing_namespace(scope = nil)
      root_namespace = scope&.root_ancestor || root_namespace_from_application_context

      if root_namespace && !root_namespace.user_namespace? && authorized_root_namespace?(root_namespace)
        return root_namespace
      end

      default_duo_namespace
    end

    alias_method :billable_duo_namespace, :governing_namespace

    def default_duo_namespace
      user.user_preference.duo_default_namespace_with_fallback
    end

    def duo_agent_platform_enabled_via_credits?
      if user.gitlab_com_subscription?
        gitlab_credits_purchases.any? { |purchase| purchase.namespace&.duo_agent_platform_enabled }
      else
        gitlab_credits_purchases.any? &&
          ::Ai::Setting.for_organization_read_only(user.organization).duo_agent_platform_enabled # rubocop:disable Gitlab/AvoidUserOrganization -- user-scoped check; in Cells 1.0 a user belongs to exactly one organization
      end
    end

    def duo_available_namespace_ids
      Rails.cache.fetch(duo_addons_cache_key_formatted, expires_in: 1.hour) { duo_seat_namespace_ids }
    end

    # Duo Core granted at the namespace level, without a per-user add-on assignment.
    def duo_core_ids_via_namespace_settings
      groups = groups_with_duo_core_enabled
      groups.present? ? groups.ids : []
    end

    def duo_entitlement(
      ai_feature,
      unit_primitive_name: nil,
      licensed_feature: :ai_features,
      feature_setting: nil,
      root_namespace: nil
    )
      auth_user = user.authorization_user
      if auth_user != user
        # Service accounts cannot hold add-on subscriptions; all checks below must run against the linked human user.
        return ::Ai::UserAuthorizer.for(auth_user).duo_entitlement(
          ai_feature,
          unit_primitive_name: unit_primitive_name,
          licensed_feature: licensed_feature,
          feature_setting: feature_setting,
          root_namespace: root_namespace
        )
      end

      amazon_q_response = check_amazon_q_feature(ai_feature)
      return amazon_q_response if amazon_q_response

      through_namespace_response = check_access_through_namespace(ai_feature, root_namespace)
      return through_namespace_response if through_namespace_response&.allowed? == false

      feature_data = Gitlab::Llm::Utils::AiFeaturesCatalogue.search_by_name(ai_feature)
      return denied_response unless feature_data

      # NOTE: Callers must pass unit_primitive_name explicitly for features where the ai_feature
      # name differs from the unit primitive name (e.g. agentic chat requires unit_primitive_name: :duo_chat).
      # Without it, feature_for_unit_primitive won't resolve the correct feature setting.
      feature_setting ||= get_self_hosted_feature_setting(unit_primitive_name || ai_feature)

      self_hosted_dap_response = check_dap_self_hosted_feature(feature_setting)
      return self_hosted_dap_response if self_hosted_dap_response

      unit_primitive = get_unit_primitive_model(
        unit_primitive_name || ai_feature,
        feature_setting: feature_setting
      )
      return denied_response unless unit_primitive

      authorize_unit_primitive(unit_primitive, ai_feature, feature_data, licensed_feature)
    end

    def duo_foundational_agents_container(scope = nil)
      unless ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
        # rubocop:disable Gitlab/AvoidDefaultOrganization -- on self-managed, foundational agent settings are org-level, not per-namespace
        return ::Organizations::Organization.default_organization
        # rubocop:enable Gitlab/AvoidDefaultOrganization
      end

      governing_namespace(scope)
    end

    def code_suggestions_turned_off_by_all_namespaces?
      return false unless ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)

      namespace_ids = (Array(gitlab_com_root_group_ids) + duo_seat_namespace_ids).compact.uniq
      return false if namespace_ids.empty?

      namespace_ids.each_slice(CODE_SUGGESTIONS_TURNED_OFF_BATCH_SIZE).all? do |ids|
        ::NamespaceSetting.for_namespaces(ids).with_duo_code_suggestions_turned_off.count == ids.size
      end
    end
    strong_memoize_attr :code_suggestions_turned_off_by_all_namespaces?

    def authorized_root_namespace?(root_namespace)
      strong_memoize_with(:authorized_root_namespace, root_namespace.id) do
        next false if user.banned_from_namespace?(root_namespace)
        next true if root_namespace.member_of_self_or_descendant?(user)

        indirect_member_under?(root_namespace) && duo_access_through?(root_namespace)
      end
    end

    def check_access_through_namespace(ai_feature, root_namespace = nil)
      mapped_ai_feature = ::Ai::UserAuthorizable::THROUGH_NAMESPACE_ACCESS_FEATURE_MAP[ai_feature]

      return unless mapped_ai_feature
      return check_access_through_namespace_in_saas(mapped_ai_feature, root_namespace) if user.gitlab_com_subscription?

      check_access_through_namespace_at_instance(mapped_ai_feature)
    end

    def dap_identity_verification_required?(container)
      strong_memoize_with(:dap_identity_verification_required, container) do
        next false unless Ability.allowed?(user, :access_duo_features, container)

        identity_verification_required?(DAP_ACCESS_GROUP, container.root_ancestor)
      end
    end

    private

    attr_reader :user

    def add_on_purchases_response(unit_primitive, add_ons)
      # A nil resource skips the namespace filter, so this joins the add-on purchases of every
      # tenant namespace. Filtering by namespace and by seat assignment should be separate steps.
      purchases = GitlabSubscriptions::AddOnPurchase.for_active_add_ons(add_ons, nil)

      self_hosted_dap_add_on = purchases.for_self_hosted_dap

      # Self-hosted DAP covers every user; other add-ons need a seat assignment.
      purchases = purchases.assigned_to_user(user) unless self_hosted_dap_add_on.any?

      return unless purchases.any?

      namespace_ids = purchases.uniq_namespace_ids

      namespace_ids_from_all_addons = namespace_ids
      duo_core_response = check_duo_core_features(unit_primitive)
      if duo_core_response&.allowed?
        namespace_ids_from_all_addons += duo_core_response.namespace_ids
        namespace_ids_from_all_addons.uniq!
      end

      ::Ai::UserAuthorizable::Response.new(
        allowed?: true,
        namespace_ids: namespace_ids,
        namespace_ids_from_all_addons: namespace_ids_from_all_addons,
        enablement_type: purchases.last.normalized_add_on_name,
        authorized_by_duo_core: false
      )
    end

    def authorize_unit_primitive(unit_primitive, ai_feature, feature_data, licensed_feature)
      check_add_on_purchases(unit_primitive) ||
        check_duo_core_features(unit_primitive) ||
        check_gitlab_credits_access(unit_primitive, ai_feature) ||
        check_free_access(unit_primitive, feature_data, licensed_feature) ||
        denied_response
    end

    def check_access_through_namespace_at_instance(mapped_ai_feature)
      return unless ::Ai::FeatureAccessRule.exists_for_request?

      has_access = Rails.cache.fetch(
        ['users', user.id, DUO_FEATURE_ENABLED_THROUGH_NAMESPACE_CACHE_KEY, mapped_ai_feature],
        expires_in: DUO_FEATURE_ENABLED_THROUGH_NAMESPACE_CACHE_PERIOD
      ) do
        ::Ai::FeatureAccessRule.accessible_for_user(user, mapped_ai_feature).exists?
      end

      ::Ai::UserAuthorizable::Response.new(
        allowed?: has_access,
        namespace_ids: [],
        authorized_by_duo_core: false,
        enablement_type: 'dap_group_membership'
      )
    end

    def check_access_through_namespace_in_saas(mapped_ai_feature, root_namespace = nil)
      authority_namespace = governing_namespace(root_namespace)

      return unless authority_namespace
      return unless namespace_has_access_rules?(authority_namespace)

      has_access = Rails.cache.fetch(
        ['users', user.id, DUO_FEATURE_ENABLED_THROUGH_NAMESPACE_CACHE_KEY, authority_namespace.id, mapped_ai_feature],
        expires_in: DUO_FEATURE_ENABLED_THROUGH_NAMESPACE_CACHE_PERIOD
      ) do
        ::Ai::NamespaceFeatureAccessRule
          .accessible_for_user(user, mapped_ai_feature, authority_namespace)
          .exists?
      end

      ::Ai::UserAuthorizable::Response.new(
        allowed?: has_access,
        namespace_ids: [authority_namespace.id],
        authorized_by_duo_core: false,
        enablement_type: 'dap_group_membership'
      )
    end

    def check_add_on_purchases(unit_primitive)
      add_ons = unit_primitive[:add_ons] || []

      # The seat lookup below depends only on the add-ons, not on the root namespace or
      # the unit primitive. One request checks it for several of both, so share the result.
      Gitlab::SafeRequestStore.fetch(['users', user.id, 'add_on_purchases_response', add_ons]) do
        add_on_purchases_response(unit_primitive, add_ons)&.freeze
      end
    end

    def check_amazon_q_feature(ai_feature)
      return unless ::Ai::AmazonQ.connected?
      return unless AMAZON_Q_FEATURES.include?(ai_feature)

      ::Ai::UserAuthorizable::Response.new(
        allowed?: true,
        namespace_ids: [],
        enablement_type: 'duo_amazon_q',
        authorized_by_duo_core: false
      )
    end

    def check_dap_self_hosted_feature(feature_setting)
      return unless feature_setting&.self_hosted?

      dap_features = %w[
        duo_agent_platform
        duo_agent_platform_agentic_chat
        duo_developer
        recommend_reviewers_assign
        vulnerability_context_flow
        risk_assessment
      ]

      # Code Suggestion feature are considered DAP feature for online cloud licenses
      # See https://gitlab.com/gitlab-org/gitlab/-/issues/593893#note_3214359210 for more details
      dap_features.concat(%w[code_generations code_completions]) if ::License.current&.online_cloud_license?

      return unless dap_features.include?(feature_setting.feature)

      enablement_type = 'self_hosted_usage_billing'

      if ::License.current&.offline_cloud_license?
        purchases = GitlabSubscriptions::AddOnPurchase.for_self_managed.for_self_hosted_dap.active
        enablement_type = 'self_hosted_dap'
        return denied_response unless purchases.exists?
      end

      ::Ai::UserAuthorizable::Response.new(
        allowed?: true,
        namespace_ids: [],
        enablement_type: enablement_type,
        authorized_by_duo_core: false
      )
    end

    def check_duo_core_features(unit_primitive)
      return unless user.active? && !user.bot?

      add_ons = unit_primitive[:add_ons] || []

      return unless add_ons.include?("duo_core") && duo_core_add_on?

      if user.gitlab_com_subscription?
        groups = groups_with_duo_core_enabled
        return unless groups.any?

        ::Ai::UserAuthorizable::Response.new(
          allowed?: true,
          namespace_ids: groups.ids,
          enablement_type: duo_core_add_on_purchase.normalized_add_on_name,
          authorized_by_duo_core: true
        )
      elsif ::Ai::Setting.duo_core_features_enabled?(user.organization) # rubocop:disable Gitlab/AvoidUserOrganization -- user-scoped check; in Cells 1.0 a user belongs to exactly one organization
        ::Ai::UserAuthorizable::Response.new(
          allowed?: true,
          namespace_ids: [],
          enablement_type: duo_core_add_on_purchase.normalized_add_on_name,
          authorized_by_duo_core: true
        )
      end
    end

    def check_free_access(unit_primitive, feature_data, licensed_feature)
      return unless unit_primitive.free_access?

      if user.gitlab_com_subscription?
        check_saas_free_access(feature_data)
      else
        check_sm_free_access(licensed_feature)
      end
    end

    def check_gitlab_credits_access(unit_primitive, ai_feature)
      return unless user.active? && !user.bot?

      return unless unit_primitive[:add_ons]&.include?("gitlab_credits")

      purchases = gitlab_credits_purchases
      return unless purchases.any?

      if dap_enforced_for_credits?(unit_primitive, purchases)
        return denied_response if ai_feature == :chat

        return unless duo_agent_platform_enabled_via_credits?
      end

      ::Ai::UserAuthorizable::Response.new(
        allowed?: true,
        namespace_ids: purchases.filter_map(&:namespace_id).uniq,
        enablement_type: purchases.last.normalized_add_on_name,
        authorized_by_duo_core: false
      )
    end

    def check_saas_free_access(feature_data)
      seats = namespaces_allowed_in_com(feature_data[:maturity])

      if seats.any?
        ::Ai::UserAuthorizable::Response.new(
          allowed?: true, namespace_ids: seats, enablement_type: 'tier', authorized_by_duo_core: false
        )
      else
        denied_response
      end
    end

    def check_sm_free_access(licensed_feature)
      ::Ai::UserAuthorizable::Response.new(
        allowed?: licensed_to_use_in_sm?(licensed_feature), namespace_ids: [], authorized_by_duo_core: false
      )
    end

    def dap_enforced_for_credits?(unit_primitive, purchases)
      name = unit_primitive[:name].to_s
      return true if name.in?(DAP_ENFORCED_UNIT_PRIMITIVES)
      return false unless name.in?(CODE_SUGGESTIONS_UNIT_PRIMITIVES)

      purchases.any? do |purchase|
        Feature.enabled?(
          :code_suggestions_credits_require_duo_agent_platform, purchase.namespace || :instance,
          type: :gitlab_com_derisk
        )
      end
    end

    def denied_response
      ::Ai::UserAuthorizable::Response.new(allowed?: false, namespace_ids: [], authorized_by_duo_core: false)
    end

    # The seat list is cached for an hour. The Duo Core and credits lists run queries, so check them last.
    def duo_access_through?(root_namespace)
      duo_available_namespace_ids.include?(root_namespace.id) ||
        duo_core_access_through?(root_namespace) ||
        gitlab_credits_purchases.any? { |purchase| purchase.namespace_id == root_namespace.id }
    end

    def duo_seat_namespace_ids
      GitlabSubscriptions::UserAddOnAssignment.by_user(user).for_active_gitlab_duo_purchase
        .pluck('subscription_add_on_purchases.namespace_id') # rubocop: disable Database/AvoidUsingPluckWithoutLimit -- limited to a single user's purchases
        .uniq
    end

    def duo_addons_cache_key_formatted
      format(DUO_ADD_ONS_CACHE_KEY, user_id: user.id)
    end

    def duo_core_access_through?(root_namespace)
      duo_core_ids_via_namespace_settings.include?(root_namespace.id) &&
        GitlabSubscriptions::AddOnPurchase.for_duo_core.active.by_namespace(root_namespace).exists?
    end

    def duo_core_add_on?
      duo_core_add_on_purchase.present?
    end

    def duo_core_add_on_purchase
      GitlabSubscriptions::AddOnPurchase.for_duo_core.for_user(user).active.first
    end
    strong_memoize_attr :duo_core_add_on_purchase

    def get_self_hosted_feature_setting(unit_primitive_name)
      # Self-hosted models exist only on self-managed instances.
      return if ::Gitlab::Saas.feature_available?(:cloud_connector_static_catalog)

      ::Ai::FeatureSetting.feature_for_unit_primitive(unit_primitive_name)
    end

    def get_unit_primitive_model(unit_primitive_name, feature_setting: nil)
      return Gitlab::CloudConnector::DataModel::UnitPrimitive.find_by_name(unit_primitive_name) if
        ::Gitlab::Saas.feature_available?(:cloud_connector_static_catalog)

      feature_setting ||= ::Ai::FeatureSetting.feature_for_unit_primitive(unit_primitive_name)

      unit_primitive_name = :self_hosted_models if feature_setting&.self_hosted?

      Gitlab::CloudConnector::DataModel::UnitPrimitive.find_by_name(unit_primitive_name)
    end

    def identity_verification_required?(ai_feature, root_namespace)
      ::Users::IdentityVerification::AuthorizeDuo.new(
        user: user, ai_feature: ai_feature, root_namespace: root_namespace
      ).identity_verification_required?
    end

    # Built from project authorizations and cached for 10 minutes. It is nil off GitLab.com.
    def indirect_member_under?(root_namespace)
      !!gitlab_com_root_group_ids&.include?(root_namespace.id)
    end

    def licensed_to_use_in_sm?(licensed_feature)
      License.feature_available?(licensed_feature)
    end

    def namespace_has_access_rules?(authority_namespace)
      Gitlab::SafeRequestStore.fetch(namespace_has_access_rules_cache_key(authority_namespace.id)) do
        ::Ai::NamespaceFeatureAccessRule.for_namespace(authority_namespace).exists?
      end
    end

    def namespace_has_access_rules_cache_key(namespace_id)
      "users:#{user.id}:namespace_has_access_rules:#{namespace_id}"
    end

    def namespaces_allowed_in_com(maturity)
      namespaces = user.member_namespaces.with_ai_supported_plan
      namespaces = namespaces.namespace_settings_with_ai_features_enabled if maturity != :ga
      namespaces.ids
    end

    def root_namespace_from_application_context
      root_namespace_path = Gitlab::ApplicationContext.current_context_attribute(:root_namespace)
      project_path = Gitlab::ApplicationContext.current_context_attribute(:project)

      if root_namespace_path
        ::Group.find_by_full_path(root_namespace_path)
      elsif project_path
        ::Project.find_by_full_path(project_path)&.root_ancestor
      end
    end
  end
end
