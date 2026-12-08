# frozen_string_literal: true

module Users
  class ReservedAiUsernameValidator < ActiveModel::Validator
    PREFIXES = %w[duo- duo_ ai- ai_].freeze

    def validate(record)
      return if record.skip_ai_prefix_validation
      return if record.internal?

      return unless PREFIXES.any? { |prefix| record.username.downcase.start_with?(prefix) }

      record.errors.add(:username, _("starting with 'duo-', 'duo_', 'ai-' or 'ai_' is reserved for GitLab AI " \
        "entities. Please choose a different name."))
    end
  end
end
