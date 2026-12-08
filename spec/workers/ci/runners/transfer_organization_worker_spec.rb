# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::Runners::TransferOrganizationWorker, feature_category: :runner_core do
  let_it_be(:old_organization, freeze: true) { create(:organization) }
  let_it_be(:new_organization, freeze: true) { create(:organization) }
  let_it_be(:group, freeze: true) { create(:group, organization: new_organization) }

  it_behaves_like 'worker with data consistency', described_class, data_consistency: :always

  describe '#perform' do
    let(:job_args) { [group.id, old_organization.id, new_organization.id] }
    let(:worker) { described_class.new }

    subject(:perform) { worker.perform(*job_args) }

    it 'delegates to Organizations::Transfer::CiRunnersService and logs the result status' do
      expect_next_instance_of(
        Organizations::Transfer::CiRunnersService,
        group: group,
        old_organization: old_organization,
        new_organization: new_organization
      ) do |service|
        expect(service).to receive(:execute).and_return(ServiceResponse.success)
      end

      expect(worker).to receive(:log_extra_metadata_on_done).with(:status, :success)
      expect(worker).not_to receive(:log_extra_metadata_on_done).with(:reason, anything)

      perform
    end

    shared_examples 'passes the missing record to the service and logs the error' do
      it 'passes nil for the missing record and logs the error status and reason' do
        expect_next_instance_of(Organizations::Transfer::CiRunnersService, **service_args) do |service|
          expect(service).to receive(:execute).and_call_original
        end

        expect(worker).to receive(:log_extra_metadata_on_done).with(:status, :error)
        expect(worker).to receive(:log_extra_metadata_on_done).with(:reason, :not_found)

        perform
      end
    end

    context 'when group does not exist' do
      let(:job_args) { [non_existing_record_id, old_organization.id, new_organization.id] }

      it_behaves_like 'passes the missing record to the service and logs the error' do
        let(:service_args) { { group: nil, old_organization: old_organization, new_organization: nil } }
      end
    end

    context 'when old organization does not exist' do
      let(:job_args) { [group.id, non_existing_record_id, new_organization.id] }

      it_behaves_like 'passes the missing record to the service and logs the error' do
        let(:service_args) { { group: group, old_organization: nil, new_organization: new_organization } }
      end
    end

    context 'when the queued destination no longer exists' do
      let(:job_args) { [group.id, old_organization.id, non_existing_record_id] }

      it 'uses the current organization' do
        expect_next_instance_of(
          Organizations::Transfer::CiRunnersService,
          group: group,
          old_organization: old_organization,
          new_organization: new_organization
        ) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.success)
        end

        perform
      end
    end

    context 'when successive group transfers finish before runner updates' do
      let_it_be(:user) { create(:user) }
      let_it_be(:new_organization) { create(:organization, owners: user) }
      let_it_be(:final_organization) { create(:organization, owners: user) }
      let_it_be(:group, reload: true) { create(:group, organization: old_organization, owners: user) }
      let_it_be(:runner, reload: true) do
        create(:ci_runner, :group, groups: [group], organization_id: old_organization.id)
      end

      let_it_be(:manager, reload: true) { create(:ci_runner_manager, runner: runner) }
      let_it_be(:tagging, reload: true) { create(:ci_runner_tagging, runner: runner) }

      it 'preserves transfers whose runner updates finish before the next transfer', :aggregate_failures do
        [new_organization, final_organization].each do |target|
          source_group = group.reload
          args = [group.id, source_group.organization_id, target.id]
          result = Organizations::Transfer::GroupsService.new(
            group: source_group, new_organization: target, current_user: user
          ).execute
          expect(result).to be_success

          described_class.new.perform(*args)

          expect(group.reload.organization_id).to eq(target.id)
          records = [runner, manager, tagging].map(&:reload)
          expect(records.map(&:organization_id)).to all(eq(target.id))
        end
      end

      using RSpec::Parameterized::TableSyntax

      where(:first_job_index, :second_job_index) do
        [[0, 1], [1, 0]]
      end

      with_them do
        it 'converges runner records to the current organization and permits replay', :aggregate_failures do
          queued_args = [new_organization, final_organization].map do |target|
            source_group = group.reload
            args = [group.id, source_group.organization_id, target.id]
            result = Organizations::Transfer::GroupsService.new(
              group: source_group, new_organization: target, current_user: user
            ).execute
            expect(result).to be_success

            args
          end
          expect(group.reload.organization_id).to eq(final_organization.id)

          [first_job_index, second_job_index].each { |index| described_class.new.perform(*queued_args[index]) }

          records = [runner, manager, tagging].map(&:reload)
          expect(records.map(&:organization_id)).to all(eq(final_organization.id))

          queued_args.each { |args| described_class.new.perform(*args) }

          expect(records.map { |record| record.reload.organization_id }).to all(eq(final_organization.id))
        end

        it 'preserves runner ownership when transfers are reordered or replayed after a round trip',
          :aggregate_failures do
          ::Organizations::OrganizationUser.membership_for(old_organization, user)
            .update!(access_level: Gitlab::Access::OWNER)

          queued_args = [new_organization, old_organization].map do |target|
            source_group = group.reload
            args = [group.id, source_group.organization_id, target.id]
            result = Organizations::Transfer::GroupsService.new(
              group: source_group, new_organization: target, current_user: user
            ).execute
            expect(result).to be_success

            args
          end
          expect(group.reload.organization_id).to eq(old_organization.id)

          records = [runner, manager, tagging]
          ordered_args = [first_job_index, second_job_index].map { |index| queued_args[index] }
          (ordered_args + queued_args).each do |args|
            described_class.new.perform(*args)

            expect(records.map { |record| record.reload.organization_id }).to all(eq(old_organization.id))
          end
        end
      end

      it 'converges when an earlier transfer is retried after the next transfer', :aggregate_failures do
        first_args = [group.id, old_organization.id, new_organization.id]
        first_transfer = Organizations::Transfer::GroupsService.new(
          group: group.reload, new_organization: new_organization, current_user: user
        ).execute
        expect(first_transfer).to be_success

        RSpec::Mocks.with_temporary_scope do
          expect_next_instance_of(Organizations::Transfer::CiRunnersService) do |service|
            expect(service).to receive(:execute).and_raise(ActiveRecord::ConnectionTimeoutError)
          end

          expect { described_class.new.perform(*first_args) }.to raise_error(ActiveRecord::ConnectionTimeoutError)
        end

        second_args = [group.id, new_organization.id, final_organization.id]
        second_transfer = Organizations::Transfer::GroupsService.new(
          group: group.reload, new_organization: final_organization, current_user: user
        ).execute
        expect(second_transfer).to be_success

        described_class.new.perform(*second_args)
        described_class.new.perform(*first_args)

        expect(group.reload.organization_id).to eq(final_organization.id)
        records = [runner, manager, tagging].map(&:reload)
        expect(records.map(&:organization_id)).to all(eq(final_organization.id))
      end
    end

    it_behaves_like 'an idempotent worker'
  end
end
