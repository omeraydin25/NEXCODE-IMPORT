# frozen_string_literal: true

module Gitlab
  module Duo
    # Resolves a Duo configuration file across the projects that apply to a
    # project: the instance Duo template project, the Duo template projects of
    # its groups (root group first), and the project itself. Layers go from the
    # broadest to the most specific.
    #
    # A Gitlab::Duo::TemplateProjectFileParser tells which file to read and how
    # to turn it into items.
    class TemplateProjectResolver
      Layer = Struct.new(:type, :project, keyword_init: true)
      SourceFile = Struct.new(:layer, :project, :ref, :commit_sha, :content, :error, keyword_init: true)
      Resolution = Struct.new(:files, :items, keyword_init: true)

      def initialize(project)
        @project = project
      end

      # @note A project that is in more than one layer is read once, in its most specific layer. A parser
      #   that lets a more specific layer replace a broader one then gives the same result as reading it twice.
      def layers
        (
          instance_layers +
          group_layers +
          [Layer.new(type: :project, project: project)]
        ).reverse.uniq(&:project).reverse
      end

      # @note A layer whose file cannot be read or parsed is skipped, so one broken file
      #   does not drop the other layers. Files are recorded before parsing, so
      #   `files` still names a file that failed to parse, with its parse error.
      def resolve(parser)
        files = []

        items = layers.flat_map do |layer|
          file = read_file(layer, parser)
          next [] unless file

          files << file
          Array(parser.parse(file))
        rescue ::Gitlab::Duo::TemplateProjectFileParser::ParseError => e
          file.error = e.message

          []
        rescue StandardError => e
          Gitlab::ErrorTracking.track_exception(e, project_id: layer.project.id, type: layer.type)

          []
        end

        Resolution.new(files: files, items: parser.merge(items))
      end

      private

      attr_reader :project

      def read_file(layer, parser)
        repository = layer.project.repository
        ref = layer.project.default_branch_or_main
        commit_sha = nil

        if parser.pin_commit?
          commit = repository.commit(ref)
          return unless commit

          commit_sha = commit.sha
        end

        content = repository.blob_data_at(commit_sha || ref, parser.file_path)
        return unless content

        SourceFile.new(layer: layer.type, project: layer.project, ref: ref, commit_sha: commit_sha, content: content)
      end

      def instance_layers
        return [] if ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)

        template_project = ::Gitlab::CurrentSettings.current_application_settings.duo_template_project
        return [] unless template_project

        [Layer.new(type: :instance, project: template_project)]
      end

      def group_layers
        ancestor_duo_template_projects.map do |template_project|
          Layer.new(type: :group, project: template_project)
        end
      end

      def ancestor_duo_template_projects
        return [] unless project.group

        project
          .group
          .self_and_ancestors(hierarchy_order: :desc)
          .with_duo_template_project
          .map { |group| group.namespace_template_setting.duo_template_project }
      end
    end
  end
end
