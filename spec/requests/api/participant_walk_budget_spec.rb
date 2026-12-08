# frozen_string_literal: true

require 'spec_helper'

# Kept in its own file: it lists every REST endpoint guarded by the participant walk budget, and resets the
# rate limiting Redis, which the endpoint specs do not expect.
RSpec.describe 'REST endpoints guarded by the participant walk budget', :clean_gitlab_redis_rate_limiting,
  feature_category: :team_planning do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:author) { create(:user) }
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public, developers: user) }
  let_it_be(:target_project) { create(:project, :public, developers: user) }

  let(:issue) { create(:issue, project: project, author: author) }
  let(:budget_scope) { { user: user } }

  before do
    create(:note, noteable: issue, project: project, note: "Thanks @#{author.username}")
  end

  def spend_participant_walk_budget(scope)
    stub_application_setting(participant_walk_seconds_limit: 1)
    Gitlab::ApplicationRateLimiter.throttled?(:participant_walk_seconds, scope: scope, cost: 2.0)
  end

  shared_examples 'an endpoint rejecting callers whose participant walk budget is spent' do
    context 'when the budget is spent' do
      before do
        spend_participant_walk_budget(budget_scope)
      end

      it 'returns 429 Too Many Requests before doing any work', :aggregate_failures do
        allow(Gitlab::AuthLogger).to receive(:error).and_call_original
        expect(Gitlab::AuthLogger).to receive(:error).with(
          hash_including(message: 'Application_Rate_Limiter_Request', env: :participant_walk_seconds_request_limit)
        )
        expect(Gitlab::RateLimit::ParticipantWalkBudget).not_to receive(:start)

        make_request

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(response.headers['RateLimit-Name']).to eq('participant_walk_seconds')
      end

      context 'when the participant_walk_rate_limit flag is disabled' do
        before do
          stub_feature_flags(participant_walk_rate_limit: false)
        end

        it 'does not reject the request' do
          make_request

          expect(response).to have_gitlab_http_status(success_status)
        end
      end
    end
  end

  shared_examples 'an endpoint guarded by the participant walk budget' do
    it 'charges the time spent computing participants to the caller' do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
        .with(:participant_walk_seconds, scope: budget_scope, cost: kind_of(Float))
        .at_least(:once).and_call_original

      make_request

      expect(response).to have_gitlab_http_status(success_status)
    end

    it_behaves_like 'an endpoint rejecting callers whose participant walk budget is spent'
  end

  describe 'GET /issues/:id' do
    let_it_be(:admin) { create(:admin) }

    let(:budget_scope) { { user: admin } }
    let(:success_status) { :ok }

    subject(:make_request) { get api("/issues/#{issue.id}", admin, admin_mode: true) }

    it_behaves_like 'an endpoint guarded by the participant walk budget'
  end

  describe 'GET /projects/:id/issues/:issue_iid' do
    let(:success_status) { :ok }

    subject(:make_request) { get api("/projects/#{project.id}/issues/#{issue.iid}", user) }

    it_behaves_like 'an endpoint guarded by the participant walk budget'

    it 'does not charge a caller who is a direct participant' do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
      expect(Gitlab::ApplicationRateLimiter)
        .not_to receive(:throttled?).with(:participant_walk_seconds, hash_including(:cost))

      get api("/projects/#{project.id}/issues/#{issue.iid}", author)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'does not check the budget for anonymous callers, who never compute participants' do
      spend_participant_walk_budget({ ip: '127.0.0.1' })

      expect(Gitlab::RateLimit::ParticipantWalkBudget).not_to receive(:start)

      get api("/projects/#{project.id}/issues/#{issue.iid}")

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  describe 'callers without access to the issue' do
    let_it_be(:private_project) { create(:project, :private) }
    let_it_be(:private_issue) { create(:issue, project: private_project) }

    before do
      stub_feature_flags(work_item_rest_api: true)
      spend_participant_walk_budget(budget_scope)
    end

    where(:http_method, :path) do
      :get  | lazy { "/projects/#{private_project.id}/issues/#{private_issue.iid}" }
      :get  | lazy { "/projects/#{private_project.id}/issues/#{private_issue.iid}/participants" }
      :put  | lazy { "/projects/#{private_project.id}/issues/#{private_issue.iid}" }
      :post | lazy { "/projects/#{private_project.id}/issues/#{private_issue.iid}/subscribe" }
      :get  | lazy { "/projects/#{private_project.id}/-/work_items/#{private_issue.iid}?features=notifications" }
    end

    with_them do
      it 'returns 404 Not Found, not 429 Too Many Requests, when the budget is spent' do
        public_send(http_method, api(path, user), params: http_method == :put ? { title: 'New' } : {})

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'GET /projects/:id/issues/:issue_iid/participants' do
    let(:success_status) { :ok }

    subject(:make_request) { get api("/projects/#{project.id}/issues/#{issue.iid}/participants", user) }

    it_behaves_like 'an endpoint guarded by the participant walk budget'

    context 'when the caller is anonymous' do
      let(:budget_scope) { { ip: '127.0.0.1' } }

      subject(:make_request) { get api("/projects/#{project.id}/issues/#{issue.iid}/participants") }

      it_behaves_like 'an endpoint guarded by the participant walk budget'
    end
  end

  describe 'PUT /projects/:id/issues/:issue_iid' do
    let(:success_status) { :ok }

    subject(:make_request) { put api("/projects/#{project.id}/issues/#{issue.iid}", user), params: { title: 'New' } }

    it_behaves_like 'an endpoint guarded by the participant walk budget'

    it 'does not update the issue when the budget is spent' do
      spend_participant_walk_budget(budget_scope)

      expect { make_request }.not_to change { issue.reload.title }
    end
  end

  describe 'PUT /projects/:id/issues/:issue_iid/reorder' do
    let(:other_issue) { create(:issue, project: project) }
    let(:success_status) { :ok }

    subject(:make_request) do
      put api("/projects/#{project.id}/issues/#{issue.iid}/reorder", user), params: { move_after_id: other_issue.id }
    end

    it_behaves_like 'an endpoint guarded by the participant walk budget'
  end

  describe 'POST /projects/:id/issues/:issue_iid/move' do
    let(:success_status) { :created }

    subject(:make_request) do
      post api("/projects/#{project.id}/issues/#{issue.iid}/move", user), params: { to_project_id: target_project.id }
    end

    it_behaves_like 'an endpoint guarded by the participant walk budget'

    it 'does not move the issue when the budget is spent' do
      spend_participant_walk_budget(budget_scope)

      expect { make_request }.not_to change { issue.reload.moved_to }
    end
  end

  describe 'POST /projects/:id/issues/:subscribable_id/subscribe' do
    let(:success_status) { :created }

    subject(:make_request) { post api("/projects/#{project.id}/issues/#{issue.iid}/subscribe", user) }

    it_behaves_like 'an endpoint guarded by the participant walk budget'
  end

  describe 'subscribing to other resources' do
    let_it_be(:label) { create(:label, project: project) }
    let_it_be(:merge_request) { create(:merge_request, source_project: project, author: author) }

    before do
      spend_participant_walk_budget(budget_scope)
    end

    it 'does not reject label subscriptions when the budget is spent' do
      post api("/projects/#{project.id}/labels/#{label.id}/subscribe", user)

      expect(response).to have_gitlab_http_status(:created)
    end

    it 'does not reject merge request subscriptions when the budget is spent' do
      post api("/projects/#{project.id}/merge_requests/#{merge_request.iid}/subscribe", user)

      expect(response).to have_gitlab_http_status(:created)
    end
  end

  describe 'POST /projects/:id/issues/:subscribable_id/unsubscribe' do
    let(:success_status) { :not_modified }

    subject(:make_request) { post api("/projects/#{project.id}/issues/#{issue.iid}/unsubscribe", user) }

    it_behaves_like 'an endpoint guarded by the participant walk budget'
  end

  context 'with the work item REST API' do
    let(:work_item) { WorkItem.find(issue.id) }

    before do
      stub_feature_flags(work_item_rest_api: true)
    end

    describe 'GET /projects/:id/-/work_items/:work_item_iid' do
      let(:success_status) { :ok }

      subject(:make_request) do
        get api("/projects/#{project.id}/-/work_items/#{work_item.iid}", user), params: { features: 'notifications' }
      end

      it_behaves_like 'an endpoint guarded by the participant walk budget'

      it 'does not check the budget when the notifications feature is not requested' do
        spend_participant_walk_budget(budget_scope)

        expect(Gitlab::RateLimit::ParticipantWalkBudget).not_to receive(:start)

        get api("/projects/#{project.id}/-/work_items/#{work_item.iid}", user)

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end
end
