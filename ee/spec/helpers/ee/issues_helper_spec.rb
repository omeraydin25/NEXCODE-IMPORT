# frozen_string_literal: true

require "spec_helper"

RSpec.describe EE::IssuesHelper, feature_category: :team_planning do
  let(:issue) { build_stubbed(:issue) }

  describe '#show_timeline_view_toggle?' do
    subject { helper.show_timeline_view_toggle?(issue) }

    it { is_expected.to be_falsy }

    context 'when issue is an incident' do
      let(:issue) { build_stubbed(:incident) }

      it { is_expected.to be_falsy }

      context 'with license' do
        before do
          stub_licensed_features(incident_timeline_view: true)
        end

        it { is_expected.to be_truthy }

        context 'when issue is created at the group level' do
          let(:issue) { build_stubbed(:issue, :incident, :group_level) }

          it { is_expected.to be_truthy }
        end

        context 'when issue is created at the user namespace level' do
          let(:issue) { build_stubbed(:issue, :incident, :user_namespace_level) }

          it { is_expected.to be_truthy }
        end
      end
    end
  end

  describe '#dashboard_issues_list_data' do
    let(:current_user) { double.as_null_object }

    before do
      allow(helper).to receive_messages(current_user: current_user, image_path: '#', url_for: '#')
    end

    context 'when features are enabled' do
      before do
        stub_licensed_features(
          blocked_issues: true,
          issuable_health_status: true,
          issue_weights: true,
          okrs: true,
          quality_management: true,
          scoped_labels: true
        )
      end

      it 'returns data with licensed features enabled' do
        expected = {
          has_blocked_issues_feature: 'true',
          has_issuable_health_status_feature: 'true',
          has_issue_weights_feature: 'true',
          has_scoped_labels_feature: 'true'
        }

        expect(helper.dashboard_issues_list_data(current_user)).to include(expected)
      end

      it 'does not include duo_remote_flows_availability for dashboard' do
        result = helper.dashboard_issues_list_data(current_user)

        expect(result).not_to include(:duo_remote_flows_availability)
      end
    end

    context 'when features are disabled' do
      before do
        stub_licensed_features(
          blocked_issues: false,
          issuable_health_status: false,
          issue_weights: false,
          okrs: false,
          quality_management: false,
          scoped_labels: false
        )
      end

      it 'returns data with licensed features disabled' do
        expected = {
          has_blocked_issues_feature: 'false',
          has_issuable_health_status_feature: 'false',
          has_issue_weights_feature: 'false',
          has_scoped_labels_feature: 'false'
        }

        expect(helper.dashboard_issues_list_data(current_user)).to include(expected)
      end
    end
  end
end
