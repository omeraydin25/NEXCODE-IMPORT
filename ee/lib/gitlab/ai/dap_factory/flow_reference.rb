# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      module FlowReference
        FOUNDATIONAL = %r{\A[a-z0-9_]+/(v\d+|experimental)\z}
        ID = /\A[1-9]\d*\z/
      end
    end
  end
end
