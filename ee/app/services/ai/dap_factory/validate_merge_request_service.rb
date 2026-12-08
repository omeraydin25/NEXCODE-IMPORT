# frozen_string_literal: true

module Ai
  module DapFactory
    # Reports what merging the `.gitlab-dap-factory.yml` of a merge request will do, in one note that is
    # updated on every push. Nothing is applied until the file is on the default branch.
    class ValidateMergeRequestService
      include ::Gitlab::Utils::StrongMemoize

      MARKER = '<!-- dap-factory:validation -->'
      MARKDOWN_SPECIAL = /[\\`*_{}\[\]()#+!|<>@~&$:%^.]/

      def initialize(merge_request:)
        @merge_request = merge_request
      end

      def execute
        return ServiceResponse.success(payload: { skipped: true }) unless merge_request.opened?

        note = existing_note

        unless applicable?
          note&.destroy!
          return ServiceResponse.success(payload: { skipped: true })
        end

        body = note_body

        # Written directly rather than through Notes::CreateService on purpose: a status note from the bot
        # should not notify participants or create to-dos on every push.
        if note
          note.update!(note: body) unless note.note == body
        else
          merge_request.notes.create!(project: merge_request.project, author: author, note: body)
        end

        ServiceResponse.success
      end

      private

      attr_reader :merge_request

      def applicable?
        merge_request.source_project.present? &&
          merge_request.source_branch_sha.present? &&
          merge_request.target_branch == merge_request.target_project.default_branch &&
          file_changed?
      end

      def file_changed?
        base_sha = merge_request.diff_base_sha
        return false unless base_sha

        head_sha = merge_request.source_branch_sha
        blobs = merge_request.source_project.repository
          .blobs_at([[base_sha, path], [head_sha, path]], blob_size_limit: 0)
          .to_h { |blob| [blob.commit_id, blob.id] }

        blobs[base_sha] != blobs[head_sha]
      end

      def path
        ::Gitlab::Ai::DapFactory::Configuration::PATH
      end

      def author
        ::Users::Internal.in_organization(merge_request.project.organization).automation_bot
      end
      strong_memoize_attr :author

      def existing_note
        merge_request.notes.authored_by(author).note_starting_with(MARKER).first
      end

      def note_body
        return sync_note_body unless publishing?

        content = file_content(::Gitlab::Ai::DapFactory::Schema::READ_LIMIT)
        return removed_body if content.nil?

        result = ::Ai::Catalog::SoftwareFactories::FileValidator.new(project: merge_request.target_project,
          content: content, check_project: author_can_publish?).validate
        body = result.valid? ? valid_body(result) : invalid_body(result)
        return body if author_can_publish?

        [body, s_('DapSoftwareFactory|Statuses and flows were not checked against the project, because the ' \
          'author of this merge request cannot publish its Software Factory. They are checked when the file is ' \
          'published.')].join("\n\n")
      end

      def author_can_publish?
        Ability.allowed?(merge_request.author, :publish_ai_catalog_software_factory, merge_request.target_project)
      end
      strong_memoize_attr :author_can_publish?

      def publishing?
        ConfigurationFile.publishing?(merge_request.target_project)
      end

      def file_content(limit)
        merge_request.source_project.repository.blob_at(merge_request.source_branch_sha, path, limit: limit)&.data
      end

      def removed_body
        [
          MARKER,
          format(s_('DapSoftwareFactory|**Software Factory:** this merge request removes `%{path}`. ' \
            'When it is merged into `%{branch}`, nothing is published, and a published Software Factory stays as ' \
            'it is.'),
            path: path, branch: target_branch)
        ].join("\n\n")
      end

      def valid_body(result)
        lines = [
          MARKER,
          format(s_('DapSoftwareFactory|**Software Factory:** `%{path}` is valid. When this merge request ' \
            'is merged into `%{branch}`, a new version of the Software Factory is published, provided whoever ' \
            'merges it can publish a Software Factory.'),
            path: path, branch: target_branch)
        ]
        lines << warning_list(result.warnings) if result.warnings.any?
        lines.join("\n\n")
      end

      def invalid_body(result)
        lines = [
          MARKER,
          format(
            ns_('DapSoftwareFactory|**Software Factory:** `%{path}` has %{count} problem. ' \
              'Fix it to publish the Software Factory.',
              'DapSoftwareFactory|**Software Factory:** `%{path}` has %{count} problems. ' \
                'Fix them to publish the Software Factory.',
              result.errors.size),
            path: path, count: result.errors.size
          ),
          message_list(result.errors)
        ]
        lines << warning_list(result.warnings) if result.warnings.any?
        lines.join("\n\n")
      end

      # With `ai_catalog_dap_factories` off, merging runs Sync, so the note reports what Sync will do.
      def sync_note_body
        content = file_content(SyncService::READ_LIMIT)
        return sync_removed_body if content.nil?

        result = ::Gitlab::Ai::DapFactory::Validator.new(content: content, project: project_for_checks).execute
        body = result.valid? ? sync_valid_body(result) : sync_invalid_body(result)
        return body if project_for_checks

        [body, s_('DapSoftwareFactory|Statuses and flows were not checked against the project, because the ' \
          'author of this merge request cannot manage its flow triggers. Sync checks them when the file is ' \
          'merged.')].join("\n\n")
      end

      # Project checks run only for an author who could sync the target themselves; otherwise the note would
      # tell a fork author which flows the target project has enabled.
      def project_for_checks
        target = merge_request.target_project
        allowed = SyncService::TRIGGER_PERMISSIONS.all? do |permission|
          Ability.allowed?(merge_request.author, permission, target)
        end

        target if allowed
      end
      strong_memoize_attr :project_for_checks

      def sync_removed_body
        [
          MARKER,
          format(s_('DapSoftwareFactory|**DAP Software Factory:** this merge request removes `%{path}`. ' \
            'When it is merged into `%{branch}`, Sync deletes every trigger it created, provided whoever ' \
            'merges it can manage flow triggers.'),
            path: path, branch: target_branch)
        ].join("\n\n")
      end

      def sync_valid_body(result)
        lines = [
          MARKER,
          format(s_('DapSoftwareFactory|**DAP Software Factory:** `%{path}` is valid. ' \
            'When this merge request is merged into `%{branch}`, Sync applies it, provided whoever ' \
            'merges it can manage flow triggers.'),
            path: path, branch: target_branch)
        ]
        lines << warning_list(result.warnings) if result.warnings.any?
        lines.join("\n\n")
      end

      def sync_invalid_body(result)
        lines = [
          MARKER,
          format(
            ns_('DapSoftwareFactory|**DAP Software Factory:** `%{path}` has %{count} problem. ' \
              'Sync does not apply the file, and changes no triggers, until it is fixed.',
              'DapSoftwareFactory|**DAP Software Factory:** `%{path}` has %{count} problems. Sync does not apply the ' \
                'file, and changes no triggers, until they are fixed.',
              result.errors.size),
            path: path, count: result.errors.size
          ),
          message_list(result.errors)
        ]
        lines << warning_list(result.warnings) if result.warnings.any?
        lines.join("\n\n")
      end

      def warning_list(warnings)
        [s_('DapSoftwareFactory|Warnings:'), message_list(warnings)].join("\n\n")
      end

      def message_list(messages)
        messages.map do |message|
          text = escape_markdown(message.message)
          message.path ? "- `#{message.path.gsub(%r{[^\w./-]}, '')}`: #{text}" : "- #{text}"
        end.join("\n")
      end

      # Messages quote keys and values from the file, and the note is posted as a bot, so file content must
      # not be able to add links, images, mentions, or new lines and list items.
      def escape_markdown(text)
        text.squish.gsub(MARKDOWN_SPECIAL) { |char| "\\#{char}" }
      end

      def target_branch
        merge_request.target_branch
      end
    end
  end
end
