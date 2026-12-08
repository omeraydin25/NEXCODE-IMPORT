# frozen_string_literal: true

module GitlabSubscriptions
  # The params CustomersDot accepts for a request. Each subclass names the JSON schema of one endpoint with `contract`,
  # services report payloads that break it, and specs check stubbed payloads.
  # Error tracking gets the schema messages, which name keys but no values: contracts must not use `x-error`
  # messages or validate maps keyed by user data.
  class PortalRequestParams
    include ActiveModel::Model
    include ActiveModel::Attributes

    ViolationError = Class.new(StandardError)

    class_attribute :contract_name, instance_accessor: false

    attribute :payload

    class << self
      # @param name [Symbol] the schema file name in ee/app/validators/json_schemas
      def contract(name)
        raise ArgumentError, "#{self.name} already has the #{contract_name} contract" if contract_name

        self.contract_name = name

        validates :payload, json_schema: { # rubocop:disable Database/JsonbSizeLimit -- request params, not a column
          filename: name.to_s, hash_conversion: true, detail_errors: true
        }
      end

      # @param payload [Hash] the params sent to CustomersDot
      # @return [Array<String>] the JSON schema errors, which name the keys but never their values
      def violations(payload)
        raise ArgumentError, "#{name} has no contract" unless contract_name

        params = new(payload: payload)
        return [] if params.valid?

        params.errors[:payload].uniq.sort
      end

      # @param payload [Hash] the params sent to CustomersDot
      # @return [void]
      # @note Production only reports: the schema is a hand copy and may be stricter than CustomersDot.
      #   Blocking is tracked in https://gitlab.com/gitlab-org/gitlab/-/work_items/641237.
      def report_violations(payload)
        violations = violations(payload)
        return if violations.empty?

        message = "Params do not match the CustomersDot #{contract_name} request contract: #{violations.join('; ')}"
        ::Gitlab::ErrorTracking.track_and_raise_for_dev_exception(ViolationError.new(message), contract: contract_name)
        nil
      end
    end
  end
end
