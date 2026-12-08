# frozen_string_literal: true

module GroupSaml
  module SamlProvider
    class UpdateService < BaseService
      def audit_name
        "#{super}_update"
      end
    end
  end
end
