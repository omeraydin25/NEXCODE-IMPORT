# frozen_string_literal: true

module EE
  module Repositories
    module GpgKeys
      module UpdateService
        extend ::Gitlab::Utils::Override

        override :execute
        def execute
          super.tap do |result|
            next unless result.success? && result.payload[:updated]

            ::Gitlab::Audit::Auditor.audit(
              name: 'update_gpg_key',
              author: current_user,
              scope: gpg_key.user,
              target: gpg_key,
              message: 'Updated GPG key',
              additional_details: {
                fingerprint: gpg_key.fingerprint,
                added_subkey_fingerprints: result.payload[:added_subkey_fingerprints]
              }
            )
          end
        end
      end
    end
  end
end
