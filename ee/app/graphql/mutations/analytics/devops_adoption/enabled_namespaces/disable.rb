# frozen_string_literal: true

module Mutations
  module Analytics
    module DevopsAdoption
      module EnabledNamespaces
        class Disable < BaseMutation
          graphql_name 'DisableDevopsAdoptionNamespace'
          description '**Status**: Beta'

          include Mixins::CommonMethods

          authorize_granular_token permissions: :delete_devops_adoption, boundary_type: :group, per_target: true

          argument :id, [::Types::GlobalIDType[::Analytics::DevopsAdoption::EnabledNamespace]],
            required: true,
            description: 'One or many IDs of the enabled namespaces to disable.'

          def resolve(id:, **)
            enabled_namespaces = GlobalID::Locator.locate_many(id)
            if enabled_namespaces.any? { |ns| ns.display_namespace.nil? } &&
                context[:access_token].try(:granular?)
              raise_resource_not_available_error!
            end

            authorize_granular_token_targets!(
              enabled_namespaces.flat_map { |ns| [ns.namespace, ns.display_namespace] }.compact.uniq
            )

            with_authorization_handler do
              service = ::Analytics::DevopsAdoption::EnabledNamespaces::BulkDeleteService
                .new(enabled_namespaces: enabled_namespaces, current_user: current_user)

              response = service.execute

              errors = response.payload[:enabled_namespaces].sum([]) { |ns| errors_on_object(ns) }

              { errors: errors }
            end
          end
        end
      end
    end
  end
end
