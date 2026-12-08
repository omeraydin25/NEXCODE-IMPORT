# frozen_string_literal: true

module EE
  module Gitlab
    module Suggestions
      module SuggestionSet
        extend ::Gitlab::Utils::Override

        override :authors
        def authors
          suggestions.map { |suggestion| suggestion.note.posting_user }.uniq
        end
      end
    end
  end
end
