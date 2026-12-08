# frozen_string_literal: true

module Ai
  module DuoWorkflows
    class Event < ::ApplicationRecord
      include ::Ai::DuoWorkflows::SyncWorkflowAttributes

      UUID_REGEXP = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i
      MESSAGE_MAX_LENGTH = 65_536
      # The column allows 64K for mailbox messages. Other event types keep the limit they had.
      LEGACY_MESSAGE_MAX_LENGTH = 16_384
      # A mailbox message can be the goal of a session, so it has the byte limit of the goal too.
      MAILBOX_MESSAGE_MAX_BYTESIZE = Workflow::GOAL_MAX_BYTESIZE

      self.table_name = :duo_workflows_events

      MailboxLockTimeoutError = Class.new(StandardError)

      belongs_to :workflow, class_name: 'Ai::DuoWorkflows::Workflow'
      belongs_to :project, optional: true
      belongs_to :namespace, optional: true

      validates :event_type, presence: true
      validates :event_status, presence: true
      validates :message, length: { maximum: MESSAGE_MAX_LENGTH }, if: :mailbox_message?
      validates :message, length: { maximum: LEGACY_MESSAGE_MAX_LENGTH }, unless: :mailbox_message?
      validates :message, bytesize: { maximum: -> { MAILBOX_MESSAGE_MAX_BYTESIZE } }, if: :mailbox_message?
      validates :correlation_id_value, uniqueness: { scope: :project_id }, allow_nil: true,
        format: { with: UUID_REGEXP, message: 'must be a valid UUID', if: :correlation_id_value? }
      validates :correlation_id_value, presence: true, if: :mailbox_message?
      validates :delivery, absence: true, unless: :mailbox_message?

      alias_attribute :correlation_id, :correlation_id_value

      # A `mailbox_message` is user input that GitLab keeps for the session. It stays `queued`
      # until a checkpoint consumes it, or it is `returned` to the user when the session stops first.
      enum :event_type, {
        pause: 0, resume: 1, stop: 2, message: 3, response: 4, require_input: 5, mailbox_message: 6
      }
      enum :event_status, { queued: 0, delivered: 1, consumed: 2, returned: 3 }
      # How a mailbox message that arrives while a turn runs reaches the agent: a `steer` joins
      # the running turn before its next model call, a `follow_up` waits for the turn to end. It is
      # empty for the message that starts a turn, which belongs to the turn about to run.
      enum :delivery, { steer: 0, follow_up: 1 }, prefix: true

      # GitLab writes mailbox messages itself, so a client cannot create one.
      CLIENT_EVENT_TYPES = (event_types.keys - %w[mailbox_message]).freeze

      scope :queued, -> { where(event_status: event_statuses[:queued]) }
      scope :delivered, -> { where(event_status: event_statuses[:delivered]) }
      scope :queued_mailbox_messages, -> { queued.mailbox_message.order(:id) }

      # @note Any status counts, so a stopped turn keeps the session on the mailbox.
      # @param workflow [Ai::DuoWorkflows::Workflow] the session
      # @return [Boolean] whether the session's user messages are mailbox messages
      def self.mailbox_messages?(workflow:)
        mailbox_message.exists?(workflow: workflow)
      end

      # The correlation ID is the message ID, so a mailbox message always has one. It is stored in
      # lower case, because the unique index would take the upper-case form of an ID as a second message.
      before_validation :assign_correlation_id, on: :create, if: :mailbox_message?
      before_validation :downcase_correlation_id, if: :mailbox_message?

      # @note Locks the workflow row: two concurrent starts write one message, and the check reads the primary.
      # @param workflow [Ai::DuoWorkflows::Workflow] the session whose turn starts with its goal
      # @return [Ai::DuoWorkflows::Event, nil] the new queued message, or nil when one is queued already
      def self.queue_turn_start_message!(workflow:)
        transaction do
          Workflow.id_in(workflow.id).lock('FOR NO KEY UPDATE').pick(:id)
          next if workflow.events.queued_mailbox_messages.exists?

          workflow.events.create!(event_type: :mailbox_message, event_status: :queued, message: workflow.goal)
        end
      end

      # @note Locks the workflow row, so a stop that hands the session's messages back runs before or after it.
      #   No check for a queued message: every reply is a message of its own.
      # @param workflow [Ai::DuoWorkflows::Workflow] the session, in the status the reply was accepted for
      # @param text [String] the reply
      # @raise [MailboxLockTimeoutError] if the workflow row cannot be locked in time
      # @return [Ai::DuoWorkflows::Event, nil] the new queued message, or nil when the session left that status
      def self.queue_reply_message!(workflow:, text:)
        transaction do
          next unless Workflow.id_in(workflow.id).with_status(workflow.status_name).lock('FOR NO KEY UPDATE').pick(:id)

          workflow.events.create!(event_type: :mailbox_message, event_status: :queued, message: text)
        end
      # rubocop:disable Database/RescueQueryCanceled -- hides no slow query: the reply answers busy, and a retry works
      rescue ActiveRecord::LockWaitTimeout, ActiveRecord::QueryCanceled, ActiveRecord::Deadlocked
        # rubocop:enable Database/RescueQueryCanceled
        raise MailboxLockTimeoutError
      end

      # @param workflow [Ai::DuoWorkflows::Workflow] the session the message was written for
      # @param message [Ai::DuoWorkflows::Event] the message of a start that failed
      def self.remove_queued_mailbox_message(workflow:, message:)
        workflow.events.queued.mailbox_message.id_in(message.id).delete_all
      end

      # @note Call it in the transaction that must commit with the messages. The row locks make a
      #   concurrent writer of these messages wait for that commit, and the ID order stops a
      #   deadlock between two callers. A workflow delete locks the workflow row before the events.
      # @param workflow [Ai::DuoWorkflows::Workflow] the workflow that must have the messages
      # @param message_ids [Array<String>] correlation IDs of mailbox messages, in any letter case
      # @return [Boolean] false, with no row changed, unless every ID is a queued or consumed message
      def self.consume_mailbox_messages(workflow:, message_ids:)
        # A mailbox message stores its correlation ID in lower case.
        message_ids = message_ids.map(&:downcase).uniq

        transaction do
          messages = mailbox_message.where(workflow: workflow, correlation_id_value: message_ids)
            .select(:id, :event_status).order(:id).lock('FOR NO KEY UPDATE').to_a

          next false unless messages.size == message_ids.size
          next false unless messages.all? { |message| message.queued? || message.consumed? }

          queued_ids = messages.select(&:queued?).map(&:id)
          next true if queued_ids.empty?

          id_in(queued_ids).update_all(event_status: event_statuses[:consumed], updated_at: Time.current)
          true
        end
      end

      # @note Call it after the workflow row is written: a checkpoint save locks that row first, then
      #   its messages in ID order.
      # @param workflow [Ai::DuoWorkflows::Workflow] the workflow whose queued messages no run will read
      # @raise [MailboxLockTimeoutError] if the messages cannot be locked in time
      # @return [Integer] the number of messages handed back
      def self.return_queued_mailbox_messages(workflow:)
        transaction do
          messages = queued_mailbox_messages.where(workflow: workflow).select(:id).lock('FOR NO KEY UPDATE').to_a
          next 0 if messages.empty?

          id_in(messages.map(&:id)).update_all(event_status: event_statuses[:returned], updated_at: Time.current)
        end
      # rubocop:disable Database/RescueQueryCanceled -- hides no slow query: the stop answers 503 and tracks it
      rescue ActiveRecord::LockWaitTimeout, ActiveRecord::QueryCanceled, ActiveRecord::Deadlocked
        # rubocop:enable Database/RescueQueryCanceled
        raise MailboxLockTimeoutError
      end

      private

      def assign_correlation_id
        self.correlation_id_value ||= SecureRandom.uuid
      end

      def downcase_correlation_id
        self.correlation_id_value = correlation_id_value&.downcase
      end
    end
  end
end
