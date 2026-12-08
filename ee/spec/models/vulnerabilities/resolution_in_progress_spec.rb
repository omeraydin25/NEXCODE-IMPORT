# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::ResolutionInProgress, feature_category: :static_application_security_testing do
  let_it_be(:project) { create(:project) }
  let_it_be(:vulnerability) { create(:vulnerability, project: project) }
  let_it_be(:finding) { create(:vulnerabilities_finding, project: project, vulnerability: vulnerability) }

  subject(:resolution) { described_class.new(finding) }

  def create_resolution_session(*traits, workflow_name: :resolve_sast_vulnerability)
    workflow = create(:duo_workflows_workflow, *traits, project: project)
    create(:vulnerability_triggered_workflow, vulnerability_occurrence: finding,
      workflow: workflow, workflow_name: workflow_name)

    workflow
  end

  def link_merge_request(*traits, created_by_ai_workflow: true)
    merge_request = create(:merge_request, :unique_branches, *traits, source_project: project)
    create(:vulnerabilities_merge_request_link, vulnerability: vulnerability, merge_request: merge_request,
      created_by_ai_workflow: created_by_ai_workflow)

    merge_request
  end

  context 'without a resolution' do
    it 'finds nothing' do
      expect(resolution.workflow).to be_nil
      expect(resolution.merge_request).to be_nil
      expect(resolution.exists?).to be(false)
    end
  end

  describe '#workflow' do
    it 'returns the latest live resolution session', :aggregate_failures do
      create_resolution_session(:created)
      latest = create_resolution_session(:running)

      expect(resolution.workflow).to eq(latest)
      expect(resolution.exists?).to be(true)
    end

    where(status: %i[finished failed stopped input_required idle])

    with_them do
      it 'ignores a session that is not created or running' do
        create_resolution_session(status)

        expect(resolution.workflow).to be_nil
      end
    end

    it 'finds a live session behind a newer finished one' do
      live = create_resolution_session(:running)
      create_resolution_session(:failed)

      expect(resolution.workflow).to eq(live)
    end

    it 'only looks at the most recent resolution sessions' do
      stub_const("#{described_class}::RECENT_RUNS_LIMIT", 2)
      create_resolution_session(:running)
      described_class::RECENT_RUNS_LIMIT.times { create_resolution_session(:finished) }

      expect(resolution.workflow).to be_nil
    end

    it 'ignores sessions of other vulnerability workflows' do
      create_resolution_session(:running, workflow_name: :sast_fp_detection)

      expect(resolution.workflow).to be_nil
    end

    it 'reads the session links from the primary' do
      session = instance_double(::Gitlab::Database::LoadBalancing::Session)
      allow(::Gitlab::Database::LoadBalancing::SessionMap).to receive(:current).and_call_original
      expect(::Gitlab::Database::LoadBalancing::SessionMap).to receive(:current)
        .with(::Vulnerabilities::TriggeredWorkflow.load_balancer).and_return(session)
      expect(session).to receive(:use_primary).and_yield

      resolution.workflow
    end
  end

  describe '#merge_request' do
    it 'returns the latest open merge request a resolution opened', :aggregate_failures do
      link_merge_request(:opened)
      latest = link_merge_request(:opened)

      expect(resolution.merge_request).to eq(latest)
      expect(resolution.exists?).to be(true)
    end

    where(state: %i[closed merged])

    with_them do
      it 'ignores a merge request that is not open' do
        link_merge_request(state)

        expect(resolution.merge_request).to be_nil
      end
    end

    it 'ignores a merge request that a person linked' do
      link_merge_request(:opened, created_by_ai_workflow: false)

      expect(resolution.merge_request).to be_nil
    end

    it 'reads the merge request links and merge requests from the primary', :aggregate_failures do
      merge_request = link_merge_request(:opened)
      primary_reads = []
      allow(::Gitlab::Database::LoadBalancing::SessionMap).to receive(:current)
        .and_wrap_original do |current, load_balancer|
          current.call(load_balancer).tap do |session|
            allow(session).to receive(:use_primary).and_wrap_original do |use_primary, &block|
              primary_reads << load_balancer
              use_primary.call(&block)
            end
          end
        end

      expect(resolution.merge_request).to eq(merge_request)
      expect(primary_reads).to eq(
        [::Vulnerabilities::MergeRequestLink.load_balancer, ::MergeRequest.load_balancer]
      )
    end
  end
end
