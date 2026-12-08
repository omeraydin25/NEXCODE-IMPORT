# frozen_string_literal: true

module EE
  module Mutations
    module Wikis
      module WikiPageDestroy
        extend ActiveSupport::Concern
        extend ::Gitlab::Utils::Override

        prepended do
          argument :namespace_id,
            ::Types::GlobalIDType[::Group],
            required: false,
            description: 'Global ID of the group the wiki page belongs to.'

          validates exactly_one_of: [:project_id, :namespace_id]

          authorize_granular_token permissions: :delete_wiki,
            boundary_argument: :namespace_id,
            boundary_type: :group
        end

        override :resolve
        def resolve(project_id: nil, namespace_id: nil, **args)
          super(project_id: project_id || namespace_id, **args)
        end
      end
    end
  end
end
