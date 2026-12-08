# frozen_string_literal: true

module EE
  module Import
    module Github
      module RefreshOauthTokenService
        extend ::Gitlab::Utils::Override

        private

        # @note Only sync compares the link with the connected user; imports keep the project creator.
        # @return [User, nil]
        override :sync_repository_owner
        def sync_repository_owner
          return super unless credential_only && project.import_sync_repository

          project.import_sync_repository.connected_by_user
        end
      end
    end
  end
end
