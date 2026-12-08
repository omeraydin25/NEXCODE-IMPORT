# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Repositories::WorkItems::RemoveDeletedMilestonesService, :clean_gitlab_redis_shared_state,
  feature_category: :importers do
  using RSpec::Parameterized::TableSyntax

  let_it_be_with_reload(:project) { create(:project, :github_import) }
  let_it_be_with_reload(:repository) do
    create(:import_sync_repository, :oauth, project: project, provider_full_name: 'example/connected')
  end

  let!(:kept_milestone) { create(:milestone, project: project, iid: 201) }
  let!(:deleted_milestone) { create(:milestone, project: project, iid: 202) }

  let(:client) { instance_double(Gitlab::GithubImport::Client) }
  let(:lease_context) do
    instance_double(Import::Sync::Repositories::ApplicationLease::Context, renew!: true, verify!: true)
  end

  let(:listed_milestones) { [{ number: 201 }] }

  subject(:execute) { described_class.new(repository, client: client, lease_context: lease_context).execute }

  before do
    allow(client).to receive(:each_page)
      .with(:milestones, nil, 'example/connected', state: 'all')
      .and_yield(Gitlab::GithubImport::Client::Page.new(listed_milestones, nil))
    allow(client).to receive(:milestone).with('example/connected', 202).and_raise(Octokit::NotFound)
    # Simulates deleted_milestone having come from GitHub in an earlier pass; without this, the
    # provenance guard leaves it alone the same as a milestone GitLab created natively.
    Gitlab::GithubImport::MilestoneFinder.new(project).mark_seen_from_provider!(202)
  end

  it 'removes a milestone deleted on GitHub and keeps the others', :aggregate_failures do
    expect(Gitlab::GithubImport::Logger).to receive(:info).with(
      hash_including(message: 'removed GitHub milestone deleted on GitHub', milestone_id: deleted_milestone.id,
        provider_object_xid: 202)
    )

    execute

    expect(Milestone.exists?(deleted_milestone.id)).to be(false)
    expect(Milestone.exists?(kept_milestone.id)).to be(true)
    expect(client).not_to have_received(:milestone).with('example/connected', 201)
    expect(lease_context).to have_received(:verify!)
  end

  it 'clears the milestone finder cache entry for the removed milestone' do
    finder = Gitlab::GithubImport::MilestoneFinder.new(project)
    finder.build_cache
    representation = instance_double(Gitlab::GithubImport::Representation::Issue, milestone_number: 202)
    expect(finder.id_for(representation)).to eq(deleted_milestone.id)

    execute

    expect(Gitlab::GithubImport::MilestoneFinder.new(project).id_for(representation)).to be_nil
  end

  it 'removes activity events that referenced the removed milestone without orphaning others' do
    own_event = create(:event, :closed, project: project, target: deleted_milestone)
    other_event = create(:event, :closed, project: project, target: kept_milestone)

    execute

    expect(Event.exists?(own_event.id)).to be(false)
    expect(other_event.reload.target_id).to eq(kept_milestone.id)
  end

  it 'removes a board list scoped to the removed milestone, same as a native milestone delete' do
    stub_licensed_features(board_milestone_lists: true)
    board = create(:board, project: project)
    own_list = create(:list, board: board, list_type: :milestone, milestone: deleted_milestone, label: nil)
    other_list = create(:list, board: board, list_type: :milestone, milestone: kept_milestone, label: nil)

    execute

    expect(List.exists?(own_list.id)).to be(false)
    expect(List.exists?(other_list.id)).to be(true)
  end

  it 'skips a milestone removed while GitHub was checked' do
    allow(client).to receive(:milestone).with('example/connected', 202) do
      deleted_milestone.delete
      raise Octokit::NotFound
    end

    expect(Gitlab::GithubImport::Logger).not_to receive(:info)

    expect { execute }.not_to raise_error
  end

  it 'keeps a milestone listed only on a later page' do
    allow(client).to receive(:each_page)
      .with(:milestones, nil, 'example/connected', state: 'all')
      .and_yield(Gitlab::GithubImport::Client::Page.new(listed_milestones, nil))
      .and_yield(Gitlab::GithubImport::Client::Page.new([{ number: 202 }], nil))

    expect { execute }.not_to change { Milestone.count }
    expect(client).not_to have_received(:milestone)
  end

  it 'keeps the milestone when the lease is lost before removing it' do
    allow(lease_context).to receive(:verify!)
      .and_raise(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')

    expect { execute }.to raise_error(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')
    expect(Milestone.exists?(deleted_milestone.id)).to be(true)
  end

  where(:error) { [Octokit::Forbidden, Octokit::ServerError] }

  with_them do
    it 'keeps the milestone and raises when GitHub fails to answer' do
      allow(client).to receive(:milestone).with('example/connected', 202).and_raise(error)

      expect { execute }.to raise_error(error)
      expect(Milestone.exists?(deleted_milestone.id)).to be(true)
    end
  end

  it 'keeps a milestone that GitHub still returns' do
    allow(client).to receive(:milestone).with('example/connected', 202).and_return({ number: 202 })

    expect { execute }.not_to change { Milestone.count }
  end

  it 'does not list GitHub milestones when the project has none' do
    Milestone.where(project: project).delete_all

    execute

    expect(client).not_to have_received(:each_page)
  end

  it 'leaves milestones of another project alone' do
    other_milestone = create(:milestone, iid: 203)

    execute

    expect(Milestone.exists?(other_milestone.id)).to be(true)
    expect(client).not_to have_received(:milestone).with('example/connected', 203)
  end

  it 'never removes a group milestone even when its iid is unlisted' do
    group = create(:group)
    project.update!(namespace: group)
    group_milestone = create(:milestone, group: group, iid: 500)

    execute

    expect(Milestone.exists?(group_milestone.id)).to be(true)
    expect(client).not_to have_received(:milestone).with('example/connected', 500)
  end

  it 'never removes a milestone GitHub has not reported, even when its iid is unlisted', :aggregate_failures do
    native_milestone = create(:milestone, project: project, iid: 900)

    execute

    expect(Milestone.exists?(native_milestone.id)).to be(true)
    expect(client).not_to have_received(:milestone).with('example/connected', 900)
  end

  it 'marks a milestone seen from the provider as soon as a listing page reports it' do
    finder = Gitlab::GithubImport::MilestoneFinder.new(project)
    native_milestone = create(:milestone, project: project, iid: 901)
    allow(client).to receive(:each_page)
      .with(:milestones, nil, 'example/connected', state: 'all')
      .and_yield(Gitlab::GithubImport::Client::Page.new([{ number: 201 }, { number: 901 }], nil))

    expect(finder.seen_from_provider?(901)).to be(false)

    execute

    expect(finder.seen_from_provider?(901)).to be(true)
    expect(Milestone.exists?(native_milestone.id)).to be(true)
  end
end
