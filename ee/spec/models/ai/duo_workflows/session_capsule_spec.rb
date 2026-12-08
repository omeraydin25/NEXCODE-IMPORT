# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::SessionCapsule, feature_category: :duo_agent_platform do
  describe 'associations' do
    it { is_expected.to belong_to(:workflow).class_name('Ai::DuoWorkflows::Workflow') }
    it { is_expected.to belong_to(:namespace) }
  end

  describe 'validations' do
    subject { build(:duo_workflows_session_capsule) }

    it { is_expected.to be_valid }
    it { is_expected.to validate_presence_of(:workflow).on(:create) }
    it { is_expected.to validate_length_of(:thread_ts).is_at_most(255) }

    it 'validates size' do
      is_expected.to validate_numericality_of(:size).only_integer
        .is_greater_than(0).is_less_than_or_equal_to(described_class::MAX_FILE_SIZE)
    end

    # validate_presence_of(:namespace) can't be used: populate_sharding_key refills it from the workflow.
    it 'is invalid without a namespace on create' do
      capsule = build(:duo_workflows_session_capsule, workflow: nil, namespace: nil)

      expect(capsule).not_to be_valid
      expect(capsule.errors[:namespace]).to include("can't be blank")
    end

    it 'is invalid without a file' do
      capsule = build(:duo_workflows_session_capsule, file: nil, size: 1)

      expect(capsule).not_to be_valid
      expect(capsule.errors[:file]).to include("can't be blank")
    end
  end

  describe 'sharding key' do
    subject { build(:duo_workflows_session_capsule, workflow: workflow, namespace: nil) }

    context 'when the workflow belongs to a project' do
      let(:workflow) { create(:duo_workflows_workflow) }

      it { is_expected.to populate_sharding_key(:namespace_id).with(workflow.project.project_namespace_id) }
    end

    context 'when the workflow belongs to a namespace' do
      let(:workflow) { build(:duo_workflows_workflow, :agentic_chat, namespace: create(:group)) }

      it { is_expected.to populate_sharding_key(:namespace_id).with(workflow.namespace_id) }
    end
  end

  describe '#expire_at', :freeze_time do
    it 'is set to the retention period from now on create' do
      capsule = create(:duo_workflows_session_capsule)

      expect(capsule.expire_at).to eq(described_class::RETENTION_PERIOD.from_now)
    end

    it 'keeps an explicit value' do
      capsule = create(:duo_workflows_session_capsule, expire_at: 1.day.from_now)

      expect(capsule.expire_at).to eq(1.day.from_now)
    end
  end

  describe 'file storage' do
    it 'stores the uploaded file locally as capsule.tar' do
      capsule = create(:duo_workflows_session_capsule).reload

      expect(capsule.file_store).to eq(ObjectStorage::Store::LOCAL)
      expect(capsule.file.filename).to eq('capsule.tar')
      expect(capsule.file.read).to eq(fixture_file('ai/duo_workflows/session_capsule.tar', dir: 'ee'))
    end

    it 'defaults file_store to the uploader default store' do
      allow(Ai::DuoWorkflows::SessionCapsuleUploader).to receive(:default_store)
        .and_return(ObjectStorage::Store::REMOTE)

      expect(described_class.new.file_store).to eq(ObjectStorage::Store::REMOTE)
    end
  end

  describe 'scopes' do
    let_it_be(:workflow) { create(:duo_workflows_workflow) }
    let_it_be(:expired_capsule) { create(:duo_workflows_session_capsule, :expired, workflow: workflow) }
    let_it_be(:capsule) { create(:duo_workflows_session_capsule, workflow: workflow, thread_ts: 'thread-1') }

    describe '.expired' do
      it 'returns capsules whose expiry is in the past' do
        expect(described_class.expired).to contain_exactly(expired_capsule)
      end
    end

    describe '.not_expired' do
      it 'returns capsules with an expiry in the future' do
        expect(described_class.not_expired).to contain_exactly(capsule)
      end
    end

    context 'when a capsule expires right now', :freeze_time do
      let!(:expiring_capsule) { create(:duo_workflows_session_capsule, workflow: workflow, expire_at: Time.current) }

      it 'is not expired yet' do
        expect(described_class.not_expired).to include(expiring_capsule)
        expect(described_class.expired).not_to include(expiring_capsule)
      end
    end

    describe '.order_by_created_at_desc' do
      let_it_be(:older) { create(:duo_workflows_session_capsule, workflow: workflow, created_at: 2.hours.ago) }
      let_it_be(:tied_first) { create(:duo_workflows_session_capsule, workflow: workflow, created_at: 1.hour.ago) }
      let_it_be(:tied_second) do
        create(:duo_workflows_session_capsule, workflow: workflow, created_at: tied_first.created_at)
      end

      it 'orders by created_at, then id, newest first' do
        expect(described_class.where(id: [older, tied_first, tied_second]).order_by_created_at_desc)
          .to eq([tied_second, tied_first, older])
      end
    end

    describe '.order_by_id_asc' do
      let_it_be(:later) { create(:duo_workflows_session_capsule, workflow: workflow) }

      it 'orders by id, oldest first' do
        expect(described_class.where(id: [later, capsule]).order_by_id_asc).to eq([capsule, later])
      end
    end

    describe '.for_thread_ts' do
      it 'returns capsules taken at the given checkpoint thread' do
        expect(described_class.for_thread_ts('thread-1')).to contain_exactly(capsule)
      end
    end
  end

  describe 'status' do
    it 'defaults to active' do
      expect(build(:duo_workflows_session_capsule)).to be_active
    end
  end

  describe '.mark_expired_for_destruction' do
    let_it_be(:workflow) { create(:duo_workflows_workflow) }
    let_it_be(:active_capsule) { create(:duo_workflows_session_capsule, workflow: workflow) }
    let_it_be(:expired_capsules) { create_list(:duo_workflows_session_capsule, 2, :expired, workflow: workflow) }

    it 'marks up to the limit of expired capsules and returns how many it marked' do
      expect(described_class.mark_expired_for_destruction(limit: 1)).to eq(1)
      expect(described_class.pending_destruction.count).to eq(1)

      expect(described_class.mark_expired_for_destruction(limit: 5)).to eq(1)
      expect(described_class.pending_destruction).to match_array(expired_capsules)
      expect(active_capsule.reload).to be_active
    end
  end

  describe 'loose foreign keys' do
    it_behaves_like 'update by a loose foreign key' do
      let_it_be_with_reload(:model) { create(:duo_workflows_session_capsule) }

      let!(:parent) { model.workflow }
    end
  end

  context 'when the namespace is deleted' do
    let(:group) { create(:group) }
    let!(:capsule) do
      create(:duo_workflows_session_capsule, workflow: create(:duo_workflows_workflow, project: nil, namespace: group))
    end

    before do
      group.delete
    end

    it 'keeps the row for the cleanup worker' do
      expect(capsule.reload.namespace_id).to eq(group.id)
    end

    it 'can still be updated' do
      expect { capsule.reload.pending_destruction! }.not_to raise_error
    end
  end
end
