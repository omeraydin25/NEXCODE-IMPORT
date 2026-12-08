# frozen_string_literal: true

module Sbom
  module ExportSerializers
    class JsonService
      def initialize(report, separate_component_group_and_name: false)
        @report = report
        @separate_component_group_and_name = separate_component_group_and_name
      end

      def execute
        json_entity = Sbom::SbomEntity.represent(
          report,
          separate_component_group_and_name: @separate_component_group_and_name
        )
        schema_validator = Gitlab::Ci::Parsers::Sbom::Validators::CyclonedxSchemaValidator.new(
          json_entity.as_json.with_indifferent_access
        )

        if schema_validator.valid?
          ServiceResponse.success(payload: json_entity)
        else
          ServiceResponse.error(
            message: schema_validator.errors,
            payload: json_entity,
            reason: :schema_invalid
          )
        end
      end

      private

      attr_reader :report
    end
  end
end
