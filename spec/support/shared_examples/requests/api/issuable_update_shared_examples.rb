# frozen_string_literal: true

RSpec.shared_examples 'issuable update endpoint' do
  let(:area) { entity.class.name.underscore.pluralize }

  describe 'PUT /projects/:id/issues/:issue_iid' do
    let(:url) { "/projects/#{project.id}/#{area}/#{entity.iid}" }

    it 'clears labels when labels param is nil' do
      put api(url, user), params: { labels: 'label1' }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['labels']).to contain_exactly('label1')

      put api(url, user), params: { labels: nil }

      expect(response).to have_gitlab_http_status(:ok)
      json_response = Gitlab::Json.parse(response.body)
      expect(json_response['labels']).to be_empty
    end

    it 'updates the issuable with labels param as array' do
      allow(Gitlab::QueryLimiting::Transaction).to receive(:threshold).and_return(110)

      params = { labels: ['label1', 'label2', 'foo, bar', '&,?'] }

      put api(url, user), params: params

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['labels']).to include 'label1'
      expect(json_response['labels']).to include 'label2'
      expect(json_response['labels']).to include 'foo'
      expect(json_response['labels']).to include 'bar'
      expect(json_response['labels']).to include '&'
      expect(json_response['labels']).to include '?'
    end

    it 'clears milestone when milestone_id=0' do
      entity.update!(milestone: milestone)

      put api(url, user), params: { milestone_id: 0 }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['milestone']).to be_nil
    end

    context 'with lock_version' do
      let(:read_lock_version) { entity.reload.lock_version }

      def concurrent_edit
        entity.class.find(entity.id).update!(description: 'concurrent edit')
      end

      it 'updates the issuable when lock_version is omitted, even after a concurrent edit', :aggregate_failures do
        concurrent_edit

        put api(url, user), params: { description: 'new description' }

        expect(response).to have_gitlab_http_status(:ok)
        expect(entity.reload.description).to eq('new description')
      end

      it 'updates the issuable when lock_version matches', :aggregate_failures do
        put api(url, user), params: { description: 'new description', lock_version: read_lock_version }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['lock_version']).to eq(read_lock_version + 1)
        expect(entity.reload.description).to eq('new description')
      end

      it 'returns 409 and keeps the concurrent edit when lock_version is stale', :aggregate_failures do
        stale_lock_version = read_lock_version
        concurrent_edit

        put api(url, user), params: { description: 'new description', lock_version: stale_lock_version }

        expect(response).to have_gitlab_http_status(:conflict)
        expect(entity.reload.description).to eq('concurrent edit')
      end

      it 'applies a labels-only update without rolling back lock_version when it is stale', :aggregate_failures do
        stale_lock_version = read_lock_version
        concurrent_edit
        current_lock_version = entity.reload.lock_version

        put api(url, user), params: { labels: 'label1', lock_version: stale_lock_version }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['labels']).to contain_exactly('label1')
        expect(entity.reload.lock_version).to eq(current_lock_version)
      end

      it 'returns 409 when closing and changing the description with a stale lock_version', :aggregate_failures do
        stale_lock_version = read_lock_version
        concurrent_edit

        put api(url, user),
          params: { state_event: 'close', description: 'new description', lock_version: stale_lock_version }

        expect(response).to have_gitlab_http_status(:conflict)
        expect(entity.reload.description).to eq('concurrent edit')
      end

      it 'returns 400 when lock_version is the only parameter' do
        put api(url, user), params: { lock_version: read_lock_version }

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      it 'returns 400 when lock_version is out of range for the column' do
        put api(url, user), params: { description: 'new description', lock_version: Gitlab::Database::MAX_INT_VALUE + 1 }

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      it 'returns 400 when lock_version is null', :aggregate_failures do
        put api(url, user), params: { description: 'new description', lock_version: nil }.to_json,
          headers: { 'Content-Type' => 'application/json' }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(entity.reload.description).not_to eq('new description')
      end
    end
  end
end
