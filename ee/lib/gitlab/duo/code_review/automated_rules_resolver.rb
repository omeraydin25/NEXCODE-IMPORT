# frozen_string_literal: true

module Gitlab
  module Duo
    module CodeReview
      class AutomatedRulesResolver
        def initialize(project, current_user)
          @project = project
          @current_user = current_user
        end

        def excluded?(merge_request)
          parser = ::Gitlab::Duo::CodeReview::AutomatedRulesParser.new
          resolution = ::Gitlab::Duo::TemplateProjectResolver.new(project).resolve(parser)

          parser.log_invalid_files(project, resolution.files)

          resolution.items.any? { |rules| rules.apply_to?(merge_request) }
        end

        private

        attr_reader :project, :current_user
      end
    end
  end
end
