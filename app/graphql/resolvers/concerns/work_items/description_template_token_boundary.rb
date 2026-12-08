# frozen_string_literal: true

module WorkItems
  # Pairs a description template with the project or group a fine-grained token is checked on: the
  # one the user's own check reaches it through, which for an inherited or instance template is the
  # namespace using it rather than the project holding the file.
  module DescriptionTemplateTokenBoundary
    class TemplateWithTokenBoundary < SimpleDelegator
      attr_reader :token_boundary

      def initialize(template, token_boundary)
        super(template)
        @token_boundary = token_boundary
      end
    end

    private

    def with_token_boundary(template, boundary)
      TemplateWithTokenBoundary.new(template, boundary)
    end

    def token_boundary_for(namespace)
      case namespace
      when ::Namespaces::ProjectNamespace then namespace.project
      when ::Group then namespace
      end
    end
  end
end
