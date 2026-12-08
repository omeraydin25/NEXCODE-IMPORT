# frozen_string_literal: true

module SecretsManagement
  module Secrets
    module ValueSizeHelpers
      # OpenBao only limits the size of the whole request, so this is the only
      # check for the 10,000 byte limit. If the value write moves from Rails to
      # the client, OpenBao needs a size limit for the request parameter first.
      MAX_SECRET_SIZE = 10_000

      def secret_value_too_large?(secret, value)
        return false if value.nil? || value.bytesize <= MAX_SECRET_SIZE

        secret.errors.add(:base, "Length of secret value exceeds allowed limits (10k bytes).")
        true
      end
    end
  end
end
