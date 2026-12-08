# frozen_string_literal: true

module ArtifactRegistry
  # The filter arguments of the Artifact Registry version and manifest lists. Each argument
  # resolves under the client keyword of the same name, so a resolver forwards them unchanged.
  module FiltersLists
    extend ActiveSupport::Concern

    SEARCH_MAX_BYTES = 255

    # Refuses what Artifact Registry would answer 400 for, so a bad search never reaches it.
    class TermValidator < GraphQL::Schema::Validator
      CONTROL_CHARACTER = /[\x00-\x1f\x7f]/

      # @param _object [Object, nil] the object whose field the argument is resolved for
      # @param _context [GraphQL::Query::Context]
      # @param value [String, nil] the search the client sent
      # @return [String, nil] the error message, or nil when the search is valid
      def validate(_object, _context, value)
        return if value.nil? || valid_search?(value)

        "%{validated} must be 1 to #{SEARCH_MAX_BYTES} bytes of valid UTF-8 with no ASCII control character"
      end

      private

      # @note Reads the bytes Artifact Registry receives as UTF-8, whatever encoding the String is tagged with.
      # @param value [String]
      # @return [Boolean]
      def valid_search?(value)
        text = value.b.force_encoding(Encoding::UTF_8)

        text.valid_encoding? && text.bytesize.between?(1, SEARCH_MAX_BYTES) && !text.match?(CONTROL_CHARACTER)
      end
    end

    class_methods do
      # @param noun [String] the plural noun the list holds, for the argument descriptions
      # @param milestone [String] the milestone the including field ships in, for every argument's experiment
      # @param search [Boolean] whether the list takes a search on the version string
      # @return [void]
      def accepts_list_filters(noun:, milestone:, search:)
        argument :created_after, ::Types::TimeType,
          required: false,
          experiment: { milestone: milestone },
          description: "#{noun.capitalize} published at or after the timestamp."

        argument :created_before, ::Types::TimeType,
          required: false,
          experiment: { milestone: milestone },
          description: "#{noun.capitalize} published at or before the timestamp."

        return unless search

        argument :search, GraphQL::Types::String,
          required: false,
          experiment: { milestone: milestone },
          validates: { TermValidator => {} },
          description: 'Search the version strings for this text, ignoring case. ' \
            'Every character matches literally. ' \
            "Takes 1 to #{SEARCH_MAX_BYTES} bytes of UTF-8 with no ASCII control character. " \
            'Artifact Registry refuses it on a remote repository.'

        nil
      end
    end
  end
end
