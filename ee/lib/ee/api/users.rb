# frozen_string_literal: true

module EE
  module API
    module Users
      extend ActiveSupport::Concern

      prepended do
        resource :users do
          desc 'Delete the phone number of a user' do
            detail 'Deletes the phone number a user provided for identity verification. If phone number verification ' \
              'is required, the user must verify a phone number again. This action creates a ' \
              '`phone_number_validation_deleted` audit event. Administrators only. GitLab.com only. ' \
              'This feature was introduced in GitLab 19.7.'
            success code: 204
            failure [
              { code: 401, message: 'Unauthorized' },
              { code: 403, message: 'Forbidden' },
              { code: 404, message: 'Not found' },
              { code: 412, message: 'Precondition failed' }
            ]
            tags ['users']
          end
          params do
            requires :id, type: Integer, desc: 'ID of the user.'
          end
          route_setting :authorization, permissions: :delete_phone_number_validation, boundary_type: :instance,
            assignable_when: [:admin, :saas]
          delete ':id/phone_number', feature_category: :instance_resiliency do
            not_found! unless ::Gitlab::Saas.feature_available?(:identity_verification)

            authenticated_as_admin!

            user = ::User.find_by_id(params[:id])
            not_found!('User') unless user

            phone_number_validation = user.phone_number_validation
            not_found!('Phone number') unless phone_number_validation

            destroy_conditionally!(phone_number_validation) do |record|
              record.destroy!

              ::Gitlab::Audit::Auditor.audit(
                name: 'phone_number_validation_deleted',
                author: current_user,
                scope: user,
                target: user,
                message: 'Deleted phone number used for identity verification'
              )
            end
          end
        end
      end
    end
  end
end
