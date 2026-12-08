# frozen_string_literal: true

module EE
  module Repositories
    module SetUuidService
      extend ::Gitlab::Utils::Override

      private

      # @return [ApplicationRecord, nil]
      # @note A group wiki's row stores its path without the wiki suffix.
      override :find_record
      def find_record
        group_prefix = "#{::Storage::Hashed::GROUP_REPOSITORY_PATH_PREFIX}/"
        wiki_suffix = ::Gitlab::GlRepository::WIKI.path_suffix
        return super unless disk_path.start_with?(group_prefix) && disk_path.end_with?(wiki_suffix)

        ::GroupWikiRepository.find_by_storage_and_disk_path(storage, disk_path.delete_suffix(wiki_suffix))
      end

      override :uuid_models
      def uuid_models
        [*super, ::GroupWikiRepository]
      end
    end
  end
end
