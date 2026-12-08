# frozen_string_literal: true

module ArtifactRegistry
  # Turns a failed role assignment lookup into a ResourceNotAvailable error
  # whose `extensions.code` the UI branches on.
  module MapsLookupErrors
    ERROR_CODES = {
      permission_denied: 'denied',
      not_found: 'denied',
      signed_out: 'denied',
      unavailable: 'unavailable',
      timeout: 'unavailable',
      search_too_broad: 'search_too_broad',
      unauthenticated: 'unavailable',
      invalid_request: 'invalid_request'
    }.freeze

    private

    def raise_lookup_error!(result)
      raise_resource_not_available_error!(result.message, { code: ERROR_CODES.fetch(result.reason, 'unknown') })
    end
  end
end
