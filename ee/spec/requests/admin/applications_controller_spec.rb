# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::ApplicationsController, :enable_admin_mode, feature_category: :system_access do
  let_it_be(:admin) { create(:admin) }
  let_it_be(:application) { create(:oauth_application, owner_id: nil, owner_type: nil) }

  before do
    sign_in(admin)
  end

  describe 'GET /admin/applications' do
    subject(:get_index) { get admin_applications_path }

    it 'returns ok' do
      get_index

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'shows the total count without a paginator', :aggregate_failures do
      get_index

      expect(response.body).to have_css('[data-testid="crud-count"]', exact_text: '1')
      expect(response.body).to have_no_css('.gl-pagination')
    end

    context 'when more than 20 applications' do
      before do
        # rubocop:disable FactoryBot/ExcessiveCreateList -- paginator shows if > 20 applications
        create_list(:oauth_application, 20, owner_id: nil, owner_type: nil)
        # rubocop:enable FactoryBot/ExcessiveCreateList
      end

      it 'has paginator', :aggregate_failures do
        get_index

        expect(response.body).to have_css('[data-testid="crud-count"]', exact_text: '21')
        expect(response.body).to have_css('.gl-pagination a[rel="next"]:not([aria-disabled])')
      end
    end
  end

  describe 'POST /admin/applications' do
    it 'creates the application' do
      stub_licensed_features(extended_audit_events: true)

      create_params = attributes_for(:application, trusted: true).merge(scopes: ["read_user"])

      expect do
        post admin_applications_path, params: { authn_oauth_application: create_params }
      end.to change { AuditEventReader.count }.by(1)
    end
  end
end
