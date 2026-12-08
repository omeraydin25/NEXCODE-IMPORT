# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      class Message < Data.define(:path, :code, :message)
      end
    end
  end
end
