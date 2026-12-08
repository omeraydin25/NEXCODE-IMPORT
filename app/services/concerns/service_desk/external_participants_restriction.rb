# frozen_string_literal: true

module ServiceDesk
  module ExternalParticipantsRestriction
    private

    # @note EE overrides this to refuse users who must verify their identity first.
    def external_participants_error; end
  end
end

ServiceDesk::ExternalParticipantsRestriction.prepend_mod
