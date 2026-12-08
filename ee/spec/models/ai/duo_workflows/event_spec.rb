# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::Event, feature_category: :duo_agent_platform do
  let_it_be(:workflow) { create(:duo_workflows_workflow) }
  let_it_be(:project) { create(:project) }

  it { is_expected.to validate_presence_of(:event_type) }
  it { is_expected.to validate_presence_of(:event_status) }
  it { is_expected.to validate_length_of(:message).is_at_most(described_class::LEGACY_MESSAGE_MAX_LENGTH) }

  context 'for a mailbox message' do
    subject { build(:duo_workflows_event, :mailbox_message) }

    it { is_expected.to validate_length_of(:message).is_at_most(described_class::MESSAGE_MAX_LENGTH) }
  end

  it_behaves_like 'sync workflow attributes' do
    subject { build(:duo_workflows_event) }
  end

  describe 'delivery' do
    it { is_expected.to define_enum_for(:delivery).with_values(steer: 0, follow_up: 1).with_prefix }

    it 'is empty for a mailbox message that names none' do
      message = create(:duo_workflows_event, :mailbox_message, workflow: workflow)

      expect(message.reload.delivery).to be_nil
    end

    it 'is kept on a mailbox message', :aggregate_failures do
      message = create(:duo_workflows_event, :mailbox_message, workflow: workflow, delivery: :follow_up)

      expect(message.reload).to be_delivery_follow_up
      expect(described_class.delivery_follow_up).to contain_exactly(message)
    end

    it 'is refused on an event of another type', :aggregate_failures do
      event = build(:duo_workflows_event, workflow: workflow, event_type: :message, delivery: :steer)

      expect(event).not_to be_valid
      expect(event.errors[:delivery]).to include('must be blank')
    end
  end

  describe 'associations' do
    it { is_expected.to belong_to(:project).optional }
    it { is_expected.to belong_to(:namespace).optional }
  end

  describe 'correlation_id_value validation' do
    let(:valid_uuid) { '123e4567-e89b-12d3-a456-426614174000' }

    subject(:event) do
      build(:duo_workflows_event,
        workflow: workflow,
        project: workflow.project,
        correlation_id_value: correlation_id_value
      )
    end

    context 'when correlation_id_value is nil' do
      let(:correlation_id_value) { nil }

      it 'is valid' do
        expect(event).to be_valid
      end
    end

    context 'when correlation_id_value is a valid UUID' do
      let(:correlation_id_value) { valid_uuid }

      it 'is valid' do
        expect(event).to be_valid
      end
    end

    context 'when correlation_id_value is an invalid UUID' do
      let(:correlation_id_value) { 'invalid-uuid' }

      it 'is invalid' do
        expect(event).not_to be_valid
        expect(event.errors[:correlation_id_value]).to include('must be a valid UUID')
      end
    end

    context 'when correlation_id_value already exists' do
      let(:correlation_id_value) { valid_uuid }
      let(:event1) { create(:duo_workflows_event, correlation_id_value: correlation_id_value, workflow: workflow) }

      it 'an event with the same uuid in same project is invalid due to uniqueness validation' do
        event2 = build(:duo_workflows_event, correlation_id_value: correlation_id_value, workflow: event1.workflow)
        expect(event2).not_to be_valid
        expect(event2.errors[:correlation_id_value]).to include('has already been taken')
      end

      it 'an event with the same uuid in different projects is valid' do
        event2 = build(:duo_workflows_event, correlation_id_value: correlation_id_value)
        expect(event2).to be_valid
      end
    end

    context 'when correlation_id_value has incorrect format' do
      invalid_formats = {
        'missing_hyphens' => '123e4567e89b12d3a456426614174000',
        'too_short' => '123e4567-e89b-12d3-a456-42661417',
        'too_long' => '123e4567-e89b-12d3-a456-4266141740001',
        'invalid_chars' => '123e4567-e89b-12d3-a456-42661417400g'
      }

      invalid_formats.each do |format_type, value|
        context "with #{format_type}" do
          let(:correlation_id_value) { value }

          it 'is invalid' do
            expect(event).not_to be_valid
            expect(event.errors[:correlation_id_value]).to include('must be a valid UUID')
          end
        end
      end
    end
  end

  describe 'enums' do
    it 'maps event_type to the correct integer values' do
      expect(described_class.event_types[:pause]).to eq(0)
      expect(described_class.event_types[:resume]).to eq(1)
      expect(described_class.event_types[:stop]).to eq(2)
      expect(described_class.event_types[:message]).to eq(3)
      expect(described_class.event_types[:response]).to eq(4)
      expect(described_class.event_types[:require_input]).to eq(5)
      expect(described_class.event_types[:mailbox_message]).to eq(6)
    end

    it 'maps event_status to the correct integer values' do
      expect(described_class.event_statuses[:queued]).to eq(0)
      expect(described_class.event_statuses[:delivered]).to eq(1)
      expect(described_class.event_statuses[:consumed]).to eq(2)
      expect(described_class.event_statuses[:returned]).to eq(3)
    end

    it 'returns the correct string for event_type' do
      event = described_class.new(event_type: 'pause')
      expect(event.event_type).to eq('pause')
    end

    it 'returns the correct string for event_status' do
      event = described_class.new(event_status: 'queued')
      expect(event.event_status).to eq('queued')
    end
  end

  describe 'correlation ID of a mailbox message' do
    let(:valid_uuid) { '123e4567-e89b-12d3-a456-426614174000' }

    it 'is assigned on create' do
      event = create(:duo_workflows_event, :mailbox_message, workflow: workflow)

      expect(event.correlation_id).to match(described_class::UUID_REGEXP)
    end

    it 'keeps the given value' do
      event = create(:duo_workflows_event, :mailbox_message, workflow: workflow, correlation_id_value: valid_uuid)

      expect(event.correlation_id).to eq(valid_uuid)
    end

    it 'is not assigned to another event type' do
      event = create(:duo_workflows_event, workflow: workflow)

      expect(event.correlation_id).to be_nil
    end

    it 'cannot be removed' do
      event = create(:duo_workflows_event, :mailbox_message, workflow: workflow)

      expect(event.update(correlation_id_value: nil)).to be(false)
      expect(event.errors[:correlation_id_value]).to include("can't be blank")
      expect(event.reload.correlation_id).to be_present
    end

    it 'is stored in lower case' do
      event = create(:duo_workflows_event, :mailbox_message, workflow: workflow,
        correlation_id_value: valid_uuid.upcase)

      expect(event.reload.correlation_id).to eq(valid_uuid)
    end

    it 'keeps the case of another event type' do
      event = create(:duo_workflows_event, workflow: workflow, correlation_id_value: valid_uuid.upcase)

      expect(event.reload.correlation_id).to eq(valid_uuid.upcase)
    end

    # The upper-case form is first made lower case, so the uniqueness validation sees the same ID.
    it 'rejects the upper-case form of the ID of another message' do
      create(:duo_workflows_event, :mailbox_message, workflow: workflow, correlation_id_value: valid_uuid)
      duplicate = build(:duo_workflows_event, :mailbox_message, workflow: workflow,
        correlation_id_value: valid_uuid.upcase)

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:correlation_id_value]).to include('has already been taken')
    end

    context 'when the workflow belongs to a namespace' do
      let_it_be(:group) { create(:group) }
      let_it_be(:namespace_workflow) { create(:duo_workflows_workflow, project: nil, namespace: group) }

      it 'is unique in the workflow at the database level' do
        create(:duo_workflows_event, :mailbox_message, workflow: namespace_workflow, correlation_id_value: valid_uuid)
        duplicate = build(:duo_workflows_event, :mailbox_message, workflow: namespace_workflow, namespace: group,
          correlation_id_value: valid_uuid)

        expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
      end
    end

    context 'when a row is written past the model' do
      def insert(event_type:, correlation_id_value:)
        described_class.insert_all([{
          workflow_id: workflow.id, project_id: workflow.project_id, event_type: event_type, event_status: 0,
          message: 'Fix the failing spec', correlation_id_value: correlation_id_value,
          created_at: Time.current, updated_at: Time.current
        }])
      end

      it 'refuses a mailbox message without a correlation ID' do
        expect { insert(event_type: 6, correlation_id_value: nil) }
          .to raise_error(ActiveRecord::StatementInvalid, /check_duo_workflows_events_mailbox_correlation_id/)
      end

      it 'refuses a mailbox message with an upper-case correlation ID' do
        expect { insert(event_type: 6, correlation_id_value: valid_uuid.upcase) }
          .to raise_error(ActiveRecord::StatementInvalid, /check_duo_workflows_events_mailbox_correlation_id/)
      end

      it 'accepts an event of another type without a correlation ID' do
        expect { insert(event_type: 3, correlation_id_value: nil) }.to change { described_class.count }.by(1)
      end
    end
  end

  describe 'message bytesize' do
    let(:message) { '🦊' * 40_000 } # 40,000 characters, 160,000 bytes

    it 'is invalid for a mailbox message over the byte limit that is under the character limit' do
      event = build(:duo_workflows_event, :mailbox_message, workflow: workflow, message: message)

      expect(event).not_to be_valid
      expect(event.errors[:message].first).to include('is too long')
    end

    it 'is valid for a mailbox message at the character limit that is under the byte limit' do
      event = build(:duo_workflows_event, :mailbox_message, workflow: workflow,
        message: 'a' * described_class::MESSAGE_MAX_LENGTH)

      expect(event).to be_valid
    end

    it 'keeps the old character limit for another event type' do
      event = build(:duo_workflows_event, workflow: workflow, event_type: :message,
        message: 'a' * (described_class::LEGACY_MESSAGE_MAX_LENGTH + 1))

      expect(event).not_to be_valid
      expect(event.errors[:message].first).to include('is too long')
    end
  end

  describe '.mailbox_messages?' do
    let(:workflow) { create(:duo_workflows_workflow) }

    subject(:mailbox_messages) { described_class.mailbox_messages?(workflow: workflow) }

    it 'is false for a session without events' do
      expect(mailbox_messages).to be(false)
    end

    it 'is false for a session that has only events of other types' do
      create(:duo_workflows_event, workflow: workflow)

      expect(mailbox_messages).to be(false)
    end

    it 'is false for the mailbox message of another session' do
      create(:duo_workflows_event, :mailbox_message)

      expect(mailbox_messages).to be(false)
    end

    %i[queued consumed returned].each do |status|
      it "is true for a session with a #{status} mailbox message" do
        create(:duo_workflows_event, :mailbox_message, workflow: workflow, event_status: status)

        expect(mailbox_messages).to be(true)
      end
    end
  end

  describe 'scopes' do
    let_it_be(:queued_event) do
      create(:duo_workflows_event, workflow: workflow, project: project, event_status: 'queued')
    end

    let_it_be(:delivered_event) do
      create(:duo_workflows_event, workflow: workflow, project: project, event_status: 'delivered')
    end

    it 'returns only queued events' do
      expect(described_class.queued).to include(queued_event)
      expect(described_class.queued).not_to include(delivered_event)
    end

    it 'returns only delivered events' do
      expect(described_class.delivered).to include(delivered_event)
      expect(described_class.delivered).not_to include(queued_event)
    end

    describe '.queued_mailbox_messages' do
      let_it_be(:queued_messages) { create_list(:duo_workflows_event, 2, :mailbox_message, workflow: workflow) }
      let_it_be(:consumed_message) do
        create(:duo_workflows_event, :mailbox_message, workflow: workflow, event_status: :consumed)
      end

      it 'returns the queued mailbox messages in creation order' do
        expect(described_class.queued_mailbox_messages).to eq(queued_messages)
      end
    end
  end

  describe '.queue_turn_start_message!', :aggregate_failures do
    let(:workflow) { create(:duo_workflows_workflow, goal: 'Fix the pipeline') }

    it 'writes one queued mailbox message with the goal' do
      message = described_class.queue_turn_start_message!(workflow: workflow)

      expect(message).to be_queued
      expect(message).to be_mailbox_message
      expect(message.message).to eq('Fix the pipeline')
    end

    it 'writes nothing when a message is queued already' do
      first = described_class.queue_turn_start_message!(workflow: workflow)

      expect(described_class.queue_turn_start_message!(workflow: workflow)).to be_nil
      expect(workflow.events.mailbox_message.pluck(:id)).to eq([first.id])
    end

    it 'locks the workflow row before it reads the messages' do
      workflow
      recorder = ActiveRecord::QueryRecorder.new { described_class.queue_turn_start_message!(workflow: workflow) }
      statements = recorder.log.grep(/duo_workflows_(workflows|events)/)

      expect(statements.first).to match(/FROM "duo_workflows_workflows".*FOR NO KEY UPDATE/)
    end
  end

  describe '.queue_reply_message!', :aggregate_failures do
    let(:workflow) { create(:duo_workflows_workflow, :idle, goal: 'Fix the pipeline') }

    it 'writes a queued mailbox message with the reply, also when one is queued already' do
      first = described_class.queue_reply_message!(workflow: workflow, text: 'Also the changelog')
      second = described_class.queue_reply_message!(workflow: workflow, text: 'And the docs')

      expect(workflow.events.queued_mailbox_messages.pluck(:id, :message))
        .to eq([[first.id, 'Also the changelog'], [second.id, 'And the docs']])
    end

    it 'writes nothing when the session left the status it was loaded in' do
      Ai::DuoWorkflows::Workflow.id_in(workflow.id)
        .update_all(status: Ai::DuoWorkflows::Workflow.state_machine.states[:stopped].value)

      expect(described_class.queue_reply_message!(workflow: workflow, text: 'Too late')).to be_nil
      expect(workflow.events.mailbox_message).to be_empty
    end

    it 'locks the workflow row in that status before it writes' do
      workflow
      recorder = ActiveRecord::QueryRecorder.new do
        described_class.queue_reply_message!(workflow: workflow, text: 'Also the changelog')
      end
      statements = recorder.log.grep(/duo_workflows_(workflows|events)/)

      expect(statements.first).to match(/FROM "duo_workflows_workflows".*"status" = 9.*FOR NO KEY UPDATE/)
    end

    [ActiveRecord::LockWaitTimeout, ActiveRecord::QueryCanceled, ActiveRecord::Deadlocked].each do |error|
      it "raises its own error, caused by #{error.name.demodulize}, when the workflow row cannot be locked" do
        allow(Ai::DuoWorkflows::Workflow).to receive(:id_in).and_raise(error)

        expect { described_class.queue_reply_message!(workflow: workflow, text: 'Also the changelog') }
          .to raise_error(described_class::MailboxLockTimeoutError) { |raised| expect(raised.cause).to be_a(error) }
        expect(workflow.events.mailbox_message).to be_empty
      end
    end
  end

  describe '.remove_queued_mailbox_message' do
    let(:workflow) { create(:duo_workflows_workflow) }

    def remove(message)
      described_class.remove_queued_mailbox_message(workflow: workflow, message: message)
    end

    it 'deletes a queued mailbox message of the session' do
      message = create(:duo_workflows_event, :mailbox_message, workflow: workflow)

      expect { remove(message) }.to change { workflow.events.count }.by(-1)
    end

    it 'keeps a message that a run consumed already' do
      message = create(:duo_workflows_event, :mailbox_message, workflow: workflow, event_status: :consumed)

      expect { remove(message) }.not_to change { workflow.events.count }
    end

    it 'keeps the message of another session' do
      message = create(:duo_workflows_event, :mailbox_message)

      expect { remove(message) }.not_to change { described_class.count }
    end
  end

  describe '.consume_mailbox_messages', :aggregate_failures do
    let_it_be_with_reload(:queued_message) { create(:duo_workflows_event, :mailbox_message, workflow: workflow) }

    subject(:consume) { described_class.consume_mailbox_messages(workflow: workflow, message_ids: message_ids) }

    def mailbox_message(status, of: workflow)
      create(:duo_workflows_event, :mailbox_message, workflow: of, event_status: status)
    end

    context 'when every ID is a queued or a consumed message of the workflow' do
      let_it_be_with_reload(:consumed_message) { mailbox_message(:consumed) }
      let_it_be_with_reload(:other_queued_message) { mailbox_message(:queued) }

      let(:message_ids) { [consumed_message.correlation_id, queued_message.correlation_id] }

      it 'consumes the queued message and leaves the other messages as they are' do
        expect { expect(consume).to be(true) }.to not_change { consumed_message.reload.updated_at }

        expect(queued_message.reload).to be_consumed
        expect(other_queued_message.reload).to be_queued
      end
    end

    context 'when an ID is named twice' do
      where(:message_ids) do
        [
          [lazy { [queued_message.correlation_id, queued_message.correlation_id] }],
          [lazy { [queued_message.correlation_id, queued_message.correlation_id.upcase] }]
        ]
      end

      with_them do
        it 'consumes the message' do
          expect(consume).to be(true)
          expect(queued_message.reload).to be_consumed
        end
      end
    end

    context 'when an ID has upper-case letters' do
      let(:message_ids) { [queued_message.correlation_id.upcase] }

      it 'consumes the message, which has its ID in lower case' do
        expect(consume).to be(true)
        expect(queued_message.reload).to be_consumed
      end
    end

    context 'when every ID is a message of another workflow' do
      let_it_be_with_reload(:other_workflow_message) { mailbox_message(:queued, of: create(:duo_workflows_workflow)) }

      let(:message_ids) { [other_workflow_message.correlation_id] }

      it 'returns false and does not consume the message of the other workflow' do
        expect(consume).to be(false)
        expect(other_workflow_message.reload).to be_queued
      end
    end

    context 'when a named message cannot be consumed' do
      where(:status) { [:returned, :delivered] }

      with_them do
        let(:message_ids) { [queued_message.correlation_id, mailbox_message(status).correlation_id] }

        it 'returns false and changes no message' do
          expect(consume).to be(false)
          expect(queued_message.reload).to be_queued
        end
      end
    end

    context 'when an ID is not a mailbox message of the workflow' do
      let_it_be(:other_workflow_message) { mailbox_message(:queued, of: create(:duo_workflows_workflow)) }
      let_it_be(:legacy_event) do
        create(:duo_workflows_event, workflow: workflow, event_type: :message, message: 'hello',
          correlation_id_value: SecureRandom.uuid)
      end

      where(:unknown_id) do
        [
          [lazy { SecureRandom.uuid }],
          [lazy { other_workflow_message.correlation_id }],
          [lazy { legacy_event.correlation_id }]
        ]
      end

      with_them do
        let(:message_ids) { [queued_message.correlation_id, unknown_id] }

        it 'returns false and changes no message' do
          expect(consume).to be(false)
          expect(queued_message.reload).to be_queued
          expect(other_workflow_message.reload).to be_queued
        end
      end
    end
  end

  describe '.return_queued_mailbox_messages', :aggregate_failures do
    let_it_be(:other_workflow) { create(:duo_workflows_workflow) }
    let_it_be_with_reload(:first_message) { create(:duo_workflows_event, :mailbox_message, workflow: workflow) }
    let_it_be_with_reload(:second_message) { create(:duo_workflows_event, :mailbox_message, workflow: workflow) }
    let_it_be_with_reload(:consumed_message) do
      create(:duo_workflows_event, :mailbox_message, workflow: workflow, event_status: :consumed)
    end

    let_it_be_with_reload(:legacy_event) do
      create(:duo_workflows_event, workflow: workflow, event_type: :message, message: 'legacy')
    end

    let_it_be_with_reload(:other_workflow_message) do
      create(:duo_workflows_event, :mailbox_message, workflow: other_workflow)
    end

    subject(:hand_back) { described_class.return_queued_mailbox_messages(workflow: workflow) }

    it 'returns the queued messages of the workflow and answers how many' do
      expect(hand_back).to eq(2)

      expect(first_message.reload).to be_returned
      expect(second_message.reload).to be_returned
    end

    it 'leaves every other event as it is' do
      expect { hand_back }.to not_change { consumed_message.reload.attributes }
        .and not_change { legacy_event.reload.attributes }
        .and not_change { other_workflow_message.reload.attributes }
    end

    it 'moves the updated_at of the messages it returns' do
      first_message.update_column(:updated_at, 1.day.ago)

      hand_back

      expect(first_message.reload.updated_at).to be > 1.minute.ago
    end

    it 'locks the messages in ID order, as the checkpoint save does' do
      recorder = ActiveRecord::QueryRecorder.new { hand_back }
      lock = recorder.log.find { |query| query.include?('FOR NO KEY UPDATE') }

      expect(lock).to include('ORDER BY "duo_workflows_events"."id" ASC')
    end

    [ActiveRecord::LockWaitTimeout, ActiveRecord::QueryCanceled, ActiveRecord::Deadlocked].each do |error|
      it "raises its own error, caused by #{error.name.demodulize}, when the messages cannot be locked" do
        allow(described_class).to receive(:queued_mailbox_messages).and_raise(error)

        expect { described_class.return_queued_mailbox_messages(workflow: workflow) }
          .to raise_error(described_class::MailboxLockTimeoutError) { |raised| expect(raised.cause).to be_a(error) }
      end
    end

    it 'does one read and no write when the workflow has no queued message' do
      empty_workflow = create(:duo_workflows_workflow)

      recorder = ActiveRecord::QueryRecorder.new do
        expect(described_class.return_queued_mailbox_messages(workflow: empty_workflow)).to eq(0)
      end

      expect(recorder.log.grep(/duo_workflows_events/).size).to eq(1)
    end
  end
end
