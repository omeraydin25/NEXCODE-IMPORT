# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Security::MergeCommitReportsController, feature_category: :compliance_management do
  let_it_be(:user) { create(:user, name: 'John Cena') }
  let_it_be(:group) { create(:group, name: 'Kombucha lovers') }

  before do
    sign_in(user)
  end

  describe 'GET /groups/:group_id/-/security/merge_commit_reports(.:format)' do
    subject(:request_export) { get group_security_merge_commit_reports_path(group, format: :csv) }

    shared_examples 'returns not found' do
      it 'renders not found' do
        request_export

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when feature is enabled' do
      context 'when user has access to dashboard' do
        let(:export_csv_service) do
          instance_spy(Groups::ComplianceReportCsvService)
        end

        let(:email_notice_message) { 'After the report is generated, an email will be sent with the report attached.' }

        before_all do
          group.add_owner(user)
        end

        before do
          stub_licensed_features(group_level_compliance_dashboard: true)
          allow(Groups::ComplianceReportCsvService).to receive(:new).and_return(export_csv_service)
        end

        it 'tells the service to enqueue a job' do
          request_export

          expect(response).to have_gitlab_http_status(:redirect)
          expect(export_csv_service).to have_received(:enqueue_worker).once

          follow_redirect!

          expect(response.body).to include(email_notice_message)
        end
      end

      context 'when user does not have access to dashboard' do
        it_behaves_like 'returns not found'
      end
    end

    context 'when feature is not enabled' do
      it_behaves_like 'returns not found'
    end
  end
end
