# frozen_string_literal: true

class AddSlackThreadToCiPipelineChatData < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  def up
    with_lock_retries do
      add_column :ci_pipeline_chat_data, :channel_xid, :text, if_not_exists: true
      add_column :ci_pipeline_chat_data, :thread_ts, :text, if_not_exists: true
      add_column :ci_pipeline_chat_data, :chat_input, :text, if_not_exists: true
    end

    add_text_limit :ci_pipeline_chat_data, :channel_xid, 255
    add_text_limit :ci_pipeline_chat_data, :thread_ts, 255
    add_text_limit :ci_pipeline_chat_data, :chat_input, 500
  end

  def down
    with_lock_retries do
      remove_column :ci_pipeline_chat_data, :channel_xid, if_exists: true
      remove_column :ci_pipeline_chat_data, :thread_ts, if_exists: true
      remove_column :ci_pipeline_chat_data, :chat_input, if_exists: true
    end
  end
end
