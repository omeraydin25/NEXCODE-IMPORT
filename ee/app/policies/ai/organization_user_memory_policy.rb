# frozen_string_literal: true

module Ai
  class OrganizationUserMemoryPolicy < BasePolicy
    condition(:own_memory) { @user&.id == @subject.user_id }

    rule { own_memory }.policy do
      enable :read_ai_user_memory
    end
  end
end
