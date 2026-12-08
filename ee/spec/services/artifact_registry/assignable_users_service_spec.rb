# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::AssignableUsersService, feature_category: :artifact_registry do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_user) { create(:organization_owner, organization: organization).user }
  let_it_be(:assigned_organization_users) do
    Array.new(3) do |index|
      user = create(:user, organizations: [], name: "Searchable Assigned #{index}")
      create(:organization_user, organization: organization, user: user)
    end
  end

  let_it_be(:free_organization_users) do
    Array.new(3) do |index|
      user = create(:user, organizations: [], name: "Searchable Free #{index}")
      create(:organization_user, organization: organization, user: user)
    end
  end

  let(:repository_id) { Gitlab::Utils.uuid_v7 }
  let(:lookup_service) { instance_double(ArtifactRegistry::LookupRoleAssignmentsService) }
  let(:search) { 'searchable' }
  let(:page_size) { 100 }
  let(:after_user_id) { 0 }

  def assignments_of(user_ids)
    user_ids.map do |user_id|
      ::Gitlab::Iam::Relationships::V1::Relationship.new(
        subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
          identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: user_id.to_s)
        )
      )
    end
  end

  before do
    allow(ArtifactRegistry::LookupRoleAssignmentsService).to receive(:new).and_return(lookup_service)
    allow(lookup_service).to receive(:preflight_error).and_return(nil)
    allow(lookup_service).to receive(:execute) do |subjects:|
      ServiceResponse.success(payload: {
        role_assignments: assignments_of(subjects & assigned_organization_users.map(&:user_id)),
        next_page_token: nil
      })
    end
  end

  subject(:execute) do
    described_class.new(
      current_user: current_user, organization: organization, repository_id: repository_id, search: search,
      page_size: page_size, after_user_id: after_user_id
    ).execute
  end

  it 'returns the matches who hold no direct role, and no cursor when a single batch holds them all',
    :aggregate_failures do
    expect(execute).to be_success
    expect(execute.payload).to eq(organization_users: free_organization_users, next_cursor_id: nil)
    expect(lookup_service).to have_received(:execute).once
      .with(subjects: (assigned_organization_users + free_organization_users).map(&:user_id))
  end

  it 'keeps the IAM reads of every batch within the GraphQL request timeout' do
    expect(described_class::MAX_BATCHES * ArtifactRegistry::BaseService::READ_TIMEOUT_SECONDS)
      .to be < Gitlab.config.gitlab.graphql_timeout
  end

  it 'ends a request within the GraphQL request timeout when the last batch starts at the runtime limit' do
    batch_seconds = (described_class::BATCH_STATEMENT_TIMEOUT_MS / 1000.0) + ArtifactRegistry::BaseService::READ_TIMEOUT_SECONDS

    expect(described_class::MAX_RUNTIME + batch_seconds).to be < Gitlab.config.gitlab.graphql_timeout
  end

  it 'reads each batch with the batch statement timeout' do
    allow(ApplicationRecord).to receive(:with_fast_read_statement_timeout).and_call_original

    execute

    expect(ApplicationRecord).to have_received(:with_fast_read_statement_timeout)
      .with(described_class::BATCH_STATEMENT_TIMEOUT_MS)
  end

  [0, ArtifactRegistry::LookupRoleAssignmentsService::MAX_PAGE_SIZE].each do |invalid_page_size|
    it "rejects a page size of #{invalid_page_size}" do
      expect do
        described_class.new(
          current_user: current_user, organization: organization, repository_id: repository_id, search: search,
          page_size: invalid_page_size
        )
      end.to raise_error(ArgumentError, 'page_size is out of range')
    end
  end

  it 'looks up every batch on the repository with one service and the page-load deadline' do
    execute

    expect(ArtifactRegistry::LookupRoleAssignmentsService).to have_received(:new).once.with(
      current_user: current_user,
      organization: organization,
      resource_ids: [repository_id],
      timeout: ArtifactRegistry::BaseService::READ_TIMEOUT_SECONDS
    )
  end

  context 'when the organization user order differs from the user order' do
    let_it_be(:earlier_user) { create(:user, organizations: [], name: 'Searchable Late 0') }
    let_it_be(:later_user) { create(:user, organizations: [], name: 'Searchable Late 1') }
    let_it_be(:later_organization_user) { create(:organization_user, organization: organization, user: later_user) }
    let_it_be(:earlier_organization_user) do
      create(:organization_user, organization: organization, user: earlier_user)
    end

    it 'scans the candidates in user id order' do
      expect(execute.payload[:organization_users].last(2)).to eq([earlier_organization_user, later_organization_user])
    end
  end

  context 'when the first batch of matches all hold a role' do
    let(:page_size) { 2 }

    it 'reads further batches until the page fills, and resumes after the last returned row',
      :aggregate_failures do
      expect(execute.payload).to eq(
        organization_users: free_organization_users.first(2), next_cursor_id: free_organization_users.second.user_id
      )
      expect(lookup_service).to have_received(:execute).exactly(3).times
    end
  end

  context 'when resuming after the last returned row' do
    let(:page_size) { 2 }
    let(:after_user_id) { free_organization_users.second.user_id }

    it 'returns the matches that are left and no cursor' do
      expect(execute.payload).to eq(organization_users: [free_organization_users.third], next_cursor_id: nil)
    end
  end

  context 'when a batch shorter than the page size fills the page' do
    let(:page_size) { 3 }
    let(:after_user_id) { assigned_organization_users.second.user_id }

    it 'returns no cursor, as no match is left', :aggregate_failures do
      expect(execute.payload).to eq(organization_users: free_organization_users, next_cursor_id: nil)
      expect(lookup_service).to have_received(:execute).twice
    end
  end

  context 'when the batch limit is reached before the page fills' do
    let(:page_size) { 1 }

    before do
      stub_const("#{described_class}::MAX_BATCHES", 2)
    end

    it 'returns the last scanned row as the cursor', :aggregate_failures do
      expect(execute.payload).to eq(organization_users: [], next_cursor_id: assigned_organization_users.second.user_id)
      expect(lookup_service).to have_received(:execute).twice
    end

    context 'when resuming after the last scanned row' do
      let(:after_user_id) { assigned_organization_users.second.user_id }

      it 'checks the candidates that follow it' do
        expect(execute.payload[:organization_users]).to eq([free_organization_users.first])
      end
    end
  end

  context 'when the runtime limit is reached before the page fills' do
    let(:page_size) { 1 }

    before do
      allow_next_instance_of(Gitlab::Metrics::RuntimeLimiter, described_class::MAX_RUNTIME) do |limiter|
        allow(limiter).to receive(:over_time?).and_return(true)
      end
    end

    it 'stops after the first batch and returns the last scanned row as the cursor', :aggregate_failures do
      expect(execute.payload).to eq(organization_users: [], next_cursor_id: assigned_organization_users.first.user_id)
      expect(lookup_service).to have_received(:execute).once
    end
  end

  context 'when a batch read is cancelled' do
    let(:page_size) { 1 }
    let(:cancelled_batch) { 1 }

    before do
      batch = 0
      allow(ApplicationRecord).to receive(:with_fast_read_statement_timeout)
        .and_wrap_original do |original, timeout_ms, &block|
          batch += 1
          raise ActiveRecord::QueryCanceled if batch == cancelled_batch

          original.call(timeout_ms, &block)
        end
      allow(Gitlab::ErrorTracking).to receive(:log_exception)
    end

    it 'returns a timeout error for the first batch and logs the cancel', :aggregate_failures do
      expect(execute).to be_error
      expect(execute.reason).to eq(:search_too_broad)
      expect(lookup_service).not_to have_received(:execute)
      expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(an_instance_of(ActiveRecord::QueryCanceled))
    end

    context 'when a later batch is cancelled' do
      let(:cancelled_batch) { 2 }

      it 'returns the page so far and the last scanned row as the cursor', :aggregate_failures do
        expect(execute).to be_success
        expect(execute.payload).to eq(organization_users: [], next_cursor_id: assigned_organization_users.first.user_id)
        expect(lookup_service).to have_received(:execute).once
      end
    end
  end

  context 'when no user matches' do
    let(:search) { 'nobody-by-this-name' }

    it 'returns an empty page and no cursor', :aggregate_failures do
      expect(execute.payload).to eq(organization_users: [], next_cursor_id: nil)
      expect(lookup_service).to have_received(:execute).once.with(subjects: [])
    end
  end

  context 'when the caller or the input is refused' do
    let(:refusal) { ServiceResponse.error(message: 'refused', reason: :not_found) }

    before do
      allow(lookup_service).to receive(:preflight_error).and_return(refusal)
      allow(Organizations::OrganizationUsersFinder).to receive(:new).and_call_original
    end

    it 'returns the refusal before it searches the users', :aggregate_failures do
      expect(execute).to be(refusal)
      expect(Organizations::OrganizationUsersFinder).not_to have_received(:new)
      expect(lookup_service).not_to have_received(:execute)
    end
  end

  context 'when a lookup fails' do
    let(:lookup_error) { ServiceResponse.error(message: 'lookup failed', reason: :unavailable) }

    before do
      allow(lookup_service).to receive(:execute).and_return(lookup_error)
    end

    it 'returns the lookup error' do
      expect(execute).to be(lookup_error)
    end
  end
end
