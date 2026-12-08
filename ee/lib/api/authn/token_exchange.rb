# frozen_string_literal: true

module API
  module Authn
    # PoC token-exchange endpoint for modular services. Marked experimental --
    # the surface is expected to be superseded by GATE L2 later
    # (ADR-016 / ADR-019).
    class TokenExchange < ::API::Base
      include APIGuard

      feature_category :system_access

      MAX_EXPIRES_IN_SECONDS = ::Authn::TokenExchange::Audience.all.map(&:max_ttl).max

      # RFC 8693 token type URI for the JWT this endpoint issues.
      ISSUED_TOKEN_TYPE = 'urn:ietf:params:oauth:token-type:jwt'

      # The access tokens whose scopes can grant an action on a resource. A list of what is
      # allowed, so any other kind grants nothing until it is named here. That includes a
      # stateless access token, which no caller needs to mint with yet.
      GRANTING_TOKEN_CLASSES = [
        ::PersonalAccessToken,
        ::OauthAccessToken,
        ::Authn::Tokens::IamOauthToken
      ].freeze

      # So a token limited to reading or writing repositories can mint a repository token.
      # #require_api_scope! keeps them from minting for any audience not bound to a resource.
      allow_access_with_scope :read_repository
      allow_access_with_scope :write_repository

      before do
        authenticate!
      end

      namespace 'token_exchange' do
        desc 'Issue a short-lived JWT for a single modular-service audience' do
          detail 'Issues a short-lived RS256 JWT scoped to one modular-service audience ' \
            '(such as the Artifact Registry). Claims include the requesting user id (sub), ' \
            'organization id, and deployment realm (saas / self-managed). When called with a ' \
            'CI/CD ID token, the claims also carry its build metadata, a target_audience ' \
            'claim in the ID token names the audience, and an ID token older ' \
            "than #{::Authn::TokenExchange::CiIdToken::MAX_AGE.inspect} is refused. Presented to the " \
            'corresponding backend and verified against the instance JWKS. The response uses ' \
            'the RFC 8693 names. token and access_token have the same value, with ' \
            'access_token preferred where possible. For an audience bound to a resource, such as ' \
            'gitlab-repositories, pass the resource and optionally a scope. The token then stores ' \
            'the grant in authorization_details (RFC 9396). The request is refused unless the ' \
            'caller and the credential allow every requested action. A resource that is missing, ' \
            'not visible to the caller or of the wrong type returns 400 with error set to ' \
            'invalid_target and an error_description (RFC 8693).'
          success code: 201, model: ::API::Entities::Authn::TokenExchange
          failure [
            { code: 400, message: 'Bad Request' },
            { code: 401, message: 'Unauthorized' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Not found' },
            { code: 409, message: 'Conflict' },
            { code: 429, message: 'Too many requests' }
          ]
          tags %w[token_exchange]
        end
        route_setting :lifecycle, :experiment
        # Internal-only endpoint -- not exposed via the granular PAT system.
        # All existing PATs (legacy or granular) can call this endpoint without
        # needing to opt into a per-endpoint permission. An audience bound to a
        # resource still refuses a granular PAT, which has no action mapping yet.
        # skip_job_token_policies: this endpoint does not act on a project
        # resource (no read_*/admin_* policy from ci_job_token_policies.json fits).
        # The job token is only the auth credential; the token we mint is
        # scoped via `audience`.
        route_setting :authorization,
          skip_granular_token_authorization: :modular_service_token_exchange,
          skip_job_token_policies: true
        # AR auth interface agreement R1: must accept CI job tokens.
        # The endpoint is not project-scoped, so any job token authenticates as
        # the user who runs the job (current_user becomes job.user). An audience
        # bound to a resource refuses them, until job token policies map to its actions.
        #
        # Deploy tokens are deliberately NOT enabled here: DeployToken is not a
        # User, so our User-shaped payload (sub, gitlab_organization_id) doesn't
        # apply. R1 lists deploy tokens but R3 ("the principal's GitLab ID") has
        # no defined shape for non-User callers. Tracked as a follow-up.
        #
        # ADR-020 R1: a CI/CD ID token whose `aud` is this endpoint's URL. AutoFlow
        # refuses it like any CI caller (see #authorize_audience!).
        route_setting :authentication, job_token_allowed: true, ci_id_token_allowed: true
        params do
          optional :audience, type: String,
            values: ::Authn::TokenExchange::Audience.names,
            desc: 'Target service audience. Required unless a CI/CD ID token names it in its ' \
              'target_audience claim. When both are sent, they must match.'
          optional :expires_in, type: Integer,
            values: 1..MAX_EXPIRES_IN_SECONDS,
            default: ::Authn::TokenExchange::TokenIssuer::DEFAULT_TTL_SECONDS,
            desc: 'Requested token lifetime in seconds. ' \
              'The granted lifetime may be shorter than requested depending on the ' \
              'authentication method used to call this endpoint or the audience. For an ' \
              'audience bound to a resource, it never outlasts the token used to request it.'
          optional :organization_id, type: Integer,
            desc: 'ID of the organization to mint the token for. ' \
              'Required for Artifact Registry when the caller belongs to more than one.'
          optional :resource, type: String, limit: 255,
            desc: 'Global ID of the resource the token grants access to, such as gid://gitlab/Project/1. ' \
              'Required for gitlab-repositories, ignored for other audiences.'
          optional :scope, type: String, limit: 255,
            desc: 'Space-separated actions to grant on the resource. For gitlab-repositories, ' \
              'read, write, or both. Defaults to read. Ignored for other audiences.'
        end
        helpers do
          # Counts callers in several Artifact Registry organizations that did
          # not pass organization_id. Expected to drop to zero once glab sends it.
          def ambiguous_organization_counter
            ::Gitlab::Metrics.counter(
              :token_exchange_ambiguous_organization_total,
              'Token exchange requests refused because the audience could not pick one ' \
                'organization for the caller'
            )
          end

          # The service an ID token names in `target_audience` wins, so a leaked token only
          # mints for that service. The parameter may repeat the claim, not change it.
          def audience_name!(id_token)
            claimed = id_token&.target_audience
            requested = declared_params[:audience]

            # The same body Grape returned while the parameter was required.
            error!('audience is missing, audience does not have a valid value', 400) unless claimed || requested

            if claimed && requested && claimed != requested
              error!('audience does not match the target_audience claim of the CI/CD ID token', 400)
            end

            claimed || requested
          end

          # An audience that is off for this caller, or closed to job tokens, answers
          # as an unknown one, so a caller cannot tell it exists.
          def authorize_audience!(audience)
            return if audience&.enabled?(current_user) && (audience.job_token_allowed? || !ci_caller?)

            error!('audience does not have a valid value', 400)
          end

          # A CI/CD ID token is issued to a job, so it counts as a CI caller too.
          def ci_caller?
            current_authenticated_job.present? || current_ci_id_token.present?
          end

          # An ID token is trusted for its claims alone, so its project may be gone. For Artifact
          # Registry only, a project under a linked group mints for the linking organization.
          def ci_caller_organization_id(audience)
            project =
              if current_authenticated_job
                current_authenticated_job.project
              else
                ::Project.find_by_id(current_ci_id_token.job_claims[:project_id]) || not_found!('Project')
              end

            if audience.name == ::ArtifactRegistry::TokenExchange::AR_AUDIENCE
              linked = ::ArtifactRegistry::TopLevelGroups.linked_organization_for(project)
              return linked.id if linked
            end

            project.organization_id
          end

          # Revoking the credential, or the caller's access, does not reach a token already
          # minted, so it never outlives the credential. A job token is bounded by its job instead.
          # Only an audience bound to a resource is capped by an access token for now: Artifact
          # Registry clients may not mint again before an hour-long OAuth token runs out.
          def credential_ttl_ceiling!(audience)
            return job_token_ttl_ceiling!(current_authenticated_job) if current_authenticated_job
            return unless audience.resource

            expires_at = access_token.try(:expires_at)
            return unless expires_at

            # A PAT's expires_at is a Date, which Expirable compares as midnight UTC.
            remaining = expires_at.to_datetime.to_i - Time.current.to_i
            unauthorized! unless remaining > 0

            remaining
          end

          # A job token must not mint a credential that outlives its job. Past
          # the deadline the runner has already killed the script, so refuse
          # rather than grant a window the caller could keep renewing.
          def job_token_ttl_ceiling!(job)
            deadline = job.started_at && job.timeout_value && (job.started_at + job.timeout_value.seconds)
            # Deadline unknown: the default, not the endpoint cap.
            return ::Authn::TokenExchange::TokenIssuer::DEFAULT_TTL_SECONDS unless deadline

            remaining = (deadline - Time.current).to_i
            forbidden!(_('The job that requested this token has exceeded its timeout.')) unless remaining > 0

            remaining
          end

          def id_token_ttl_ceiling!(id_token)
            remaining = (id_token.expires_at - Time.current).to_i
            # The same status the finder returns for an expired ID token.
            unauthorized!('The CI/CD ID token that requested this token has expired.') unless remaining > 0

            remaining
          end

          def credential_type
            return 'ci_job_token' if current_authenticated_job
            return 'ci_id_token' if current_ci_id_token

            token = access_token
            return 'stateless_access_token' if token.is_a?(::Authn::Tokens::StatelessAccessToken)
            return 'oauth' if token.is_a?(::OauthAccessToken) || token.is_a?(::Authn::Tokens::IamOauthToken)
            return 'other' unless token.is_a?(::PersonalAccessToken)
            return 'resource_access_token' if token.user.project_bot?
            return 'service_account_pat' if token.user.service_account?

            token.granular? ? 'granular_pat' : 'pat'
          end

          # RFC 8693 section 2.2.2: a resource the server won't issue a token for is a 400
          # invalid_target. One answer for a missing, hidden or wrong-type resource, so they
          # can't be told apart.
          def invalid_target!(description = 'The resource is not available.')
            error!({ error: 'invalid_target', error_description: description }, 400)
          end

          def find_resource!(audience)
            gid = GlobalID.parse(declared_params[:resource].to_s)
            invalid_target! unless gid
            # Compared by name: model_class would constantize whatever type the caller sent.
            invalid_target! unless gid.model_name == audience.resource.model.name

            # A missing and a hidden resource answer the same, so neither reveals the other.
            record = begin
              GlobalID::Locator.locate(gid)
            rescue ActiveRecord::RecordNotFound
              nil
            end
            invalid_target! unless record && can?(current_user, audience.resource.read_ability, record)

            record
          end

          def requested_actions(audience)
            actions = declared_params[:scope].to_s.split.uniq.presence || audience.resource.default_actions
            unknown = actions - audience.resource.actions.keys
            bad_request!("Unknown scope: #{unknown.join(' ')}") if unknown.any?

            actions
          end

          # A session, a job token, a CI/CD ID token and a granular token have no action mapping
          # yet, so they grant nothing. A CI caller is refused first: its request can carry an
          # access token beside the job token, which is resolved but never validated.
          def credential_can_grant?
            return false if ci_caller?

            GRANTING_TOKEN_CLASSES.any? { |klass| access_token.is_a?(klass) } && !access_token.try(:granular?)
          end

          # The credential's own limits, on top of the caller's abilities. A token with the api
          # scope grants every action, and read_repository or write_repository grant only their own.
          # Only asked of a credential that #credential_can_grant? let through.
          def credential_allows?(action, record)
            return false unless (access_token.scopes.to_a.map(&:to_sym) & [:api, *action[:scopes]]).any?

            # A group can refuse legacy tokens, which Git over HTTP enforces the same way.
            ::Authz::Tokens::AuthorizeGranularScopesService.new(
              boundaries: ::Authz::Boundary.for(record),
              permissions: action[:ability],
              token: access_token
            ).execute.success?
          end

          # A token with a repository scope but no api scope mints only for an audience bound to a
          # resource. Other credentials, granular PATs included, are unaffected.
          def require_api_scope!(audience)
            # A CI caller's credential is its job, whatever access token the request also carries.
            return if audience.resource || ci_caller?

            scopes = Array(access_token.try(:scopes)).map(&:to_sym)
            return if scopes.include?(:api) || !scopes.intersect?(%i[read_repository write_repository])

            forbidden!('This audience needs a token with the api scope.')
          end

          # Grants each requested action only when both the caller and the
          # credential allow it, so the token never does more than the one that asked.
          def authorize_resource_grant!(audience)
            if declared_params[:resource].blank?
              bad_request!("A resource is required for the #{audience.name} audience.")
            end

            actions = requested_actions(audience)
            # Before the lookup, so a pipeline can't use its user's access to probe which projects exist.
            forbidden!("This credential cannot grant #{actions.join(' or ')} access.") unless credential_can_grant?

            authorize!(audience.resource.global_ability)
            record = find_resource!(audience)

            actions.each do |action|
              definition = audience.resource.actions.fetch(action)
              forbidden!("This credential cannot grant #{action} access.") unless credential_allows?(definition, record)

              authorize!(definition[:ability], record)
            end

            # After every access check, so only a caller who would get a token learns the project isn't enabled yet.
            unless audience.resource.enabled_for?(record)
              invalid_target!('The audience is not enabled for this resource.')
            end

            [record, actions]
          end

          # A composite identity caller is a service account acting for a user. Every audience
          # mints a token backed by one user's own permissions, so refuse them rather than
          # mint a token that names only one of the two principals.
          def refuse_composite_caller!
            return if ::Gitlab::Auth::Identity.resolve_composite_identity_actor(current_user) == current_user

            forbidden!('The token exchange is not available to composite identity callers.')
          end
        end

        post do
          refuse_composite_caller!

          id_token = current_ci_id_token
          audience = ::Authn::TokenExchange::Audience.find(audience_name!(id_token))
          authorize_audience!(audience)
          require_api_scope!(audience)

          check_rate_limit!(:token_exchange, scope: { user: current_user })

          ttl = [declared_params[:expires_in], audience.max_ttl, credential_ttl_ceiling!(audience)].compact.min
          ttl = [ttl, id_token_ttl_ceiling!(id_token)].min if id_token
          if audience.resource
            record, actions = authorize_resource_grant!(audience)
            authorization_details = audience.resource.authorization_details.build(record, actions)
            # Checked after the caller's access, so it says nothing about a project they can't see.
            invalid_target!('The repository has no repository_uuid yet.') unless authorization_details
          end

          # Never the X-GitLab-Organization-ID header: nothing verifies it.
          organization =
            begin
              ::Authn::TokenExchange::OrganizationResolver.new(
                current_user, audience: audience.name, organization_id: declared_params[:organization_id],
                resource_organization: record&.organization
              ).execute
            rescue ::Authn::TokenExchange::OrganizationResolver::AmbiguousOrganizationError => e
              ambiguous_organization_counter.increment(audience: audience.name)
              conflict!(e.message)
            rescue ::Authn::TokenExchange::OrganizationResolver::OrganizationNotFoundError
              not_found!('Organization')
            end

          # A CI caller only mints for its own project's organization, or for Artifact
          # Registry the Organization that links its root group, named or inferred, so
          # editing a pipeline can't reach another organization the job's user belongs
          # to. The no-Artifact-Registry fallback reaches nothing.
          if ci_caller? &&
              organization.id != ci_caller_organization_id(audience) &&
              organization.artifact_registry_activated?
            not_found!('Organization')
          end

          token = ::Authn::TokenExchange::TokenIssuer.new(
            audiences: audience.audiences,
            user: current_user,
            organization: organization,
            ttl: ttl,
            job_claims: id_token&.job_claims,
            authorization_details: authorization_details
          ).token

          track_event(
            'issue_token_exchange_token',
            user: current_user,
            additional_properties: { label: audience.name, property: credential_type }
          )

          present(
            {
              access_token: token,
              issued_token_type: ISSUED_TOKEN_TYPE,
              token_type: 'Bearer',
              expires_in: ttl,
              scope: actions&.join(' '),
              # Same value as access_token. Artifact Registry clients read it today, and Docker's token auth
              # flow expects it too: https://gitlab.com/gitlab-org/gitlab/-/issues/604870
              token: token
            },
            with: ::API::Entities::Authn::TokenExchange
          )
        end
      end
    end
  end
end
