# frozen_string_literal: true

module Users
  # Records a `user_two_factor_recovery_codes_regenerated` audit event when a
  # user generates a new set of two-factor recovery codes, from their profile
  # (`web`) or over SSH with `2fa_recovery_codes` (`ssh`).
  class TwoFactorRecoveryCodesAuditor
    NAME = 'user_two_factor_recovery_codes_regenerated'
    SOURCES = %w[web ssh].freeze

    def initialize(user, source:)
      @user = user
      @source = source.to_s
    end

    def execute
      raise ArgumentError, "Unknown source: #{source}" unless SOURCES.include?(source)

      ::Gitlab::Audit::Auditor.audit(
        name: NAME,
        author: user,
        scope: user.enterprise_group.presence || user,
        target: user,
        message: "Regenerated two-factor authentication recovery codes (#{source})",
        additional_details: { source: source }
      )
    end

    private

    attr_reader :user, :source
  end
end
