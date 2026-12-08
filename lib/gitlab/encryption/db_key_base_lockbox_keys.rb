# frozen_string_literal: true

module Gitlab
  module Encryption
    # Derives per-file Lockbox keys from `db_key_base`: the current key encrypts,
    # and older keys are Lockbox previous versions so existing files still decrypt.
    #
    # Including uploaders define `db_key_base_lockbox_context`, the context each key is derived with.
    module DbKeyBaseLockboxKeys
      # @note Built again so that re-encryption doesn't depend on Lockbox's private, memoized box.
      # @param current_key_only [Boolean] decrypt with the current key only, to tell whether the file
      #   needs re-encrypting
      # @return [Lockbox::Encryptor] the box the uploader encrypts and decrypts with
      def db_key_base_lockbox(current_key_only: false)
        context = db_key_base_lockbox_context
        previous_versions = current_key_only ? [] : db_key_base_lockbox_previous_versions(context)

        Lockbox.new(key: db_key_base_lockbox_key(context), previous_versions: previous_versions, encode: false)
      end

      private

      def db_key_base_lockbox_context
        raise Gitlab::AbstractMethodError, "#{self.class.name} must define #{__method__}"
      end

      def db_key_base_lockbox_key(context)
        derive_db_key_base_lockbox_key(db_key_base_key_provider.encryption_key.secret, context)
      end

      # Newest first, like the decryption order of attr_encrypted attributes
      def db_key_base_lockbox_previous_versions(context)
        current_secret = db_key_base_key_provider.encryption_key.secret

        db_key_base_key_provider.decryption_keys_current_first.map(&:secret).filter_map do |secret|
          next if secret == current_secret

          { key: derive_db_key_base_lockbox_key(secret, context) }
        end
      end

      def derive_db_key_base_lockbox_key(secret, context)
        OpenSSL::HMAC.digest('SHA256', secret, context)
      end

      def db_key_base_key_provider
        Gitlab::Encryption::KeyProvider[:db_key_base]
      end
    end
  end
end
