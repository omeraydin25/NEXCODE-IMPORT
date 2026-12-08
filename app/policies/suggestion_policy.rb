# frozen_string_literal: true

class SuggestionPolicy < BasePolicy
  delegate { @subject.source_project }

  condition(:can_push_to_branch) do
    Gitlab::UserAccess.new(@user, container: @subject.source_project).can_push_to_branch?(@subject.branch)
  end

  condition(:can_read_note) { can?(:read_note, @subject.note) }

  # Push access does not imply read access: the source branch can be on a fork.
  rule { can_push_to_branch & can_read_note }.enable :apply_suggestion
end
