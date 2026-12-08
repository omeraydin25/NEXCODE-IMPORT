# frozen_string_literal: true

module Authn
  module TokenExchange
    # An audience POST /token_exchange can mint tokens for. Each modular service
    # joins by adding an entry to .all rather than a branch in the endpoint, so the
    # endpoint stays generic and iam-sts can take over the same contract. An entry
    # only declares what it is: name, lifetime, extra audiences and who may use it.
    # Which organization a token speaks for is not its business, see
    # OrganizationResolver.
    class Audience
      # What a resource-bound audience grants on the named resource. actions maps each action to the caller's
      # ability and the token scopes that grant it, besides api, which grants all. A session, job token, CI/CD ID
      # token or granular token grants nothing, see credential_can_grant?. authorization_details builds the claim.
      Resource = Struct.new(:model, :read_ability, :global_ability, :actions, :default_actions,
        :authorization_details, :enabled_for, keyword_init: true) do
        # Audience#enabled? gates on the user before the record is found; this gates on the record.
        def enabled_for?(record)
          enabled_for.nil? || enabled_for.call(record)
        end
      end

      attr_reader :name, :max_ttl, :resource

      def self.all
        @all ||= [
          new(
            name: 'gitlab-artifact-registry',
            max_ttl: 12.hours.to_i,
            # Artifact Registry needs Relationships/Lookup API access.
            extra_audiences: [TokenIssuer::DATA_ACCESS_AUDIENCE]
          ),
          new(
            name: 'gitlab-autoflow',
            max_ttl: 12.hours.to_i,
            # The holder can start workflows in its organization's namespace, so only flagged users
            # may mint it, and not from CI jobs, which run as whoever started them. IAM delegation
            # replaces this: https://gitlab.com/gitlab-org/primitives/trigger/-/merge_requests/10
            enabled: ->(user) { Feature.enabled?(:token_exchange_autoflow_audience, user) },
            job_token_allowed: false
          ),
          new(
            name: 'gitlab-repositories',
            # Checked only when minted, so revoking access doesn't reach a token already out,
            # and the lifetime is all that bounds that window. Workhorse reuses each token for its lifetime.
            max_ttl: 15.minutes.to_i,
            enabled: ->(user) { Feature.enabled?(:repositories_token_exchange, user) },
            resource: Resource.new(
              model: ::Project,
              # The user flag alone would let a user mint for any project they can see, including ones whose groups
              # depend on Git access checks minting doesn't run yet: https://gitlab.com/gitlab-org/gitlab/-/work_items/640749
              enabled_for: ->(project) { Feature.enabled?(:repositories_token_exchange_project, project) },
              read_ability: :read_project,
              # Git access can be withheld from a user, which Git over HTTP and SSH check first.
              global_ability: :access_git,
              actions: {
                'read' => { ability: :download_code, scopes: %i[read_repository write_repository] },
                'write' => { ability: :push_code, scopes: %i[write_repository] }
              },
              default_actions: %w[read],
              authorization_details: AuthorizationDetails::Repository
            )
          )
        ].freeze
      end

      def self.find(name)
        all.find { |audience| audience.name == name }
      end

      def self.names
        all.map(&:name)
      end

      def initialize(
        name:, max_ttl:, extra_audiences: [], enabled: ->(_user) { true }, job_token_allowed: true, resource: nil
      )
        @name = name
        @max_ttl = max_ttl
        @extra_audiences = extra_audiences
        @enabled = enabled
        @job_token_allowed = job_token_allowed
        @resource = resource
      end

      # The `aud` claim: this audience plus any the service also needs.
      def audiences
        [name, *@extra_audiences]
      end

      # Whether this user may mint for the audience, typically a feature flag. A resource-bound audience's
      # Resource#enabled_for? then decides per record.
      def enabled?(user)
        @enabled.call(user)
      end

      # Whether a CI job may mint for it. A job runs as the user who started it.
      def job_token_allowed?
        @job_token_allowed
      end
    end
  end
end
