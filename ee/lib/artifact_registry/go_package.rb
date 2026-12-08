# frozen_string_literal: true

module ArtifactRegistry
  class GoPackage < ValueObject
    include TimeCoercion

    expose_attribute :id, :path

    def last_downloaded_at
      parse_time(@attributes['last_downloaded_at'])
    end
  end
end
