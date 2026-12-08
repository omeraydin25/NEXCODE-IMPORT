# frozen_string_literal: true

module ArtifactRegistry
  class ListCount < ValueObject
    MAX_COUNT = 1_000

    expose_attribute :count, :has_more
  end
end
