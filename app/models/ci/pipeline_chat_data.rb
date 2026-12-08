# frozen_string_literal: true

module Ci
  class PipelineChatData < Ci::ApplicationRecord
    include Ci::Partitionable
    include Ci::NamespacedModelName

    self.table_name = 'ci_pipeline_chat_data'

    CHAT_INPUT_LIMIT = 500

    belongs_to :project
    belongs_to :chat_name
    belongs_to :pipeline,
      class_name: 'Ci::Pipeline',
      foreign_key: [:pipeline_id, :partition_id],
      primary_key: [:id, :partition_id],
      inverse_of: :chat_data

    validates :project_id, presence: true
    validates :pipeline_id, presence: true
    validates :chat_name_id, presence: true
    validates :response_url, presence: true
    validates :channel_xid, :thread_ts, length: { maximum: 255 }
    validates :chat_input, length: { maximum: CHAT_INPUT_LIMIT }
  end
end
