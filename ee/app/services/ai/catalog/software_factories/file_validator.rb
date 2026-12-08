# frozen_string_literal: true

module Ai
  module Catalog
    module SoftwareFactories
      # Runs the checks Publish runs, so the Factory Editor and the merge request note report the same errors.
      class FileValidator
        include ::Gitlab::Utils::StrongMemoize

        FILE_KEYS = %w[name description visibility].freeze
        ProjectConfiguration = ::Gitlab::Ai::DapFactory::ProjectConfiguration

        def initialize(project:, content:, current_user: nil, check_project: true)
          @project = project
          @content = content
          @current_user = current_user
          @check_project = check_project
        end

        def validate
          result = checked_result
          return result unless result.valid?
          return result if item.valid?

          result.with(configuration: nil, errors: item_errors) # rubocop:disable CodeReuse/ActiveRecord -- Data#with, not ActiveRecord
        end

        def item
          return unless checked_result.valid?

          ItemBuilder.new(item: published_item, project: project, current_user: current_user,
            configuration: checked_result.configuration).build
        end
        strong_memoize_attr :item

        private

        attr_reader :project, :content, :current_user, :check_project

        def checked_result
          result = ProjectConfiguration::Parsers.parse(content)
          result.valid? ? check_configuration(result) : result
        end
        strong_memoize_attr :checked_result

        def check_configuration(parse_result)
          configuration = parse_result.configuration
          definition_result = ProjectConfiguration::DefinitionChecker.new(configuration, definition).check
          project_result = ProjectConfiguration::ProjectChecker.new(configuration, project).check if check_project
          results = [definition_result, project_result].compact
          errors = results.flat_map(&:errors)

          ::Gitlab::Ai::DapFactory::Result.new(configuration: (definition_result.configuration if errors.empty?),
            errors: errors, warnings: parse_result.warnings + results.flat_map(&:warnings))
        end

        def definition
          ProjectConfiguration::DefinitionChecker.definition_for(published_configuration&.definition_version)
        end

        def published_configuration
          version = published_item&.latest_version
          ProjectConfiguration::Parsers.load(version) if version
        end

        def published_item
          ::Ai::Catalog::Item.software_factory_for(project)
        end
        strong_memoize_attr :published_item

        def item_errors
          # A version error shows twice: as `latest_version` with the reason, and as `versions` with "is invalid".
          item.errors.reject { |error| error.attribute == :versions }.map do |error|
            path = error.attribute.to_s if FILE_KEYS.include?(error.attribute.to_s)

            ::Gitlab::Ai::DapFactory::Validator::Message.new(path: path, code: :invalid_item,
              message: error.full_message)
          end
        end
      end
    end
  end
end
