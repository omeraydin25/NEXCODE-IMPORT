# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::FindOrCreateFromSecurityFindingService, '#execute',
  feature_category: :vulnerability_management do
  before do
    stub_licensed_features(security_dashboard: true)
  end

  let(:security_finding_uuid) { security_findings.first.uuid }

  let_it_be_with_reload(:project) { create(:project) }
  let_it_be_with_reload(:user) { create(:user, developer_of: project) }
  let_it_be_with_reload(:pipeline) { create(:ci_pipeline) }
  let_it_be_with_reload(:build) { create(:ci_build, :success, name: 'dast', pipeline: pipeline) }
  let_it_be_with_reload(:artifact) { create(:ee_ci_job_artifact, :dast, job: build) }
  let_it_be_with_reload(:report) { create(:ci_reports_security_report, pipeline: pipeline, type: :dast) }
  let_it_be_with_reload(:scan) { create(:security_scan, :latest_successful, scan_type: :dast, build: artifact.job) }
  let_it_be(:security_findings) { insert_security_findings }
  let_it_be(:state) { 'dismissed' }
  let(:params) { { security_finding_uuid: security_finding_uuid } }
  let(:service) do
    described_class.new(
      project: project,
      current_user: user,
      params: params,
      state: state,
      present_on_default_branch: present_on_default_branch,
      defer_existing_state_update: defer_existing_state_update
    )
  end

  let(:present_on_default_branch) { false }
  let(:defer_existing_state_update) { false }

  subject { service.execute }

  shared_examples 'vulnerability state management' do
    context 'when there is an existing vulnerability for the security finding' do
      let_it_be(:security_finding) { create(:security_finding) }

      context 'when vulnerability is present on default branch' do
        let(:present_on_default_branch) { true }
        let!(:vulnerability) do
          create(
            :vulnerability,
            project: project,
            findings: [create(:vulnerabilities_finding, uuid: security_finding_uuid)],
            present_on_default_branch: true
          )
        end

        it 'does not create a new Vulnerability' do
          expect { subject }.not_to change { Vulnerability.count }
        end

        it 'returns the existing Vulnerability' do
          expect(subject).to be_success
          expect(subject.payload[:vulnerability].id).to eq(vulnerability.id)
          expect(subject.payload[:created]).to be(false)
        end

        it 'does not modify the present_on_default_branch value on the existing vulnerability' do
          expect { subject }.not_to change { vulnerability.reload.present_on_default_branch }
        end

        context 'when the vulnerability state is different from the requested one' do
          it 'updates the state' do
            expect do
              subject

              vulnerability.reload
            end.to change { vulnerability.state }.from("detected").to("dismissed")
               .and change { vulnerability.dismissed_by }.from(nil).to(user)
               .and change { vulnerability.dismissed_at }.from(nil)
          end

          context 'when comment and dismissal_reason is not given' do
            it 'creates a state transition entry', :aggregate_failures do
              expect { subject }.to change { Vulnerabilities::StateTransition.count }.from(0).to(1)
              state_transition = Vulnerabilities::StateTransition.last
              expect(state_transition.from_state).to eq("detected")
              expect(state_transition.to_state).to eq("dismissed")
              expect(state_transition.comment).to be_nil
              expect(state_transition.dismissal_reason).to be_nil
              expect(state_transition.author).to eq(user)
              expect(state_transition.vulnerability_occurrence_id).to eq(vulnerability.finding.id)
            end

            context 'when the vulnerability has no associated finding' do
              before do
                allow_any_instance_of(Vulnerability).to receive(:finding).and_return(nil) # rubocop:disable RSpec/AnyInstanceOf -- needed to stub instance fetched from DB
              end

              it 'creates a state transition entry with nil vulnerability_occurrence_id' do
                expect { subject }.to change { Vulnerabilities::StateTransition.count }.from(0).to(1)
                state_transition = Vulnerabilities::StateTransition.last
                expect(state_transition.vulnerability_occurrence_id).to be_nil
              end
            end
          end

          context 'when comment and dismissal_reason is given', :aggregate_failures do
            let(:comment) { "Dismissal comment" }
            let(:dismissal_reason) { 'false_positive' }

            before do
              params.merge!({ comment: comment, dismissal_reason: dismissal_reason })
            end

            it 'creates a state transition entry with comment and dismissal_reason', :aggregate_failures do
              expect { subject }.to change { Vulnerabilities::StateTransition.count }.from(0).to(1)

              state_transition = Vulnerabilities::StateTransition.last
              expect(state_transition.comment).to eq(comment)
              expect(state_transition.dismissal_reason).to eq(dismissal_reason)
            end

            it 'updates the associated vulnerability_reads dismissal_reason to match the entry', :aggregate_failures do
              expect { subject }.to change { Vulnerabilities::StateTransition.count }.from(0).to(1)

              state_transition = Vulnerabilities::StateTransition.last
              vulnerability_read = vulnerability.vulnerability_read
              expect(vulnerability_read.dismissal_reason).to eq(state_transition.dismissal_reason)
            end
          end

          it 'creates a note' do
            expect { subject }.to change { Note.count }.from(0).to(1)

            note = Note.last

            expect(note.noteable).to eq(project.vulnerabilities.last)
            expect(note.author).to eq(user)
          end

          context 'when defer_existing_state_update is true' do
            let(:defer_existing_state_update) { true }

            it 'does not change the vulnerability' do
              expect { subject }
                .to not_change { vulnerability.reload.state }
                .and not_change { Vulnerabilities::StateTransition.count }
                .and not_change { Note.count }
            end

            it 'updates the state when update_existing_state is called', :aggregate_failures do
              found_vulnerability = subject.payload[:vulnerability]

              expect { service.update_existing_state(found_vulnerability) }
                .to change { vulnerability.reload.state }.from('detected').to('dismissed')
                .and change { Vulnerabilities::StateTransition.count }.by(1)
                .and change { Note.count }.by(1)
            end
          end
        end

        context 'when the vulnerability state is same with the requested one' do
          before do
            vulnerability.state = 'dismissed'
            vulnerability.save!
          end

          it 'does not update the state' do
            expect { subject }.not_to change { vulnerability.reload.state }
          end

          it 'does not create a state transition entry' do
            expect { subject }.not_to change { Vulnerabilities::StateTransition.count }
          end

          context 'when vulnerability state is dismissed' do
            let!(:state_transition) do
              create(:vulnerability_state_transition,
                :from_detected,
                :to_dismissed,
                vulnerability: vulnerability,
                comment: nil,
                dismissal_reason: 'used_in_tests')
            end

            let!(:vulnerability_read) do
              vulnerability.vulnerability_read
            end

            let(:comment) { "Dismissal comment" }
            let(:dismissal_reason) { 'false_positive' }
            let(:desired_params) { { comment: comment, dismissal_reason: dismissal_reason } }

            before do
              params.merge!(desired_params)
            end

            it 'updates the existing state transition and vulnerability read with comment and dismissal_reason' do
              expect do
                subject
                state_transition.reload
                vulnerability_read.reload
              end.to change { state_transition.comment }.from(nil).to(comment)
                .and change { state_transition.dismissal_reason }.from('used_in_tests').to(dismissal_reason)
                .and change { vulnerability_read.dismissal_reason }.from(nil).to(dismissal_reason)
            end

            context 'when defer_existing_state_update is true' do
              let(:defer_existing_state_update) { true }

              it 'updates the state transition only when update_existing_state is called', :aggregate_failures do
                found_vulnerability = subject.payload[:vulnerability]

                expect(state_transition.reload.comment).to be_nil

                expect { service.update_existing_state(found_vulnerability) }
                  .to change { state_transition.reload.comment }.from(nil).to(comment)
              end
            end
          end

          context 'when vulnerability state is dismissed with just a comment' do
            let!(:state_transition) do
              create(:vulnerability_state_transition,
                :from_detected,
                :to_dismissed,
                vulnerability: vulnerability,
                comment: nil,
                dismissal_reason: 'acceptable_risk')
            end

            let(:comment) { "Dismissal comment" }
            let(:desired_params) { { comment: comment } }

            before do
              params.merge!(desired_params)
            end

            it 'updates the existing state transition with comment' do
              expect do
                subject
                state_transition.reload
              end.to change { state_transition.comment }.from(nil).to(comment)
              .and not_change { state_transition.dismissal_reason }.from('acceptable_risk')
            end
          end
        end
      end

      context 'when vulnerability is not present on default branch' do
        let!(:vulnerability) do
          create(
            :vulnerability,
            project: project,
            findings: [create(:vulnerabilities_finding, uuid: security_finding_uuid)],
            present_on_default_branch: false,
            state: :dismissed
          )
        end

        context 'when vulnerability state is dismissed' do
          let!(:state_transition) do
            create(:vulnerability_state_transition,
              :from_detected,
              :to_dismissed,
              vulnerability: vulnerability,
              comment: nil,
              dismissal_reason: 'used_in_tests')
          end

          let(:comment) { "Dismissal comment" }
          let(:dismissal_reason) { 'false_positive' }
          let(:desired_params) { { comment: comment, dismissal_reason: dismissal_reason } }

          before do
            params.merge!(desired_params)
          end

          it 'updates the existing state transition without vulnerability read update' do
            expect do
              subject
              state_transition.reload
            end.to change { state_transition.comment }.from(nil).to(comment)
              .and change { state_transition.dismissal_reason }.from('used_in_tests').to(dismissal_reason)
          end
        end
      end
    end

    context 'when there is no vulnerability for the security finding' do
      let_it_be(:security_finding) { security_findings.last }
      let_it_be(:security_finding_uuid) { security_finding.uuid }

      it 'creates a new Vulnerability', :aggregate_failures do
        expect { subject }.to change { Vulnerability.count }.by(1)
        expect(subject.payload[:created]).to be(true)
      end

      it 'returns a vulnerability with exepected attributes' do
        vulnerability = subject.payload[:vulnerability]

        expect(subject).to be_success
        expect(vulnerability.state).to eq("dismissed")
        expect(vulnerability.present_on_default_branch).to eq(present_on_default_branch)
        expect(vulnerability.solution).to eq(security_finding.solution)
      end
    end
  end

  context 'when turn_off_vulnerability_read_create_db_trigger_function feature flag is enabled' do
    before do
      stub_feature_flags(turn_off_vulnerability_read_create_db_trigger_function: true)
    end

    it_behaves_like 'vulnerability state management'
  end

  context 'when turn_off_vulnerability_read_create_db_trigger_function feature flag is disabled' do
    before do
      stub_feature_flags(turn_off_vulnerability_read_create_db_trigger_function: false)
    end

    it_behaves_like 'vulnerability state management'
  end

  context 'when there is a error during the vulnerability_finding creation' do
    let_it_be(:security_finding_uuid) { 'invalid-security-finding-uuid' }

    it 'returns an error' do
      expect(subject).to be_error
      expect(subject[:message]).to eq('Security Finding not found')
    end
  end

  context 'when security dashboard feature is disabled' do
    before do
      stub_licensed_features(security_dashboard: false)
    end

    it 'raises an "access denied" error' do
      expect { subject }.to raise_error(Gitlab::Access::AccessDeniedError)
    end
  end

  describe 'mirroring the finding into the merge request target branch' do
    let_it_be_with_reload(:project) { create(:project, :repository) }
    let_it_be_with_reload(:user) { create(:user, developer_of: project) }
    let_it_be_with_reload(:merge_request) do
      create(:merge_request, source_project: project, target_project: project,
        source_branch: 'feature-branch', target_branch: project.default_branch)
    end

    let_it_be_with_reload(:pipeline) do
      create(:ci_pipeline, :success, project: project, ref: 'feature-branch', merge_request: merge_request)
    end

    let_it_be_with_reload(:build) { create(:ci_build, :success, name: 'dast', pipeline: pipeline) }
    let_it_be_with_reload(:artifact) { create(:ee_ci_job_artifact, :dast, job: build) }
    let_it_be_with_reload(:report) { create(:ci_reports_security_report, pipeline: pipeline, type: :dast) }
    let_it_be_with_reload(:scan) { create(:security_scan, :latest_successful, scan_type: :dast, build: artifact.job) }
    let_it_be_with_reload(:security_findings) { insert_security_findings }

    let(:security_finding_uuid) { security_findings.first.uuid }
    let(:report_finding) { report.findings.find { |finding| finding.uuid == security_finding_uuid } }

    # A v2 default context is what every new project gets, with or without VAC.
    let!(:target_context) do
      create(:security_project_tracked_context, :tracked, :default,
        project: project, context_name: project.default_branch,
        uuid_version: Security::ProjectTrackedContext::CONTEXT_AWARE_UUID_VERSION)
    end

    let(:target_context_uuid) do
      Security::VulnerabilityUUID.generate(
        report_type: report_finding.report_type,
        primary_identifier_fingerprint: report_finding.primary_identifier_fingerprint,
        location_fingerprint: report_finding.location_fingerprint,
        project_id: project.id,
        tracked_context: target_context
      )
    end

    where(vac_enabled: [true, false])

    with_them do
      before do
        stub_feature_flags(vulnerabilities_across_contexts: vac_enabled)
      end

      it 'links the mirrored finding to the dismissed vulnerability' do
        expect(subject).to be_success

        vulnerability = subject.payload[:vulnerability]

        expect(vulnerability).to be_dismissed
        expect(vulnerability.present_on_default_branch).to be(false)
        # This is the lookup `IngestFindings` performs on the target branch: it upserts on
        # `uuid` and reads `vulnerability_id` off the row it conflicts with.
        expect(Vulnerabilities::Finding.by_uuid(target_context_uuid).pick(:vulnerability_id))
          .to eq(vulnerability.id)
      end

      it 'lets target branch ingestion promote the dismissal rather than duplicate it' do
        vulnerability = subject.payload[:vulnerability]
        mirrored_finding = Vulnerabilities::Finding.by_uuid(target_context_uuid).first

        target_pipeline = create(:ci_pipeline, project: project, ref: project.default_branch, user: user)
        # Stands in for the state `IngestFindings` leaves behind after matching on UUID.
        finding_map = create(:finding_map, pipeline: target_pipeline, tracked_context: target_context,
          finding: mirrored_finding, vulnerability: vulnerability)

        expect { Security::Ingestion::Tasks::IngestVulnerabilities.new(target_pipeline, [finding_map]).execute }
          .to change { vulnerability.reload.present_on_default_branch }.from(false).to(true)
          .and change { vulnerability.reload.finding_id }.to(mirrored_finding.id)
          .and not_change { Vulnerability.count }

        expect(vulnerability).to be_dismissed
      end
    end
  end

  def insert_security_findings
    dast_content = File.read(artifact.file.path)
    Gitlab::Ci::Parsers::Security::Dast.parse!(dast_content, report)
    report.merge!(report)

    report.findings.map do |finding|
      create(
        :security_finding,
        :with_finding_data,
        solution: finding.solution,
        severity: finding.severity,
        uuid: finding.uuid,
        context_unaware_uuid: finding.context_unaware_uuid,
        scan: scan
      )
    end
  end
end
