# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::Minutes::ProcessOrganizationTransferEventWorker, feature_category: :hosted_runners, type: :job do
  let_it_be(:old_organization) { create(:organization) }
  let_it_be(:new_organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: new_organization) }

  let(:old_organization_id) { old_organization.id }
  let(:new_organization_id) { new_organization.id }

  let(:event) do
    ::Organizations::GroupTransferredEvent.new(data: {
      group_id: group.id,
      old_organization_id: old_organization_id,
      new_organization_id: new_organization_id
    })
  end

  before do
    stub_feature_flags(organization_billing: new_organization)

    # Publishing the event runs its other subscribers too. Search::Elastic::OrganizationTransferredEventWorker
    # reindexes repository content, which needs indices this spec does not create.
    allow(ElasticWikiIndexerWorker).to receive(:perform_in)
    allow(::Search::Elastic::CommitIndexerWorker).to receive(:perform_async)
  end

  it_behaves_like 'worker with data consistency', described_class, data_consistency: :sticky

  subject(:use_event) { consume_event(subscriber: described_class, event: event) }

  it_behaves_like 'subscribes to event'

  it 'refreshes the cached compute minutes data of the transferred group' do
    expect_next_instance_of(Ci::Minutes::RefreshCachedDataService, group) do |service|
      expect(service).to receive(:execute)
    end

    use_event
  end

  context 'when the event is a GroupTransferredCloudEvent' do
    let(:event) do
      ::Organizations::GroupTransferredCloudEvent.build(
        group_id: group.id,
        old_organization_id: old_organization.id,
        new_organization: new_organization
      )
    end

    it_behaves_like 'subscribes to event'

    it 'refreshes the cached compute minutes data of the transferred group' do
      expect_next_instance_of(Ci::Minutes::RefreshCachedDataService, group) do |service|
        expect(service).to receive(:execute)
      end

      use_event
    end

    it 'dispatches when organization_billing is enabled for the new Organization' do
      expect(described_class.dispatch?(event)).to be(true)
    end
  end

  context 'when the group no longer exists' do
    let(:event) do
      ::Organizations::GroupTransferredEvent.new(data: {
        group_id: non_existing_record_id,
        old_organization_id: old_organization.id,
        new_organization_id: new_organization.id
      })
    end

    it 'does not refresh any cached compute minutes data' do
      expect(Ci::Minutes::RefreshCachedDataService).not_to receive(:new)

      expect { use_event }.not_to raise_error
    end
  end

  context 'when the old Organization no longer exists' do
    let(:old_organization_id) { non_existing_record_id }

    it 'refreshes only the transferred group' do
      expect(Ci::Minutes::RefreshCachedDataService).to receive(:new).once.with(group).and_call_original

      use_event
    end
  end

  context 'when the group leaves a billed Organization', :saas do
    let_it_be_with_refind(:nominated_group) do
      create(:group, organization: old_organization, shared_runners_minutes_limit: 1_000)
    end

    let_it_be(:organization_gitlab_subscription) do
      create(:organization_gitlab_subscription, organization: old_organization,
        gitlab_subscription: create(:gitlab_subscription, namespace: nominated_group))
    end

    let_it_be_with_refind(:old_organization_pending_build) do
      project = create(:project, namespace: nominated_group)
      build = create(:ci_build, :pending, project: project)

      create(:ci_pending_build, build: build, project: project, minutes_exceeded: true)
    end

    before_all do
      # The old pool was over its limit only because of the transferred group's usage.
      create(:ci_namespace_monthly_usage, namespace: nominated_group, amount_used: 400)
      create(:ci_namespace_monthly_usage, namespace: group, amount_used: 700)
    end

    before do
      stub_feature_flags(organization_billing: [old_organization, new_organization])
    end

    it 'refreshes the cached compute minutes data of the old Organization' do
      expect(Ci::Minutes::RefreshCachedDataService).to receive(:new).with(group).and_call_original
      expect(Ci::Minutes::RefreshCachedDataService).to receive(:new).with(nominated_group).and_call_original

      use_event
    end

    it 'no longer counts the transferred group toward the old pool' do
      expect { use_event }
        .to change { old_organization_pending_build.reload.minutes_exceeded }.from(true).to(false)
    end
  end

  context 'when the transferred group is the nominated group of the old Organization', :saas do
    let_it_be_with_refind(:remaining_group) { create(:group, organization: old_organization) }

    let_it_be_with_refind(:remaining_group_pending_build) do
      project = create(:project, namespace: remaining_group)
      build = create(:ci_build, :pending, project: project)

      create(:ci_pending_build, build: build, project: project, minutes_exceeded: true)
    end

    before_all do
      Group.find(group.id).update!(shared_runners_minutes_limit: 1_000)

      # The subscription link stays on the old Organization, so its billing namespace is the transferred group.
      create(:organization_gitlab_subscription, organization: old_organization,
        gitlab_subscription: create(:gitlab_subscription, namespace: group))

      # The old pool was over its limit only because of the transferred group's usage.
      create(:ci_namespace_monthly_usage, namespace: group, amount_used: 700)
      create(:ci_namespace_monthly_usage, namespace: remaining_group, amount_used: 400)
    end

    before do
      stub_feature_flags(organization_billing: [old_organization, new_organization])
    end

    it 'refreshes the old Organization through a remaining top-level group' do
      expect(Ci::Minutes::RefreshCachedDataService).to receive(:new).once.with(group).and_call_original
      expect(Ci::Minutes::RefreshCachedDataService).to receive(:new).once.with(remaining_group).and_call_original

      use_event
    end

    it 'no longer counts the transferred group toward the old pool' do
      expect { use_event }
        .to change { remaining_group_pending_build.reload.minutes_exceeded }.from(true).to(false)
    end

    context 'when no top-level group remains in the old Organization' do
      before do
        remaining_group.update!(organization: new_organization)
      end

      it 'refreshes only the transferred group' do
        expect(Ci::Minutes::RefreshCachedDataService).to receive(:new).once.with(group).and_call_original

        use_event
      end
    end
  end

  describe '.dispatch?' do
    # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- exercising the default Organization short-circuit
    let_it_be(:default_organization) { create(:organization, :default) }
    # rubocop:enable Gitlab/RSpec/AvoidCreateDefaultOrganization

    context 'when the group moves into the default Organization from an unbilled Organization' do
      let(:new_organization_id) { default_organization.id }

      before do
        stub_feature_flags(organization_billing: default_organization)
      end

      it 'is false without querying' do
        result = :not_called

        expect { result = described_class.dispatch?(event) }.not_to exceed_query_limit(0)
        expect(result).to be(false)
      end
    end

    context 'when the group moves out of the default Organization into an unbilled Organization' do
      let(:old_organization_id) { default_organization.id }

      before do
        stub_feature_flags(organization_billing: default_organization)
      end

      it 'is false' do
        expect(described_class.dispatch?(event)).to be(false)
      end
    end

    context 'when organization_billing is disabled for both Organizations' do
      before do
        stub_feature_flags(organization_billing: false)
      end

      it 'is false' do
        expect(described_class.dispatch?(event)).to be(false)
      end
    end

    context 'when organization_billing is enabled for the new Organization' do
      it 'is true' do
        expect(described_class.dispatch?(event)).to be(true)
      end

      it 'does not look up the Organization' do
        recorder = ActiveRecord::QueryRecorder.new { described_class.dispatch?(event) }

        expect(recorder.log).not_to include(a_string_including('FROM "organizations"'))
      end
    end

    context 'when organization_billing is enabled for the old Organization' do
      let(:new_organization_id) { default_organization.id }

      before do
        stub_feature_flags(organization_billing: old_organization)
      end

      it 'is true' do
        expect(described_class.dispatch?(event)).to be(true)
      end
    end
  end
end
