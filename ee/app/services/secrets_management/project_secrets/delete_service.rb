# frozen_string_literal: true

module SecretsManagement
  module ProjectSecrets
    class DeleteService < ProjectBaseService
      include Secrets::DeleteServiceHelpers
      include ProjectSecrets::SecretRefresherHelper

      def execute(name)
        execute_secret_deletion(resource: project, name: name)
      end

      private

      delegate :secrets_manager, to: :project

      def read_secret(name)
        ProjectSecrets::ReadMetadataService.new(project, current_user)
          .execute(name, write_capability: BaseSecretsPermission::CAPABILITIES[:delete])
      end

      def delete_rotation_infos(name)
        ProjectSecretRotationInfo.for_secret_name(project, name).delete_all
      end
    end
  end
end
