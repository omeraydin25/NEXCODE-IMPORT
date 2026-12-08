# frozen_string_literal: true

module EE
  module Key
    extend ActiveSupport::Concern

    include Auditable
    include ProfilesHelper

    prepended do
      include UsageStatistics

      scope :ldap, -> { where(type: 'LDAPKey') }

      with_options if: :ssh_key_expiration_policy_enabled? do
        validate :validate_expires_at_before_max_expiry_date
      end

      validate :ensure_ssh_keys_enabled, on: :create

      private

      def validate_expires_at_before_max_expiry_date
        if expires_at.blank?
          return errors.add(:key, message: 'has no expiration date but an expiration date is required for SSH keys on this instance. Contact the instance administrator.')
        end

        # when the key is not yet persisted the `created_at` field is nil
        max_expiry_date = (created_at.presence || Time.current) + ::Gitlab::CurrentSettings.max_ssh_key_lifetime.days
        return unless expires_at > max_expiry_date

        errors.add(:key, message: 'has an invalid expiration date. Set a shorter lifetime for the key or contact the instance administrator.')
      end

      def ensure_ssh_keys_enabled
        errors.add(:base, 'SSH keys are disabled for this user') if regular_key? && user && user.ssh_keys_disabled?
      end
    end

    class_methods do
      def regular_key_types
        super.push('LDAPKey')
      end
    end

    def audit_details
      title
    end
  end
end
