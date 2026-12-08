# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::ExclusiveResolutionService, :clean_gitlab_redis_shared_state,
  feature_category: :static_application_security_testing do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:vulnerability) { create(:vulnerability, project: project) }
  let_it_be(:finding) { create(:vulnerabilities_finding, project: project, vulnerability: vulnerability) }

  let(:lease_key) { "vulnerabilities:resolution_start:#{vulnerability.id}" }

  subject(:service) { described_class.new(finding, current_user: user) }

  def start_resolution
    started = false
    response = service.execute { started = true }

    [response, started]
  end

  context 'when no resolution is in progress' do
    it 'yields under the lease and returns nil', :aggregate_failures do
      leased = nil
      response = service.execute { leased = Gitlab::ExclusiveLease.new(lease_key, timeout: 1).exists? }

      expect(response).to be_nil
      expect(leased).to be(true)
      expect(Gitlab::ExclusiveLease.new(lease_key, timeout: 1).exists?).to be(false)
    end
  end

  context 'when a resolution session is running' do
    let_it_be(:workflow) { create(:duo_workflows_workflow, :running, project: project, user: user) }

    before_all do
      create(:vulnerability_triggered_workflow, :resolve_sast_vulnerability,
        vulnerability_occurrence: finding, workflow: workflow)
    end

    it 'refuses the start with the session URL', :aggregate_failures do
      stub_ability(user, workflow, read_duo_workflow: true)

      response, started = start_resolution

      expect(started).to be(false)
      expect(response).to be_error
      expect(response.reason).to eq(:resolution_in_progress)
      expect(response.message).to eq(
        'A session that resolves this vulnerability is already running. ' \
          "Wait for it to finish before you start another resolution. Session: #{workflow.web_url}"
      )
    end

    it 'leaves out the session URL for a user who cannot read the session' do
      stub_ability(user, workflow, read_duo_workflow: false)

      response, = start_resolution

      expect(response.message).not_to include(workflow.web_url)
    end

    it 'logs why it refused the start' do
      expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
        'message' => 'Vulnerability resolution not started: a resolution is in progress',
        'vulnerability_id' => vulnerability.id,
        'live_workflow_id' => workflow.id
      ))

      start_resolution
    end
  end

  context 'when the vulnerability has an open merge request from a resolution' do
    let_it_be(:merge_request) { create(:merge_request, :opened, source_project: project) }

    before_all do
      create(:vulnerabilities_merge_request_link, vulnerability: vulnerability, merge_request: merge_request,
        created_by_ai_workflow: true)
    end

    it 'refuses the start with the merge request URL', :aggregate_failures do
      response, started = start_resolution

      expect(started).to be(false)
      expect(response.reason).to eq(:resolution_merge_request_open)
      expect(response.message).to eq(
        'This vulnerability already has an open merge request from a resolution. ' \
          'Review or close it before you start another resolution. ' \
          "Merge request: #{Gitlab::UrlBuilder.build(merge_request)}"
      )
    end

    context 'when the user cannot read the merge request' do
      let_it_be(:user) { create(:user) }

      it 'leaves out the merge request URL' do
        response, = start_resolution

        expect(response.message).to eq(
          'This vulnerability already has an open merge request from a resolution. ' \
            'Review or close it before you start another resolution.'
        )
      end
    end
  end

  context 'when another request holds the lease' do
    it 'refuses the start without yielding', :aggregate_failures do
      Gitlab::ExclusiveLease.new(lease_key, timeout: 1.minute).try_obtain

      response, started = start_resolution

      expect(started).to be(false)
      expect(response.reason).to eq(:resolution_in_progress)
      expect(response.message).to start_with('Another request is starting a resolution of this vulnerability.')
    end
  end

  context 'when prevent_duplicate_sast_vulnerability_resolutions is disabled' do
    before do
      stub_feature_flags(prevent_duplicate_sast_vulnerability_resolutions: false)
    end

    it 'yields without checking for a resolution in progress', :aggregate_failures do
      expect(Vulnerabilities::ResolutionInProgress).not_to receive(:new)

      response, started = start_resolution

      expect(response).to be_nil
      expect(started).to be(true)
    end
  end
end
