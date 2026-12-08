# frozen_string_literal: true

module Ai
  module UserMemory
    module SettingsPage
      def self.available_for?(user)
        return false unless user&.human?
        return false unless ::Feature.enabled?(:duo_user_memory, user)

        Ability.allowed?(user, :access_duo_agentic_chat)
      end
    end
  end
end
