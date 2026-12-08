# frozen_string_literal: true

module API
  module Helpers
    module ProtectedBranchesHelpers
      extend ActiveSupport::Concern
      extend Grape::API::Helpers

      def authorize_create_protected_branch!
        authorize!(:create_protected_branch, user_project)
      end

      def authorize_update_protected_branch!(protected_branch)
        authorize!(:update_protected_branch, protected_branch)
      end

      def authorize_delete_protected_branch!(protected_branch)
        authorize!(:delete_protected_branch, protected_branch)
      end

      params :optional_params_ce do
        optional :allowed_to_push, type: Array[JSON],
          desc: 'Array of deploy keys allowed to push to protected branches. ' \
            'To delete an existing element, include its `id` and set `_destroy` to `true`.' do
          optional :deploy_key_id, type: Integer, desc: 'ID of a deploy key'
          optional :id, type: Integer, desc: 'ID of an existing push access level', documentation: { example: 1 }
          optional :_destroy, type: Grape::API::Boolean, desc: 'Delete the object when true',
            documentation: { example: true }
        end
      end

      params :optional_params_ee do
        # Overridden in EE
      end

      params :optional_params do
        use :optional_params_ce
        use :optional_params_ee
      end
    end
  end
end

API::Helpers::ProtectedBranchesHelpers.prepend_mod_with('API::Helpers::ProtectedBranchesHelpers')
