# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::Widgets::AiSession::Build, feature_category: :duo_agent_platform do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be_with_reload(:other_user) { create(:user, developer_of: project) }
  let_it_be_with_reload(:work_item) { create(:work_item, project: project) }

  let(:current_user) { user }

  subject(:build) { described_class.new(work_item, current_user) }

  before do
    stub_licensed_features(ai_workflows: true)
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_call_original
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
    allow_any_instance_of(User).to receive(:allowed_to_use).and_return( # rubocop:disable RSpec/AnyInstanceOf -- not the next instance
      Ai::UserAuthorizable::Response.new(allowed?: true, namespace_ids: [group.id])
    )
  end

  def create_session(*traits, owner: user, **attributes)
    create(:duo_workflows_workflow, *traits, project: project, user: owner, issue_id: work_item.id,
      workflow_definition: ::Ai::Catalog::FoundationalFlow.developer_v1.reference, **attributes)
  end

  def link_merge_request(session, merge_request, link_type = :created)
    create(:duo_workflows_workflow_merge_request, workflow: session, merge_request: merge_request,
      link_type: link_type)
  end

  def create_merge_request(*traits, **attributes)
    create(:merge_request, *traits, source_project: project, source_branch: "branch-#{SecureRandom.hex(4)}",
      **attributes)
  end

  shared_examples 'no build' do
    it 'has no state, session or merge requests' do
      expect(build).to have_attributes(state: nil, session: nil, merge_requests: [])
    end
  end

  context 'without sessions' do
    it_behaves_like 'no build'
  end

  context 'with sessions of other flows only' do
    before do
      create(:duo_workflows_workflow, :running, project: project, user: user, issue_id: work_item.id)
    end

    it_behaves_like 'no build'
  end

  context 'with a session the user cannot read' do
    before do
      create_session(:running, owner: other_user)
    end

    it_behaves_like 'no build'
  end

  context 'when signed out' do
    let(:current_user) { nil }

    before do
      create_session(:running)
    end

    it_behaves_like 'no build'
  end

  context 'with an active session' do
    let_it_be(:session) { create_session(:running) }

    it 'is developing' do
      expect(build).to have_attributes(state: :developing, session: session)
    end

    context 'when the session started from an open merge request' do
      let_it_be_with_reload(:merge_request) { create_merge_request }

      before_all do
        link_merge_request(session, merge_request, :source)
      end

      it 'is updating' do
        expect(build.state).to eq(:updating)
      end

      it 'does not count the source merge request as created' do
        expect(build.merge_requests).to be_empty
      end

      context 'when the merge request is locked' do
        before do
          merge_request.lock_mr
        end

        it 'is updating' do
          expect(build.state).to eq(:updating)
        end
      end

      context 'when the merge request is closed' do
        before do
          merge_request.close!
        end

        it 'is developing' do
          expect(build.state).to eq(:developing)
        end
      end
    end

    context 'when the session started from a merge request the user cannot read' do
      before do
        link_merge_request(session, create(:merge_request, source_project: create(:project, :private)), :source)
      end

      it 'is developing' do
        expect(build.state).to eq(:developing)
      end
    end

    it 'prefers the active session over a newer one that ended' do
      create_session(:finished)

      expect(build).to have_attributes(state: :developing, session: session)
    end
  end

  context 'with a session waiting for the user' do
    where(:status_trait) { %i[input_required plan_approval_required tool_call_approval_required] }

    with_them do
      it 'is awaiting input' do
        session = create_session(status_trait)

        expect(build).to have_attributes(state: :awaiting_input, session: session)
      end
    end
  end

  context 'with an update implementation session' do
    let_it_be(:merge_request) { create_merge_request }
    let_it_be(:implementation) { create_session(:finished) }

    before_all do
      link_merge_request(implementation, merge_request)
    end

    it 'is updating while the session is active, even without a source merge request' do
      update = create_session(:running, source_type: :work_item_update_implementation)

      expect(build).to have_attributes(state: :updating, session: update, merge_requests: [merge_request])
    end

    where(:status_trait) { %i[failed stopped] }

    with_them do
      it 'keeps the earlier implementation state when the update ended early' do
        create_session(status_trait, source_type: :work_item_update_implementation)

        expect(build).to have_attributes(state: :ready_for_review, session: implementation,
          merge_requests: [merge_request])
      end
    end

    it 'counts a finished update session' do
      update = create_session(:finished, source_type: :work_item_update_implementation)

      expect(build).to have_attributes(state: :ready_for_review, session: update)
    end
  end

  context 'with a paused session' do
    let_it_be(:session) { create_session(:paused) }

    it 'treats the session as ended' do
      expect(build).to have_attributes(state: :needs_attention, session: session)
    end

    it 'does not prefer the paused session over a newer one that ended' do
      newer = create_session(:failed)

      expect(build).to have_attributes(state: :failed, session: newer)
    end
  end

  context 'when the newest session failed' do
    it 'is failed' do
      session = create_session(:failed)

      expect(build).to have_attributes(state: :failed, session: session)
    end
  end

  context 'when the newest session was stopped' do
    it 'is canceled, even when an older session created a merge request' do
      link_merge_request(create_session(:finished), create_merge_request)
      session = create_session(:stopped)

      expect(build).to have_attributes(state: :canceled, session: session)
    end
  end

  context 'when the sessions finished' do
    let_it_be(:session) { create_session(:finished) }

    it 'needs attention without created merge requests' do
      expect(build).to have_attributes(state: :needs_attention, session: session, merge_requests: [])
    end

    it 'treats an idle session as finished' do
      idle_session = create_session(:idle)

      expect(build).to have_attributes(state: :needs_attention, session: idle_session)
    end

    it 'needs attention when the user cannot read the created merge request' do
      link_merge_request(session, create(:merge_request, source_project: create(:project, :private)))

      expect(build).to have_attributes(state: :needs_attention, merge_requests: [])
    end

    it 'is canceled when every created merge request was closed' do
      link_merge_request(session, create_merge_request(:closed))

      expect(build).to have_attributes(state: :canceled, merge_requests: [])
    end

    it 'is ready for review when an open merge request has no reviewers' do
      without_reviewers = create_merge_request
      with_reviewers = create_merge_request(reviewers: [other_user])
      link_merge_request(session, without_reviewers)
      link_merge_request(session, with_reviewers)

      expect(build).to have_attributes(state: :ready_for_review)
      expect(build.merge_requests).to contain_exactly(without_reviewers, with_reviewers)
    end

    it 'treats a locked merge request as open' do
      locked = create_merge_request(:locked)
      link_merge_request(session, locked)

      expect(build).to have_attributes(state: :ready_for_review, merge_requests: [locked])
    end

    it 'is in review when every open merge request has reviewers' do
      merge_request = create_merge_request(reviewers: [other_user])
      link_merge_request(session, merge_request)
      link_merge_request(session, create_merge_request(:merged))

      expect(build.state).to eq(:in_review)
    end

    it 'is merged when no created merge request is left open' do
      merged = create_merge_request(:merged)
      link_merge_request(session, merged)
      link_merge_request(session, create_merge_request(:closed))

      expect(build).to have_attributes(state: :merged, merge_requests: [merged])
    end

    it 'counts a merge request created by several sessions once' do
      merge_request = create_merge_request
      link_merge_request(session, merge_request)
      link_merge_request(create_session(:finished), merge_request)

      expect(build.merge_requests).to eq([merge_request])
    end

    it 'does not count a readable merge request created by a session the user cannot read' do
      link_merge_request(create_session(:finished, owner: other_user), create_merge_request)

      expect(build).to have_attributes(state: :needs_attention, session: session, merge_requests: [])
    end
  end

  it 'considers only the newest sessions' do
    stub_const("#{described_class}::SESSIONS_LIMIT", 1)
    link_merge_request(create_session(:finished), create_merge_request)
    newest = create_session(:finished)

    expect(build).to have_attributes(state: :needs_attention, session: newest, merge_requests: [])
  end

  it 'loads in a fixed number of queries regardless of the number of sessions and merge requests', :request_store do
    link_merge_request(create_session(:finished), create_merge_request(reviewers: [other_user]))

    described_class.new(work_item, current_user).state
    control = ActiveRecord::QueryRecorder.new { described_class.new(work_item, current_user).state }

    2.times { link_merge_request(create_session(:finished), create_merge_request(reviewers: [other_user])) }

    expect { described_class.new(work_item, current_user).state }.not_to exceed_query_limit(control)
  end

  it 'loads in a fixed number of queries regardless of the number of target projects', :request_store do
    link_to_new_project = ->(target_project) do
      link_merge_request(create_session(:finished),
        create_merge_request(source_project: target_project, target_project: target_project))
    end
    load_state = -> do
      Gitlab::SafeRequestStore.clear!
      ApplicationRecord.cache { described_class.new(WorkItem.find(work_item.id), User.find(user.id)).state }
    end

    create_list(:project, 2, group: group, developers: user).each(&link_to_new_project)

    load_state.call
    control = ActiveRecord::QueryRecorder.new { load_state.call }

    create_list(:project, 3, group: group, developers: user).each(&link_to_new_project)

    expect { load_state.call }.not_to exceed_query_limit(control)
  end
end
