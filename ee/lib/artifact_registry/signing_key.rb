# frozen_string_literal: true

module ArtifactRegistry
  # The registry generates every key and never returns its private part.
  class SigningKey < ValueObject
    include TimeCoercion

    expose_attribute :id, :name, :algorithm, :fingerprint, :public_key, :default, :origin, :repositories_count,
      :created_by

    def created_at
      parse_time(@attributes['created_at'])
    end
  end
end
