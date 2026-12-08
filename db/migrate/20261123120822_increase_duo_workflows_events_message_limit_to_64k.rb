# frozen_string_literal: true

class IncreaseDuoWorkflowsEventsMessageLimitTo64k < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  milestone '19.7'

  def up
    # rubocop:disable Migration/PreventLargeBlobInDatabase -- A mailbox message holds the
    # message that starts a turn, which can be the session's goal (limit 65,536). See
    # https://gitlab.com/gitlab-org/gitlab/-/work_items/639602
    add_text_limit :duo_workflows_events, :message, 65_536,
      constraint_name: check_constraint_name(:duo_workflows_events, :message, 'max_length_64K')
    # rubocop:enable Migration/PreventLargeBlobInDatabase
    remove_text_limit :duo_workflows_events, :message,
      constraint_name: check_constraint_name(:duo_workflows_events, :message, 'max_length_16K')
  end

  def down
    # no-op: rows with a message longer than 16,384 characters may exist once the new limit
    # is in use, so re-adding the old constraint would fail validation. See
    # https://docs.gitlab.com/development/database/strings_and_the_text_data_type/#increasing-a-text-limit-constraint-on-an-existing-column
  end
end
