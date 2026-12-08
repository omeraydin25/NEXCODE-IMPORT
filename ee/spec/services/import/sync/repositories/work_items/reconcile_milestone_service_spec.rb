# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Repositories::WorkItems::ReconcileMilestoneService, :clean_gitlab_redis_shared_state,
  feature_category: :importers do
  let_it_be_with_reload(:project) { create(:project, :github_import) }
  let_it_be_with_reload(:repository) { create(:import_sync_repository, :oauth, project: project) }

  let(:client) { instance_double(Gitlab::GithubImport::Client, web_endpoint: 'https://github.com') }
  let(:fence) { instance_spy(Import::Sync::Repositories::ApplicationLease::Context) }
  let(:updated_at) { Time.zone.parse('2026-10-20 12:00:00') }
  let(:provider_milestone) do
    {
      number: 7,
      title: 'v1.0',
      description: 'First milestone',
      state: 'open',
      due_on: Time.zone.parse('2026-11-01 00:00:00'),
      created_at: Time.zone.parse('2026-10-01 12:00:00'),
      updated_at: updated_at
    }
  end

  subject(:service) { described_class.new(repository, client: client, verify_fence: -> { fence.verify! }) }

  context 'when the milestone is new' do
    it 'creates the milestone from GitHub', :aggregate_failures do
      expect { service.execute(provider_milestone) }.to change { project.milestones.count }.by(1)

      milestone = project.milestones.find_by_iid(7)
      expect(milestone).to have_attributes(
        title: 'v1.0',
        description: 'First milestone',
        state: 'active',
        due_date: Date.new(2026, 11, 1)
      )
    end

    it 'creates a closed milestone from GitHub' do
      service.execute(provider_milestone.merge(state: 'closed'))

      expect(project.milestones.find_by_iid(7).state).to eq('closed')
    end

    it 'refreshes the milestone finder cache so a same-pass issue can resolve it' do
      service.execute(provider_milestone)

      milestone = project.milestones.find_by_iid(7)
      representation = instance_double(Gitlab::GithubImport::Representation::Issue, milestone_number: 7)

      expect(Gitlab::GithubImport::MilestoneFinder.new(project).id_for(representation)).to eq(milestone.id)
    end

    it 'creates a milestone without a due date' do
      service.execute(provider_milestone.merge(due_on: nil))

      expect(project.milestones.find_by_iid(7).due_date).to be_nil
    end

    it 'marks the milestone number seen from the provider, so RemoveDeletedMilestonesService may delete it later' do
      service.execute(provider_milestone)

      expect(Gitlab::GithubImport::MilestoneFinder.new(project).seen_from_provider?(7)).to be(true)
    end

    it 'keeps the project iid counter in sync with the created milestone, so GitLab can allocate the next iid' do
      # Seeds the counter the way GitHub import does (Stage::ImportRepositoryWorker#collect_milestone_iids),
      # ahead of any milestone actually existing, so a later GitLab create can't fall back to max(iid).
      Milestone.track_project_iid!(project, 3)

      service.execute(provider_milestone.merge(number: 4))

      new_gitlab_milestone = Milestones::CreateService.new(
        project, project.first_owner, title: 'Created in GitLab'
      ).execute

      expect(new_gitlab_milestone).to be_persisted
      expect(new_gitlab_milestone.iid).to eq(5)
    end

    it 'verifies the fence before creating the milestone' do
      service.execute(provider_milestone)

      expect(fence).to have_received(:verify!)
    end

    it 'creates nothing when the lease is lost before the write' do
      allow(fence).to receive(:verify!)
        .and_raise(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')

      expect { service.execute(provider_milestone) }
        .to raise_error(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')
      expect(project.milestones.find_by_iid(7)).to be_nil
    end

    context 'when the title collides with a group milestone' do
      let_it_be_with_reload(:group) { create(:group) }
      let_it_be_with_reload(:project) { create(:project, :github_import, group: group) }
      let_it_be_with_reload(:repository) { create(:import_sync_repository, :oauth, project: project) }

      before do
        create(:milestone, group: group, title: 'v1.0')
      end

      it 'skips the invalid milestone instead of raising', :aggregate_failures do
        expect(Gitlab::GithubImport::Logger).to receive(:warn).with(
          hash_including(message: 'skipping invalid GitHub milestone', provider_object_xid: 7)
        )

        expect { service.execute(provider_milestone) }.not_to raise_error
        expect(project.milestones.find_by_iid(7)).to be_nil
      end
    end
  end

  context 'when the milestone already exists' do
    let!(:milestone) do
      create(:milestone, project: project, iid: 7, title: 'Old title', description: 'Old description',
        state: 'active', due_date: Date.new(2026, 10, 1))
    end

    it 'updates the milestone from GitHub', :aggregate_failures do
      expect { service.execute(provider_milestone) }.not_to change { project.milestones.count }

      expect(milestone.reload).to have_attributes(
        title: 'v1.0',
        description: 'First milestone',
        state: 'active',
        due_date: Date.new(2026, 11, 1)
      )
    end

    it 'closes a milestone GitHub closed' do
      service.execute(provider_milestone.merge(state: 'closed'))

      expect(milestone.reload.state).to eq('closed')
    end

    it 'reopens a milestone GitHub reopened' do
      milestone.update!(state: :closed)

      service.execute(provider_milestone.merge(state: 'open'))

      expect(milestone.reload.state).to eq('active')
    end

    it 'clears the due date when GitHub removes it' do
      service.execute(provider_milestone.merge(due_on: nil))

      expect(milestone.reload.due_date).to be_nil
    end

    it 'does not write when nothing differs' do
      milestone.update!(title: 'v1.0', description: 'First milestone', state: :active,
        due_date: Date.new(2026, 11, 1))

      expect { service.execute(provider_milestone) }.not_to change { milestone.reload.updated_at }
    end

    it 'does not rebuild the milestone finder cache' do
      finder = instance_spy(Gitlab::GithubImport::MilestoneFinder)
      allow(Gitlab::GithubImport::MilestoneFinder).to receive(:new).and_return(finder)

      service.execute(provider_milestone)

      expect(finder).not_to have_received(:build_cache)
    end

    it 'verifies the fence before updating the milestone' do
      service.execute(provider_milestone)

      expect(fence).to have_received(:verify!)
    end

    it 'leaves the milestone alone when the lease is lost before the update' do
      allow(fence).to receive(:verify!)
        .and_raise(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')

      expect { service.execute(provider_milestone) }
        .to raise_error(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')
      expect(milestone.reload.title).to eq('Old title')
    end

    it 'does not verify the fence when nothing differs' do
      milestone.update!(title: 'v1.0', description: 'First milestone', state: :active,
        due_date: Date.new(2026, 11, 1))

      service.execute(provider_milestone)

      expect(fence).not_to have_received(:verify!)
    end

    context 'when the renamed title collides with another milestone' do
      let!(:other_milestone) { create(:milestone, project: project, iid: 8, title: 'v1.0') }

      it 'skips the invalid update instead of raising', :aggregate_failures do
        expect(Gitlab::GithubImport::Logger).to receive(:warn).with(
          hash_including(message: 'skipping invalid GitHub milestone', provider_object_xid: 7)
        )

        expect { service.execute(provider_milestone) }.not_to raise_error
        expect(milestone.reload.title).to eq('Old title')
      end
    end
  end

  it 'formats the description as markdown' do
    allow(Gitlab::GithubImport::MarkdownText).to receive(:format).and_call_original

    service.execute(provider_milestone)

    expect(Gitlab::GithubImport::MarkdownText).to have_received(:format).with(
      'First milestone', project: project, client: client
    )
  end
end
