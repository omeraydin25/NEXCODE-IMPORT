# frozen_string_literal: true

module ArtifactRegistry
  # Asks the CustomersDot resolve endpoint whether the registry may be used for a payer, or for the instance
  # off GitLab.com, and maps the answer to a verdict. The rest of the billing state driver sees only the verdict.
  class UsageLimitResolver
    include Gitlab::Utils::StrongMemoize

    RESOLVE_PATH = '/api/v1/consumers/resolve'
    EVENT_TYPE = 'artifact_registry_component'
    FEATURE_QUALIFIED_NAME = 'artifact_registry_component/v1'
    OPEN_TIMEOUT = 2
    READ_TIMEOUT = 5

    BLOCKING_STATUS = 402
    BLOCKING_REASONS = %w[usage_not_allowed overage_terms_not_accepted].freeze
    USAGE_NOT_ALLOWED = 'usage_not_allowed'
    OVERAGE_TERMS_NOT_ACCEPTED = 'overage_terms_not_accepted'
    # CustomersDot's verdicts on the namespace itself: counted, but never a fault that alerts.
    NAMESPACE_VERDICT_STATUSES = [402, 403].freeze
    NAMESPACE_VERDICT_REASONS = %w[no_billable_source_error community_plan_error amazon_q_plan_error].freeze
    # Off GitLab.com, CustomersDot's verdicts on the instance's license: counted, but never a fault that alerts.
    UNAUTHORIZED_STATUS = 401
    LICENSE_VERDICT_REASONS = %w[license_revoked instance_blocked].freeze

    ResolveError = Class.new(StandardError)
    private_constant :ResolveError

    # status is nil when no answer arrived (a timeout or a transport failure). saas is true on GitLab.com.
    Verdict = Data.define(:status, :block_reason, :saas) do
      def allowed?
        status == 200
      end

      # @note Off GitLab.com only the overage-terms answer blocks: the usage-limit block is GitLab.com's.
      def blocked?
        return false unless status == BLOCKING_STATUS
        return BLOCKING_REASONS.include?(block_reason) if saas

        block_reason == OVERAGE_TERMS_NOT_ACCEPTED
      end

      def unknown?
        !allowed? && !blocked?
      end

      def namespace_verdict?
        NAMESPACE_VERDICT_STATUSES.include?(status) && NAMESPACE_VERDICT_REASONS.include?(block_reason)
      end

      def alerting?
        unknown? && !namespace_verdict? && !instance_verdict?
      end

      private

      def instance_verdict?
        return false if saas
        return true if status == UNAUTHORIZED_STATUS

        status == BLOCKING_STATUS && [USAGE_NOT_ALLOWED, *LICENSE_VERDICT_REASONS].include?(block_reason)
      end
    end

    # @param root_namespace_id [Integer, nil] the payer group on GitLab.com; nil on Self-Managed and Dedicated
    # @return [Verdict]
    def resolve(root_namespace_id: nil)
      response = ::Gitlab::HTTP.get(resolve_url, {
        query: query(root_namespace_id),
        headers: headers,
        open_timeout: OPEN_TIMEOUT,
        read_timeout: READ_TIMEOUT,
        max_retries: 0
      })

      verdict = Verdict.new(status: response.code, block_reason: block_reason(response), saas: saas?)
      log_unknown(verdict, root_namespace_id) if verdict.unknown?
      verdict
    rescue *::Gitlab::HTTP::HTTP_ERRORS, ResolveError => e
      verdict = Verdict.new(status: nil, block_reason: nil, saas: saas?)
      log_unknown(verdict, root_namespace_id, error: e)
      verdict
    end

    private

    def resolve_url
      "#{::Gitlab::Routing.url_helpers.subscription_portal_url}#{RESOLVE_PATH}"
    end

    def query(root_namespace_id)
      base = {
        event_type: EVENT_TYPE,
        feature_qualified_name: FEATURE_QUALIFIED_NAME,
        instance_version: ::Gitlab::VERSION
      }

      if saas?
        base.merge(realm: 'saas', root_namespace_id: root_namespace_id)
      else
        instance_id = ::Gitlab::CurrentSettings.uuid
        base.merge(realm: 'self-managed', instance_id: instance_id, unique_instance_id: instance_id)
      end
    end

    # @note The CustomersDot admin credential on GitLab.com and the license checksum elsewhere,
    #   never a user's token.
    def headers
      base = {
        'Accept' => 'application/json',
        'Content-Type' => 'application/json',
        'X-Gitlab-Version' => ::Gitlab::VERSION
      }

      return base.merge(admin_headers) if saas?

      license = ::License.current
      raise ResolveError, 'No license to present to CustomersDot' unless license

      base.merge('X-License-Token' => license.checksum)
    end

    def admin_headers
      {
        'X-Admin-Email' => ::Gitlab::SubscriptionPortal::SUBSCRIPTION_PORTAL_ADMIN_EMAIL,
        'X-Admin-Token' => ::Gitlab::SubscriptionPortal::SUBSCRIPTION_PORTAL_ADMIN_TOKEN
      }
    end

    # @note Parses JSON only: HTTParty's own parser follows the Content-Type and raises on a malformed XML or
    #   CSV body.
    def block_reason(response)
      return unless response.headers['content-type'].to_s.include?('json')

      payload = ::Gitlab::Json.safe_parse(response.body)
      payload['block_reason'].presence&.to_s if payload.is_a?(Hash)
    rescue JSON::ParserError
      nil
    end

    # @note Carries the status and the reason only: a request header holds the credential.
    def log_unknown(verdict, root_namespace_id, error: nil)
      payload = {
        Labkit::Fields::CLASS_NAME => self.class.name,
        Labkit::Fields::LOG_MESSAGE => 'artifact_registry usage limit resolve failed',
        Labkit::Fields::GL_ROOT_NAMESPACE_ID => root_namespace_id,
        Labkit::Fields::HTTP_STATUS_CODE => verdict.status,
        block_reason: verdict.block_reason
      }
      payload[Labkit::Fields::ERROR_TYPE] = error.class.name if error

      logger.warn(payload)
    end

    def saas?
      ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
    end

    def logger
      Logger.build
    end
    strong_memoize_attr :logger
  end
end
