# frozen_string_literal: true

module Gitlab
  module Graphql
    module Present
      extend ActiveSupport::Concern

      # @note Read once per request: #present runs thousands of times in one GraphQL query.
      # @todo Drop this cache once Feature.enabled? caches its result per request, see
      #   https://gitlab.com/gitlab-org/gitlab/-/merge_requests/271383
      def self.reuse_presenters?
        Gitlab::SafeRequestStore.fetch(:graphql_reuse_presenters) do
          Feature.enabled?(:graphql_reuse_presenters, Feature.current_request)
        end
      end

      prepended do
        # @note Pass `reuse: false` for a presenter that memoizes a relation one field loads and
        #   another field paginates: a connection reorders the relation it receives in place.
        def self.present_using(kls, reuse: true)
          @presenter_class = kls
          @reuse_presenter = reuse
        end

        def self.reuse_presenter?
          return @reuse_presenter if defined?(@reuse_presenter)

          !superclass.respond_to?(:reuse_presenter?) || superclass.reuse_presenter?
        end

        def self.presenter_class
          @presenter_class || superclass.try(:presenter_class)
        end

        def self.present(object, attrs)
          klass = presenter_class
          return object if !klass || object.is_a?(klass)

          klass.new(object, **attrs)
        end
      end

      def unpresented
        unwrapped || object
      end

      def present(object_type, attrs)
        return unless object_type.respond_to?(:present)

        self.unwrapped ||= object
        self.object = presenter_for(object_type, attrs)
      end

      private

      attr_accessor :unwrapped
      # Schema::Object only defines a reader for @object.
      attr_writer :object

      def presenter_for(object_type, attrs)
        return object_type.present(unwrapped, attrs) unless Present.reuse_presenters? && object_type.reuse_presenter?

        # One object can need several presenters: a field's owner type may differ from the
        # object's type, and granular token authorization scopes `current_user` per field,
        # so both belong in the key.
        presented[[object_type.presenter_class, attrs]] ||= object_type.present(unwrapped, attrs)
      end

      def presented
        @presented ||= {}
      end
    end
  end
end
