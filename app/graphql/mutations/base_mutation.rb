# frozen_string_literal: true

module Mutations
  class BaseMutation < GraphQL::Schema::RelayClassicMutation
    include Gitlab::Graphql::VersionFilter::FutureFieldFallback
    include Gitlab::Graphql::Authz::AuthorizeGranularToken
    include Gitlab::Graphql::Authorize::AuthorizeResource
    extend Gitlab::Graphql::FeatureCategory
    prepend Gitlab::Graphql::CopyFieldDescription

    ERROR_MESSAGE = 'You cannot perform write operations on a read-only instance'

    field_class ::Types::BaseField
    argument_class ::Types::BaseArgument

    field :errors, [GraphQL::Types::String],
      null: false,
      description: 'Errors encountered during the mutation.',
      scopes: [:api, :read_api, :ai_workflows]

    def self.authorizes_object?
      true
    end

    def self.authorized?(object, context)
      auth = ::Gitlab::Graphql::Authorize::ObjectAuthorization.new(:execute_graphql_mutation, authorization_scopes)
      return true if auth.ok?(:global, context[:current_user],
        scope_validator: context[:scope_validator])

      # in our mutations we raise, rather than returning a null value.
      raise_resource_not_available_error!
    end

    def self.authorization_scopes
      [:api]
    end

    # See: AuthorizeResource#authorized_resource?
    def self.authorization
      @authorization ||= ::Gitlab::Graphql::Authorize::ObjectAuthorization.new(authorize, authorization_scopes)
    end

    def current_user
      context[:current_user]
    end

    def api_user?
      context[:is_sessionless_user]
    end

    # Returns Array of errors on an ActiveRecord object
    def errors_on_object(record)
      record.errors.full_messages
    end

    def ready?(**args)
      raise_resource_not_available_error!(ERROR_MESSAGE) if read_only?

      true
    end

    def read_only?
      Gitlab::Database.read_only?
    end

    def authorized?(**args)
      granular_scope_authorization.authorize!(nil, context, arguments: args)

      super
    end

    # For mutations that declare `authorize_granular_token per_target: true`: checks the token on the
    # project or group of every target. A legacy token is denied where fine-grained tokens are enforced.
    def authorize_granular_token_targets!(containers)
      @granular_token_targets_checked = true
      return unless granular_scope_authorization.checks_token?(context)

      containers = containers.to_a
      ActiveRecord::Associations::Preloader
        .new(records: containers.grep(::Project), associations: :project_namespace).call
      containers.each { |container| granular_scope_authorization.authorize_target!(container, context) }
    end

    # Use this when a denied target should be skipped or reported instead of failing the mutation.
    def granular_token_permits?(container)
      @granular_token_targets_checked = true

      granular_scope_authorization.target_ok?(container, context)
    end

    def call_resolve(args_hash)
      result = super
      return result if !granular_scope_authorization.per_target? || @granular_token_targets_checked

      raise "#{self.class.name} declares `per_target: true` but never checked the token on its targets"
    end

    def load_application_object(argument, id, context)
      ::Gitlab::Graphql::Lazy.new { super }
    end

    def unauthorized_object(error)
      # The default behavior is to abort processing and return nil for the
      # entire mutation field, but not set any top-level errors. We prefer to
      # at least say that something went wrong.
      Gitlab::ErrorTracking.track_exception(error)
      raise_resource_not_available_error!
    end

    def granular_scope_authorization
      ::Gitlab::Graphql::Authz::GranularScopeAuthorization.new(self.class.directives)
    end
  end
end
