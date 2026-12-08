# frozen_string_literal: true

module Security
  module SecretDetection
    module ValidityChecks
      # Public entry point of the raw-token validity check. Transports call this
      # class only; every other class in this namespace is private to it.
      #
      # The caller names the project it acts for, and the project policy decides
      # whether it may. Nothing else in the namespace sees a Project, and only
      # VendorRateLimit sees the User, to count its vendor calls.
      #
      # Raw tokens have no finding, so no token status is persisted, and no token
      # value leaves the batch except to the verifier. The audit event records
      # outcome counts only.
      class VerifyRawTokensService
        include ::Gitlab::Loggable

        AUDIT_EVENT_NAME = 'secret_detection_raw_tokens_verified'

        # Counts for token types the verifiers do not support are grouped under this key.
        UNSUPPORTED_TOKEN_TYPE_KEY = 'unsupported'

        # @param project [Project] the project the caller acts for, resolved by the transport
        # @param tokens [Array<Hash>] { id:, token_type:, raw_token: } per token, with unique ids
        # @param client_name [String] caller-declared name of the calling system, recorded on the audit event
        #   and the request log. Not verified.
        # @param organization_id [Integer, nil] the caller's organization, recorded on the request log. Lookups stay
        #   instance-wide until https://gitlab.com/gitlab-org/gitlab/-/work_items/637863 narrows them.
        def initialize(current_user:, project:, tokens:, client_name:, organization_id:)
          @current_user = current_user
          @project = project
          @batch = RawTokenBatch.new(tokens)
          @client_name = client_name
          @organization_id = organization_id
        end

        # @return [ServiceResponse] success with payload { results: }, one entry per id;
        #   error with reason :not_found for every denial, so the endpoint stays invisible
        #   to callers it is not for
        def execute
          return not_found unless authorized?

          results = batch.results(verify)
          outcomes = outcome_counts(results)
          audit(results.size, outcomes)
          log_request(results.size, outcomes)

          ServiceResponse.success(payload: { results: results })
        end

        private

        attr_reader :current_user, :project, :batch, :client_name, :organization_id

        def authorized?
          project && Ability.allowed?(current_user, :verify_secret_detection_raw_token, project)
        end

        # @return [Hash{String => Hash{String => Hash}}] the verifiers' answers, by type then raw value
        def verify
          gitlab_verifier = GitlabTokenVerifier.new(organization_id: organization_id)
          partner_verifier = PartnerTokenVerifier.new(
            rate_limit: VendorRateLimit.new(user: current_user, namespace: project.root_namespace)
          )

          batch.by_type.to_h do |token_type, raw_tokens|
            verifier = PartnerTokenVerifier.supported_token_type?(token_type) ? partner_verifier : gitlab_verifier

            [token_type, verifier.verify(token_type, raw_tokens)]
          end
        end

        # @param token_count [Integer] number of tokens in the request, one per caller id
        # @param outcomes [Hash{String => Hash{String => Integer}}] outcome counts per token type, from #outcome_counts
        # @return [void]
        def audit(token_count, outcomes)
          ::Gitlab::Audit::Auditor.audit(
            name: AUDIT_EVENT_NAME,
            author: current_user,
            scope: project,
            target: project,
            message: 'Verified raw tokens with validity checks',
            additional_details: { client_name: client_name, token_count: token_count, outcomes: outcomes }
          )

          nil
        end

        # @note Per-type counts stay on the audit event; the log line uses fixed keys so token types
        #   do not each become an indexed field.
        # @param token_count [Integer] number of tokens in the request, one per caller id
        # @param outcomes [Hash{String => Hash{String => Integer}}] outcome counts per token type, from #outcome_counts
        # @return [void]
        def log_request(token_count, outcomes)
          ::Gitlab::AppJsonLogger.info(
            build_structured_payload_labkit(
              Labkit::Fields::LOG_MESSAGE => 'Raw-token validity check request',
              Labkit::Fields::GL_USER_ID => current_user.id,
              Labkit::Fields::GL_PROJECT_ID => project.id,
              Labkit::Fields::GL_ROOT_NAMESPACE_ID => project.root_namespace.id,
              Labkit::Fields::GL_ORGANIZATION_ID => organization_id,
              declared_client_name: client_name,
              token_count: token_count,
              token_types: outcomes.keys.sort,
              outcome_counts: outcome_totals(outcomes)
            )
          )

          nil
        end

        # @param results [Array<Hash>] one entry per caller id, from RawTokenBatch#results
        # @return [Hash{String => Hash{String => Integer}}] outcome counts per token type, for example
        #   { 'gitlab_personal_access_token' => { 'active' => 1 } }
        def outcome_counts(results)
          results
            .group_by { |result| counted_token_type(result) }
            .transform_values { |group| group.map { |result| result[:status] || result[:error] }.tally }
        end

        # @note token_type is caller input, so only types a verifier answered are recorded by name.
        # @param result [Hash] one entry from RawTokenBatch#results
        # @return [String] the token type, or UNSUPPORTED_TOKEN_TYPE_KEY for types no verifier supports
        def counted_token_type(result)
          return UNSUPPORTED_TOKEN_TYPE_KEY if result[:error] == GitlabTokenVerifier::UNSUPPORTED[:error]

          result[:token_type]
        end

        # @param outcomes [Hash{String => Hash{String => Integer}}] outcome counts per token type, from #outcome_counts
        # @return [Hash{String => Integer}] outcome counts summed across token types
        def outcome_totals(outcomes)
          outcomes.values.reduce({}) { |totals, counts| totals.merge(counts) { |_outcome, sum, count| sum + count } }
        end

        def not_found
          ServiceResponse.error(message: 'Not found', reason: :not_found)
        end
      end
    end
  end
end
