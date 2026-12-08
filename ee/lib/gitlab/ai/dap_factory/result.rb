# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      class Result < Data.define(:configuration, :errors, :warnings)
        def valid?
          errors.empty?
        end
      end
    end
  end
end
