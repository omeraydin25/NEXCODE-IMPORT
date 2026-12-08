# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequestWidgetEntity, feature_category: :code_review_workflow do
  include ProjectForksHelper

  let_it_be_with_reload(:project) { create :project, :repository }
  let_it_be_with_reload(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:developer_user) { create(:user, developer_of: project) }

  let(:user) { developer_user }
  let(:request) { double('request', current_user: user) }

  before do
    stub_config_setting(relative_url_root: '/gitlab')
  end

  subject(:entity_json) do
    described_class.new(
      merge_request,
      current_user: user,
      request: request
    ).as_json
  end

  def stub_merge_request_pipelines(base: pipeline, head: nil)
    allow(merge_request).to receive_messages(
      base_pipeline: base,
      head_pipeline: head || base
    )
  end

  def create_all_artifacts
    artifacts = %i[codequality performance browser_performance load_performance]

    artifacts.each do |artifact_type|
      create(:ee_ci_build, artifact_type, :success, pipeline: pipeline, project: pipeline.project)
    end

    pipeline.reload
  end

  it 'avoids N+1 queries', :request_store do
    allow(pipeline).to receive(:available_licensed_report_type?).and_return(true)

    stub_merge_request_pipelines
    create_all_artifacts

    serializer = MergeRequestSerializer.new(current_user: user, project: project)

    create_all_artifacts
    RequestStore.clear!

    control = ActiveRecord::QueryRecorder.new { serializer.represent(merge_request) }

    create_all_artifacts
    RequestStore.clear!

    expect { serializer.represent(merge_request) }.not_to exceed_query_limit(control)
  end

  describe 'test report artifacts', :request_store do
    using RSpec::Parameterized::TableSyntax

    where(:json_entry, :artifact_type, :exposures) do
      :browser_performance | :browser_performance | [:degradation_threshold, :head_path, :base_path]
      :browser_performance | :performance         | [:degradation_threshold, :head_path, :base_path]
      :load_performance    | :load_performance    | [:head_path, :base_path]
    end

    with_them do
      before do
        stub_merge_request_pipelines
      end

      context 'when feature is available' do
        before do
          allow(pipeline).to receive(:available_licensed_report_type?).and_return(true)
        end

        context "with new report artifacts" do
          before do
            create(:ee_ci_build, artifact_type, pipeline: pipeline)
          end

          it "has data entry" do
            expect(entity_json).to include(json_entry)
            exposures.each do |exposure|
              expect(entity_json[json_entry]).to include(exposure)
            end
          end
        end

        context "without artifacts" do
          it "does not have data entry" do
            expect(entity_json).not_to include(json_entry)
          end
        end
      end
    end
  end

  describe 'degradation_threshold' do
    let_it_be_with_reload(:head_pipeline) { create(:ci_pipeline, project: project) }

    before do
      stub_merge_request_pipelines(head: head_pipeline)

      allow(head_pipeline).to receive(:available_licensed_report_type?).and_return(true)
    end

    shared_examples 'degradation_threshold' do
      context "when head pipeline's browser performance build has the threshold variable defined" do
        let(:yaml_variables) do
          [
            { key: 'FOO', value: 'BAR' },
            { key: 'DEGRADATION_THRESHOLD', value: '5' }
          ]
        end

        it "returns the value of the variable" do
          expect(entity_json[:browser_performance][:degradation_threshold]).to eq(5)
        end
      end

      context "when head pipeline's browser performance build has no threshold variable defined" do
        let(:yaml_variables) do
          [
            { key: 'FOO', value: 'BAR' }
          ]
        end

        it "returns nil" do
          expect(entity_json[:browser_performance][:degradation_threshold]).to be_nil
        end
      end
    end

    context 'with browser_performance artifact' do
      before do
        create(
          :ee_ci_build,
          :browser_performance,
          pipeline: head_pipeline,
          yaml_variables: yaml_variables
        )
      end

      include_examples 'degradation_threshold'
    end

    context 'with performance artifact' do
      before do
        create(
          :ee_ci_build,
          :performance,
          pipeline: head_pipeline,
          yaml_variables: yaml_variables
        )
      end

      include_examples 'degradation_threshold'
    end
  end

  describe '#license_scanning', :request_store do
    let(:license_scanning_json) do
      entity_json[:license_scanning]
    end

    let(:license_scanning_full_report_path) do
      license_scanning_json[:full_report_path]
    end

    context 'when feature is licensed' do
      before do
        stub_licensed_features(license_scanning: true)
        stub_merge_request_pipelines
      end

      context "when a head_pipeline is nil" do
        it "does not include full report path" do
          allow(merge_request).to receive_messages(head_pipeline: nil)

          expect(license_scanning_json).not_to include(:full_report_path)
        end
      end

      context 'when report artifact is defined' do
        before_all do
          create(:ee_ci_build, :license_scanning, pipeline: pipeline)
        end

        it 'is included' do
          expect(license_scanning_json).to include(:can_manage_licenses)
          expect(license_scanning_json).to include(:full_report_path)
        end

        it '#settings_path should not be included for developers' do
          expect(license_scanning_json).not_to include(:settings_path)
        end

        it 'the full report leads to the project path' do
          expect(license_scanning_full_report_path).to include(project.full_path)
        end

        context "when a report artifact is produced from a forked project" do
          let_it_be(:source_project) { fork_project(project, developer_user, repository: true) }

          let_it_be_with_reload(:merge_request) do
            create(
              :merge_request,
              source_project: source_project,
              target_project: project
            )
          end

          let(:fork_pipeline) { create(:ci_pipeline, project: source_project) }

          it "is included" do
            expect(entity_json).to include(:license_scanning)
          end

          it 'the full report leads to the fork project' do
            allow(merge_request).to receive_messages(head_pipeline: fork_pipeline)

            expect(license_scanning_full_report_path).to include(source_project.full_path)
          end

          context "when a head pipeline runs on the target project" do
            let(:head_pipeline) { create(:ci_pipeline, project:) }

            before do
              merge_request.update!(head_pipeline:)
            end

            it "the full report leads to the target project" do
              expect(license_scanning_full_report_path).to include(project.full_path)
            end

            context "when the forked project was deleted" do
              let(:source_project) { fork_project(project, user, repository: true) }

              let(:merge_request) do
                create(
                  :merge_request,
                  source_project: source_project,
                  target_project: project
                )
              end

              before do
                # In production, Projects::DestroyService cleans up pipelines as well.
                # Here we simulate that state manually to keep the test lightweight.
                source_project.delete
                source_project.ci_pipelines.delete_all
              end

              it "the full report leads to the target project" do
                expect(license_scanning_full_report_path).to include(project.full_path)
              end
            end
          end
        end
      end

      context 'when feature is not licensed' do
        before do
          stub_licensed_features(license_scanning: false)
        end

        it 'is not included' do
          expect(entity_json).not_to include(:license_scanning)
        end
      end
    end
  end

  describe '#can_read_vulnerabilities' do
    context 'when security dashboard feature is available' do
      before do
        stub_licensed_features(security_dashboard: true)
      end

      it 'is set to true' do
        expect(entity_json[:can_read_vulnerabilities]).to be(true)
      end
    end

    context 'when security dashboard feature is not available' do
      before do
        stub_licensed_features(security_dashboard: false)
      end

      it 'is set to false' do
        expect(entity_json[:can_read_vulnerabilities]).to be(false)
      end
    end
  end

  it 'exposes saml_approval_path', :request_store do
    expect(entity_json).to include(:saml_approval_path)
  end

  it 'exposes require_saml_auth_to_approve' do
    expect(entity_json).to include(:require_saml_auth_to_approve)
  end

  describe '#risk_classification_available' do
    before do
      stub_feature_flags(show_duo_mr_risk_classification_widget: flag_enabled)
      allow(::Gitlab::Duo::RiskAssessment).to receive(:available?)
        .with(merge_request.target_project).and_return(entitled)
    end

    context 'when the flag is enabled and the project is entitled' do
      let(:flag_enabled) { true }
      let(:entitled) { true }

      it 'is set to true' do
        expect(entity_json[:risk_classification_available]).to be(true)
      end
    end

    context 'when the flag is enabled but the project is not entitled' do
      let(:flag_enabled) { true }
      let(:entitled) { false }

      it 'is set to false' do
        expect(entity_json[:risk_classification_available]).to be(false)
      end
    end

    context 'when the project is entitled but the flag is disabled' do
      let(:flag_enabled) { false }
      let(:entitled) { true }

      it 'is set to false' do
        expect(entity_json[:risk_classification_available]).to be(false)
      end
    end
  end
end
