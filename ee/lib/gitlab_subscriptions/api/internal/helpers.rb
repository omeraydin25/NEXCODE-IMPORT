# frozen_string_literal: true

module GitlabSubscriptions
  module API
    module Internal
      module Helpers
        def jwt_request?
          headers[Auth::INTERNAL_API_REQUEST_HEADER].present?
        end

        def authenticate_from_jwt!
          unauthorized! unless Auth.verify_api_request(headers)
        end

        # rubocop:disable Gitlab/AvoidCurrentOrganization -- Internal API resolves organization from namespace.
        def set_current_organization_from_namespace(namespace)
          return if ::Current.organization_assigned

          organization =
            ::Organizations::Organization.find_by_id_with_isolation_record(namespace.organization_id)
          not_found!('Organization') unless organization

          ::Current.organization = organization

          check_organization_maintenance_mode!
        end
        # rubocop:enable Gitlab/AvoidCurrentOrganization
      end
    end
  end
end
