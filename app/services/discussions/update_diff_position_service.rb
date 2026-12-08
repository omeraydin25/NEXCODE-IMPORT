# frozen_string_literal: true

module Discussions
  class UpdateDiffPositionService < BaseService
    def execute(discussion)
      old_position = discussion.position
      result = tracer.trace(old_position)
      return unless result

      position = result[:position]
      outdated = result[:outdated]

      discussion.notes.each do |note|
        if outdated
          note.change_position = position

          note.resolve_without_save(current_user, resolved_by_push: true) if project.resolve_outdated_diff_discussions?
        else
          note.position = position
          note.change_position = nil
        end
      end

      load_outdated_note_line_code(discussion, position) if outdated && current_user

      Note.transaction do
        discussion.notes.each do |note|
          note.save(touch: false)
        end

        if outdated && current_user
          SystemNoteService.diff_discussion_outdated(discussion, project, current_user, position)
        end
      end
    end

    private

    # @note The outdated system note links to the line, and its line code comes from Gitaly. Loading it
    #   here keeps those calls out of the transaction. The checks match
    #   SystemNotes::MergeRequestsService#diff_discussion_outdated, which reuses the memoized line code.
    # @param discussion [Discussion]
    # @param position [Gitlab::Diff::Position, nil]
    # @return [void]
    def load_outdated_note_line_code(discussion, position)
      return unless position&.on_text?
      return unless position.diff_refs && discussion.noteable.version_params_for(position.diff_refs)

      position.line_code(project.repository)
      nil
    end

    def tracer
      @tracer ||= Gitlab::Diff::PositionTracer.new(
        project: project,
        old_diff_refs: params[:old_diff_refs],
        new_diff_refs: params[:new_diff_refs],
        paths: params[:paths]
      )
    end
  end
end
