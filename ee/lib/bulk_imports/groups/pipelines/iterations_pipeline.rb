# frozen_string_literal: true

module BulkImports
  module Groups
    module Pipelines
      class IterationsPipeline
        include ::BulkImports::Pipeline
        include HexdigestCacheStrategy

        extractor ::BulkImports::Common::Extractors::GraphqlExtractor,
          query: ::BulkImports::Groups::Graphql::GetIterationsQuery

        transformer ::BulkImports::Common::Transformers::ProhibitedAttributesTransformer

        def load(context, data)
          return unless data

          raise ::BulkImports::Pipeline::NotAllowedError unless authorized?

          ::Iterations::CreateService.new(context.group, context.current_user, data).execute
        end

        private

        def authorized?
          Ability.allowed?(context.current_user, :create_iteration, context.group)
        end
      end
    end
  end
end
