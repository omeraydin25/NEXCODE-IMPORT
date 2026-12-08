# frozen_string_literal: true

module ArtifactRegistry
  # Answers "can this user grant Artifact Registry roles?". Callers use this, not a policy ability,
  # because the Artifact Admin half calls IAM. Repository-level admins don't count.
  class AccessManagerCheckService < BaseService
    CACHE_TTL = 1.minute
    # Most members get a no, and the sidebar asks on every page, so keep the no longer.
    NEGATIVE_CACHE_TTL = 5.minutes
    # A failed IAM call is not a real no, so retry soon, but not on every page during an outage.
    FAILURE_CACHE_TTL = 15.seconds

    # @note Sidebar and page gate for Organization Access. Row permissions call #execute, which skips this cache.
    def self.can_view_organization_access?(current_user:, organization:)
      return false unless current_user && organization
      return false unless Feature.enabled?(:organization_access_ui, current_user)
      return true if Ability.allowed?(current_user, :access_organization_admin_area, organization)

      cached_execute(current_user: current_user, organization: organization)
    end

    # @note Read-only UI gates only. The sidebar shows on every organization page, so a slow IAM
    #   should cost one page load per CACHE_TTL, NEGATIVE_CACHE_TTL or FAILURE_CACHE_TTL, not every page.
    def self.cached_execute(current_user:, organization:)
      return false unless current_user && organization
      # Checked live so a newly promoted owner is never served a cached no.
      return true if Ability.allowed?(current_user, :create_artifact_registry_role_assignment, organization)

      key = [name, 'v1', current_user.id, organization.id]
      cached = Rails.cache.read(key)
      return cached unless cached.nil?

      service = new(current_user: current_user, organization: organization)
      allowed = service.execute
      Rails.cache.write(key, allowed, expires_in: cache_ttl(allowed, service.iam_failed?))

      allowed
    end

    def initialize(current_user:, organization:)
      @current_user = current_user
      @organization = organization
    end

    def execute
      return false unless current_user && organization
      return true if Ability.allowed?(current_user, :create_artifact_registry_role_assignment, organization)
      return false unless ::Authn::IamDataAccessService.configured?
      return false if composite_identity_caller?
      return false unless artifact_registry_namespace_id && caller_in_organization?

      # own_namespace_role caches only a successful read. This also caches :error after a failure.
      answer = ::Gitlab::SafeRequestStore.fetch([self.class.name, current_user.id, organization.id]) do
        namespace_admin_answer
      end
      @iam_failed = answer == :error
      answer == true
    end

    def iam_failed?
      @iam_failed == true
    end

    def self.cache_ttl(allowed, iam_failed)
      return FAILURE_CACHE_TTL if iam_failed

      allowed ? CACHE_TTL : NEGATIVE_CACHE_TTL
    end
    private_class_method :cache_ttl

    private

    # @return [Boolean, Symbol] IAM's answer, or :error when IAM could not answer.
    def namespace_admin_answer
      own_namespace_role == :artifact_admin
    rescue ::Authn::IamService::LookupRelationshipsClient::RequestError
      # The client already reported the failure to error tracking.
      :error
    rescue StandardError, ::Gitlab::AbstractMethodError => e # This gates UI, so a token failure must not 500.
      Gitlab::ErrorTracking.track_exception(e)
      :error
    end
  end
end
