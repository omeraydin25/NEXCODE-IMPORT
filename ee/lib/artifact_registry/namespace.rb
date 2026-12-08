# frozen_string_literal: true

module ArtifactRegistry
  # Value object for a namespace returned by the AR GitLab API
  # (GET /api/gitlab/v1/namespaces/:uuid). `id` is AR's namespace UUID.
  # `status` is passed through raw and unvalidated so unrecognized values
  # reach the frontend's fallback instead of raising.
  class Namespace < ValueObject
    include TimeCoercion

    PURGED_STATUS = 'purged'

    expose_attribute :id, :slug, :platform, :entity_type, :entity_id, :billing_entity_type, :status

    # @note AR types every anchor field as a JSON string, and provisioning coerces the billing
    #   entity's integer id to one, so this reader returns it as an Integer. Like created_at, a
    #   missing or non-integer value reads as nil rather than raising.
    # @return [Integer, nil]
    def billing_entity_id
      value = @attributes['billing_entity_id']
      return unless value

      Integer(value.to_s, 10, exception: false)
    end

    def created_at
      parse_time(@attributes['created_at'])
    end
  end
end
