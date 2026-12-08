# frozen_string_literal: true

module Banzai
  # Extract possible GFM references from an arbitrary String for further processing.
  class ReferenceExtractor
    def initialize
      @texts_and_contexts = []
    end

    def analyze(text, context = {})
      @texts_and_contexts << { text: text, context: context }
    end

    def references(type, project, current_user, ids_only: false)
      context = RenderContext.new(project, current_user, reference_resolver: reference_resolver)
      processor = Banzai::ReferenceParser[type].new(context)

      reference_resolver.resolving do
        processor.process(html_documents, ids_only: ids_only).tap do |refs|
          refs[:visible].load if refs[:visible].is_a?(ActiveRecord::Relation)
        end
      end
    end

    def reset_memoized_values
      @html_documents     = nil
      @reference_resolver = nil
      @texts_and_contexts = []
    end

    private

    def reference_resolver
      return ReferenceResolver.new if @texts_and_contexts.empty?

      @reference_resolver ||= ReferenceResolver.from_context(@texts_and_contexts.first[:context])
    end

    def html_documents
      # This ensures that we don't memoize anything until we have a number of
      # text blobs to parse.
      return [] if @texts_and_contexts.empty?

      @html_documents ||= Renderer.cache_collection_render(@texts_and_contexts)
        .map { |html| Nokogiri::HTML5.fragment(html) }
    end
  end
end
