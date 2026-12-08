# frozen_string_literal: true

module API
  module Entities
    class IssuableEntity < Grape::Entity
      expose :id,
        documentation: { type: 'Integer', format: 'int64', example: 84, desc: 'ID of the issue or merge request.' }
      expose :iid,
        documentation: { type: 'Integer', example: 14,
                         desc: 'Internal ID of the issue or merge request in the project.' }
      expose :project_id,
        documentation: {
          type: 'Integer', format: 'int64', example: 4,
          desc: 'ID of the project that contains the issue or merge request. For a merge request, the target project.'
        } do |entity|
        entity&.project.try(:id)
      end
      expose :title,
        documentation: {
          type: 'String', example: 'Impedit et ut et dolores vero provident ullam est',
          desc: 'Title of the issue or merge request.'
        }
      expose :description,
        documentation: {
          type: 'String', example: 'Repellendus impedit et vel velit dignissimos.',
          desc: 'Description of the issue or merge request.'
        }
      expose :state,
        documentation: {
          type: 'String', example: 'closed',
          desc: 'State of the issue or merge request. Issues can be `opened` or `closed`. Merge requests can be ' \
            '`opened`, `closed`, `merged` or `locked`.'
        }
      expose :created_at,
        documentation: {
          type: 'DateTime', example: '2022-08-17T12:46:35.053Z',
          desc: 'Timestamp of when the issue or merge request was created.'
        }
      expose :updated_at,
        documentation: {
          type: 'DateTime', example: '2022-11-14T17:22:01.470Z',
          desc: 'Timestamp of when the issue or merge request was last updated.'
        }

      def presented
        lazy_issuable_metadata

        super
      end

      def issuable_metadata
        options.dig(:issuable_metadata, object.id) || lazy_issuable_metadata
      end

      protected

      # This method will preload the `issuable_metadata` for the current
      # entity according to the current top-level entity options, such
      # as the current_user.
      def lazy_issuable_metadata
        BatchLoader.for(object).batch(key: [current_user, :issuable_metadata]) do |models, loader, args|
          current_user = args[:key].first

          issuable_metadata = Gitlab::IssuableMetadata.new(current_user, models)
          metadata_by_id = issuable_metadata.data

          models.each do |issuable|
            loader.call(issuable, metadata_by_id[issuable.id])
          end
        end
      end

      private

      def current_user
        options[:current_user]
      end
    end
  end
end
