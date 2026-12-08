# frozen_string_literal: true

module Mcp
  module Tools
    module Pipelines
      class ValidateCiFileTool < Mcp::Tools::Base::GraphqlTool
        include Mcp::Tools::Concerns::ResourceFinder
        include Mcp::Tools::Concerns::UrlParser

        PARENT_PARAMS = %i[url project_id].freeze

        register_version VERSIONS[:v0_1_0], {
          operation_name: 'ciLint',
          graphql_operation: load_graphql('pipelines/validate_ci_file.mutation.graphql')
        }

        def governed_containers
          [project]
        end

        def build_variables
          # ciLint lints the committed .gitlab-ci.yml when content is blank.
          raise ArgumentError, 'content must not be blank' if params[:content].blank?

          {
            input: {
              projectPath: project.full_path,
              content: params[:content],
              ref: params[:ref]
            }.compact
          }
        end

        private

        def project
          provided = PARENT_PARAMS.select { |key| params[key].present? }

          raise ArgumentError, 'Provide exactly one of: url or project_id' unless provided.one?

          identifier = provided.first == :url ? parse_parent_url(params[:url])[:path] : params[:project_id]

          find_parent_by_id_or_path!(:project, identifier)
        end

        def process_result(result)
          if resource_access_denied?(result)
            return ::Mcp::Tools::Base::Response.error(
              extract_error_messages(result['errors']).join(', '),
              reason: ::Mcp::Tools::Base::Response::Reason::UNAUTHORIZED
            )
          end

          processed_result = super

          return processed_result if processed_result[:isError]

          config = processed_result[:structuredContent]['config']

          return ::Mcp::Tools::Base::Response.error('Operation returned no data') if config.blank?

          payload = {
            valid: config['status'] == 'VALID',
            errors: config['errors'] || [],
            warnings: config['warnings'] || []
          }

          ::Mcp::Tools::Base::Response.success([{ type: 'text', text: Gitlab::Json.dump(payload) }], payload)
        end
      end
    end
  end
end
