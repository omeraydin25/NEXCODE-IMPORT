# frozen_string_literal: true

module Gitlab
  module Duo
    module RiskAssessment
      # Parses an MR risk assessment criteria file into areas. Use it with
      # Gitlab::Duo::TemplateProjectResolver#resolve. A project cannot lower the minimum level of a
      # group's area by defining the same area again.
      class AreasParser < ::Gitlab::Duo::TemplateProjectFileParser
        FILE_PATH = ".gitlab/duo/mr-risk-assessment-criteria.yaml"
        SUPPORTED_VERSION = 1

        UnsupportedVersionError = Class.new(ParseError)
        InvalidFormatError = Class.new(ParseError)

        def file_path
          FILE_PATH
        end

        # @note The audit record links to the criteria file at the commit used.
        def pin_commit?
          true
        end

        # @note Areas with the same name and file filters stay separate, but all of them use the highest minimum level.
        def merge(areas)
          levels = areas.select(&:valid?).group_by(&:merge_key).transform_values do |group|
            group.filter_map(&:minimum_level).max_by { |level| Area::RISK_LEVELS.index(level) }
          end

          areas.map do |area|
            next area unless area.valid?

            level = levels[area.merge_key]
            level == area.minimum_level ? area : area.with_minimum_level(level)
          end
        end

        def parse(file)
          content = load_yaml(file.content)

          version = content['version']
          raise UnsupportedVersionError, "unsupported version: #{version}" unless version == SUPPORTED_VERSION

          areas = content['areas']
          raise InvalidFormatError, "'areas' must be a list" unless areas.is_a?(Array)

          areas.map do |area|
            attributes = area.is_a?(Hash) ? area : {}

            Area.new(
              name: attributes['name'],
              file_filters: attributes['fileFilters'],
              minimum_level: attributes['minimumLevel'],
              criteria: attributes['criteria'],
              layer: file.layer,
              project_id: file.project.id,
              commit_sha: file.commit_sha
            )
          end
        end
      end
    end
  end
end
