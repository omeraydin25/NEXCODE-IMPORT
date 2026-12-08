# frozen_string_literal: true

module Ai
  module DapFactory
    # The Review stage starts from merge request events, so it needs automatic Duo Code Review on.
    class AutoReview
      include ::Gitlab::Utils::StrongMemoize

      attr_reader :project

      def initialize(project)
        @project = project
      end

      def available?
        code_review_availability.available?
      end

      def enabled?
        available? && project.auto_duo_code_review_enabled
      end

      def decisions_available?
        code_review_availability.decisions_settings_available?
      end
      strong_memoize_attr :decisions_available?

      def decisions_enabled?
        decisions_available? && project.duo_code_review_decisions_enabled
      end

      def locked?
        project.project_setting.auto_duo_code_review_enabled_locked?
      end

      def decisions_locked?
        project.project_setting.duo_code_review_decisions_enabled_locked?
      end

      private

      def code_review_availability
        ::Gitlab::Duo::CodeReview::Availability::Project.new(project)
      end
      strong_memoize_attr :code_review_availability
    end
  end
end
