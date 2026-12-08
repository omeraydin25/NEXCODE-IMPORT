# frozen_string_literal: true

module Repositories
  # A repository table with the repository_uuid column gitway assigns, see Repositories::SetUuidService.
  module HasUuid
    extend ActiveSupport::Concern

    class_methods do
      def repository_uuid_taken?(uuid)
        where(repository_uuid: uuid).exists?
      end
    end

    # @param uuid [String]
    # @return [String, nil] the uuid the row holds afterwards, or nil if the row is gone
    # @note A conditional update_all, not update!, so two calls racing for the row can't overwrite each other.
    def fill_repository_uuid(uuid)
      return uuid if repository_uuid_row.where(repository_uuid: nil).update_all(repository_uuid: uuid) == 1

      stored_repository_uuid
    end

    # @return [String, nil] the uuid the row holds now, not the loaded attribute, or nil if the row is gone
    def stored_repository_uuid
      repository_uuid_row.pick(:repository_uuid)
    end

    private

    def repository_uuid_row
      self.class.where(self.class.primary_key => id)
    end
  end
end
