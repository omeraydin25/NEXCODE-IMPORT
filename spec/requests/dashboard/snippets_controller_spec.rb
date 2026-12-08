# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Dashboard::SnippetsController, :with_current_organization, feature_category: :source_code_management do
  let_it_be(:user) { create(:user, :with_namespace, organization: current_organization) }

  before do
    sign_in(user)
  end

  describe 'GET /dashboard/snippets' do
    context 'with pagination' do
      let(:last_page) { Snippet.page.total_pages }

      before do
        create(:personal_snippet, :public, author: user)
      end

      it 'renders a page number that is not out of range' do
        get dashboard_snippets_path(page: last_page)

        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'redirects to last_page if page number is larger than number of pages' do
        get dashboard_snippets_path(page: last_page + 1)

        expect(response).to redirect_to(dashboard_snippets_path(page: last_page))
      end

      it 'does not redirect to external sites when provided a host field' do
        get dashboard_snippets_path(page: last_page + 1), params: { host: 'external.example.org' }

        expect(response).to redirect_to(dashboard_snippets_path(page: last_page))
      end
    end

    it 'fetches snippet counts via the snippet count service' do
      service = instance_double(Snippets::CountService, execute: {})
      expect(Snippets::CountService)
        .to receive(:new).with(user, organization_id: current_organization.id, author: user)
        .and_return(service)

      get dashboard_snippets_path
    end

    context 'with sort order' do
      before do
        allow(Snippets::CountService)
          .to receive(:new).and_return(instance_double(Snippets::CountService, execute: {}))
      end

      it 'calls SnippetsFinder with updated_at sort option when no sort param is provided' do
        expect(SnippetsFinder).to receive(:new)
          .with(user, hash_including(sort: 'updated_desc'))
          .and_call_original

        get dashboard_snippets_path
      end

      it 'calls SnippetsFinder with the given sort param' do
        expect(SnippetsFinder).to receive(:new)
          .with(user, hash_including(sort: 'created_desc'))
          .and_call_original

        get dashboard_snippets_path(sort: 'created_desc')
      end
    end

    it 'avoids N+1 database queries' do
      # Warming call to load everything non snippet related
      get dashboard_snippets_path

      project = create(:project, namespace: user.namespace)
      create(:project_snippet, project: project, author: user)

      control = ActiveRecord::QueryRecorder.new { get dashboard_snippets_path }

      project = create(:project, namespace: user.namespace)
      create(:project_snippet, project: project, author: user)

      expect { get dashboard_snippets_path }.not_to exceed_query_limit(control)
    end
  end
end
