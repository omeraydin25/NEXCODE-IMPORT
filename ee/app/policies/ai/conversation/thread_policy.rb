# frozen_string_literal: true

module Ai
  module Conversation
    class ThreadPolicy < BasePolicy
      desc 'Thread belongs to the user'
      condition(:thread_belongs_to_user) do
        @user && @subject.user_id == @user.id
      end

      rule { thread_belongs_to_user }.enable :read_duo_conversation
      rule { thread_belongs_to_user }.enable :delete_duo_conversation
    end
  end
end
