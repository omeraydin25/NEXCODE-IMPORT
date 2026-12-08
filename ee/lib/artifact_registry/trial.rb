# frozen_string_literal: true

module ArtifactRegistry
  # The Artifact Registry product trial, as CustomersDot reports it. Every platform needs a billing anchor,
  # as activation does. GitLab.com keys the trial by that group. GitLab Self-Managed and GitLab Dedicated
  # key it by the instance.
  class Trial
    TRIAL_TYPE = :artifact_registry

    # Status reads run on page loads, so a stalled CustomersDot must not stall the page.
    STATUS_HTTP_TIMEOUT_SECONDS = 2.0

    def initialize(organization)
      @organization = organization
    end

    # @return [ServiceResponse] success with the CustomersDot status, or an error with reason
    #   :no_billing_anchor, :multiple_billing_anchors, or :unavailable
    def status
      identity = cdot_identity
      return identity if identity.is_a?(ServiceResponse)

      status = ::Gitlab::SubscriptionPortal::Client.product_trial(
        trial_type: TRIAL_TYPE, timeout: STATUS_HTTP_TIMEOUT_SECONDS, **identity
      )

      ServiceResponse.success(payload: { status: status })
    rescue ::Gitlab::SubscriptionPortal::ProductTrialResponse::Error => e
      ::Gitlab::ErrorTracking.track_exception(e, organization_id: organization.id)

      ServiceResponse.error(message: 'CustomersDot request failed', reason: :unavailable)
    end

    private

    attr_reader :organization

    # @note Off GitLab.com the license check runs first, so an unlicensed instance never reports a group reason.
    def cdot_identity
      instance = instance_identity unless saas?
      return instance if instance.is_a?(ServiceResponse)

      anchor = BillingAnchor.resolve(organization)
      return anchor if anchor.error?

      instance || { namespace_id: anchor.payload[:group].id }
    end

    # @note CustomersDot recognizes an instance only through its online cloud license, and the client
    #   raises RuntimeError without a license. A blank UUID would make it raise ArgumentError.
    def instance_identity
      unless ::License.current&.online_cloud_license?
        return ServiceResponse.error(message: 'Instance has no online cloud license', reason: :unavailable)
      end

      uuid = ::Gitlab::CurrentSettings.uuid
      return { instance_id: uuid } if uuid.present?

      ServiceResponse.error(message: 'Instance has no UUID to identify it to CustomersDot', reason: :unavailable)
    end

    def saas?
      ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
    end
  end
end
