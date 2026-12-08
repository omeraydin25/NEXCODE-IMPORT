# frozen_string_literal: true

module Namespaces
  class TopLevelGroupLimit
    include ::Gitlab::Utils::StrongMemoize

    MAX_CREATOR_DEPTH = 10

    ExceededError = Class.new(StandardError)

    # One request can count one user while charging another, so a per-user actor could mix old and new rules.
    def self.enabled?
      ::Feature.enabled?(:top_level_group_creation_tracking, :instance)
    end

    def self.enforced_for?(user)
      enforcement_enabled_for?(user) && !exempt?(user)
    end

    def self.exempt?(user)
      return true if user.created_at <= ::User::FREE_USER_TOP_LEVEL_GROUP_LIMIT_FROM_DATE
      return true if user.custom_attributes.by_key(UserCustomAttribute::TOP_LEVEL_GROUP_LIMIT_EXEMPT).exists?
      return true if user.enterprise_user?
      return true if user.belongs_to_paid_namespace?(exclude_trials: true, include_all_memberships: user.project_bot?)

      false
    end

    def self.reached?(user)
      return false unless enforced_for?(user)

      ::Namespaces::TopLevelGroupsCreatedCount.new(user).value >= ::User::FREE_USER_TOP_LEVEL_GROUP_LIMIT
    end

    def self.enforcement_enabled_for?(user)
      ::Gitlab::Saas.feature_available?(:enforce_top_level_group_limits) &&
        ::Feature.enabled?(:enforce_top_level_group_limits, user)
    end

    def initialize(user)
      @user = user
    end

    def exceeded?
      return self.class.reached?(user) unless self.class.enabled?
      return self.class.enforced_for?(user) if accountable_user.nil?
      return self.class.enforcement_enabled_for?(user) if accountable_user.banned?
      return false if exempt_project_bot?

      self.class.reached?(accountable_user)
    end

    def record_creation!(group)
      return if group.subgroup?
      return unless self.class.enabled? && accountable_user
      return if exempt_project_bot?

      count = ::Namespaces::TopLevelGroupsCreatedCount.new(accountable_user).increment!(group)
      return unless count && count > ::User::FREE_USER_TOP_LEVEL_GROUP_LIMIT

      raise ExceededError if self.class.enforced_for?(accountable_user)
    end

    private

    attr_reader :user

    def accountable_user
      return user unless attribute_to_creator?

      candidate = user
      MAX_CREATOR_DEPTH.times do
        candidate = candidate.created_by
        return candidate if candidate.nil? || candidate.human?
      end

      nil
    end
    strong_memoize_attr :accountable_user

    def attribute_to_creator?
      return true if user.project_bot?

      user.service_account? && (user.provisioned_by_group_id || user.provisioned_by_project_id).present?
    end

    def exempt_project_bot?
      user.project_bot? && self.class.exempt?(user)
    end
    strong_memoize_attr :exempt_project_bot?
  end
end
