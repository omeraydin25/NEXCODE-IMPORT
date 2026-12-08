# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FoundationalFlowMessages, feature_category: :duo_agent_platform do
  describe '.usage_billing_forbidden_error' do
    subject(:message) { described_class.usage_billing_forbidden_error }

    it 'includes guidance to contact an administrator' do
      expect(message).to include('contact your administrator')
    end

    it 'mentions usage billing' do
      expect(message).to include('Usage billing is not available')
    end
  end

  describe '.usage_quota_exceeded_error' do
    it 'names the flow and says it did not run for lack of GitLab Credits' do
      expect(described_class.usage_quota_exceeded_error(flow_name: 'Duo Security Review')).to eq(
        ':warning: Duo Security Review did not run because no GitLab Credits remain for this billing period. ' \
          'To continue using this flow, contact your administrator.'
      )
    end
  end

  describe '.concurrent_scan_limit_error' do
    it 'names the flow and says it did not run because of the scan limit' do
      expect(described_class.concurrent_scan_limit_error(flow_name: 'Business Logic Security Scan')).to eq(
        ':warning: Business Logic Security Scan did not run because this group already has the maximum ' \
          'number of scans running. Retry the job when one of them finishes.'
      )
    end
  end

  describe '.namespace_missing_error' do
    let(:user) { build_stubbed(:user, name: 'User Name') }

    subject(:message) { described_class.namespace_missing_error(user) }

    it 'includes actionable guidance about setting a default namespace' do
      expect(message).to include(user.to_reference)
      expect(message).to include('default GitLab Duo namespace')
      expect(message).to include('preferences')
    end

    it 'includes a link to the documentation' do
      expect(message).to include('set-a-default-gitlab-duo-namespace')
    end
  end

  describe '.could_not_prepare_session_error' do
    subject(:message) { described_class.could_not_prepare_session_error }

    it 'tells the user to retry, then to contact an administrator' do
      expect(message).to include('Try again later')
      expect(message).to include('contact your administrator')
    end
  end

  describe '.repository_empty_error' do
    it 'says the repository is empty' do
      expect(described_class.repository_empty_error).to eq('Repository is empty')
    end
  end

  describe '.whole_repo_scan_notice' do
    it 'names the flow, the file count and the limit' do
      expect(described_class.whole_repo_scan_notice(
        flow_name: 'Duo Business Logic Security Scan', changed_files: 612, limit: 400
      )).to eq(':information_source: Duo Business Logic Security Scan is scanning this merge request as a whole ' \
        "repository because it changes 612 files (limit 400). The scan is billed at the whole-repository rate.")
    end
  end

  describe '.whole_repo_scan_notice_diff_unreadable' do
    it 'names the flow and says the diff could not be read' do
      expect(described_class.whole_repo_scan_notice_diff_unreadable(flow_name: 'Duo Business Logic Security Scan'))
        .to eq(':information_source: Duo Business Logic Security Scan is scanning this merge request as a whole ' \
          "repository because its diff could not be read. The scan is billed at the whole-repository rate.")
    end
  end

  describe '.whole_repo_scan_notice_changed_files_unusable' do
    it 'names the flow and says the changed files could not be used' do
      expect(described_class.whole_repo_scan_notice_changed_files_unusable(
        flow_name: 'Duo Business Logic Security Scan'
      )).to eq(':information_source: Duo Business Logic Security Scan is scanning this merge request as a whole ' \
        "repository because its changed files could not be used to limit the scan. The scan is billed at " \
        "the whole-repository rate.")
    end
  end

  describe '.failure_cause_no_activity' do
    it 'takes the minutes from the stuck session cleanup timeout' do
      stub_const('Ai::DuoWorkflows::CleanStuckWorkflowsService::EXPIRATION_IN_MINUTES', 45)

      expect(described_class.failure_cause_no_activity).to eq('The session timed out after 45 minutes with no activity')
    end
  end

  describe 'failure causes' do
    it 'are in sentence case with no trailing period', :aggregate_failures do
      causes = ::Ai::DuoWorkflows::Workflow::FAILURE_MAPPING.values.filter_map { |mapping| mapping[:cause] }

      causes.each do |cause|
        message = described_class.public_send(cause)

        expect(message).not_to end_with('.')
        expect(message[0]).to eq(message[0].upcase)
      end
    end
  end
end
