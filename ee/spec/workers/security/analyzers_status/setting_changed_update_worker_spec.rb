# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::AnalyzersStatus::SettingChangedUpdateWorker, feature_category: :security_asset_inventories do
  let(:worker) { described_class.new }

  it 'has the correct concurrency limit' do
    expect(described_class.get_concurrency_limit).to eq(50)
  end

  describe '#perform' do
    let(:project_ids) { [1, 2, 3] }
    let(:analyzer_type) { 'secret_detection' }

    before do
      allow(Security::AnalyzersStatus::SettingsBasedUpdateService).to receive(:execute)
      allow(Security::AnalyzersStatus::ProfileBasedUpdateService).to receive(:execute)
    end

    shared_examples 'calls neither service' do
      it 'does not call SettingsBasedUpdateService' do
        worker.perform(project_ids, analyzer_type)
        expect(Security::AnalyzersStatus::SettingsBasedUpdateService).not_to have_received(:execute)
      end

      it 'does not call ProfileBasedUpdateService' do
        worker.perform(project_ids, analyzer_type)
        expect(Security::AnalyzersStatus::ProfileBasedUpdateService).not_to have_received(:execute)
      end
    end

    it 'calls SettingsBasedUpdateService and then ProfileBasedUpdateService' do
      worker.perform(project_ids, analyzer_type)

      expect(Security::AnalyzersStatus::SettingsBasedUpdateService)
        .to have_received(:execute).with(project_ids, analyzer_type).ordered
      expect(Security::AnalyzersStatus::ProfileBasedUpdateService)
        .to have_received(:execute).with(project_ids, analyzer_type).ordered
    end

    context 'when project_ids is empty' do
      let(:project_ids) { [] }

      include_examples 'calls neither service'
    end

    context 'when project_ids is nil' do
      let(:project_ids) { nil }

      include_examples 'calls neither service'
    end

    context 'when analyzer_type is empty' do
      let(:analyzer_type) { '' }

      include_examples 'calls neither service'
    end

    context 'when analyzer_type is nil' do
      let(:analyzer_type) { nil }

      include_examples 'calls neither service'
    end

    context 'when both project_ids and analyzer_type are not present' do
      let(:project_ids) { [] }
      let(:analyzer_type) { nil }

      include_examples 'calls neither service'
    end
  end

  describe '#perform with a secret_detection profile' do
    let_it_be(:root_group) { create(:group) }
    let_it_be_with_reload(:project) { create(:project, group: root_group) }
    let_it_be(:scan_profile) do
      create(:security_scan_profile, scan_type: :secret_detection, namespace: root_group,
        scan_profile_triggers_attributes: [
          { trigger_type: :git_push_event },
          { trigger_type: :default_branch_pipeline }
        ])
    end

    let!(:profile_project) { create(:security_scan_profile_project, scan_profile: scan_profile, project: project) }
    let(:statuses) { Security::AnalyzerProjectStatus.where(project: project).pluck(:analyzer_type, :status).to_h }

    before do
      stub_licensed_features(security_inventory: true)
      project.security_setting.update!(secret_push_protection_enabled: false)
    end

    it 'sets the push protection, pipeline-based, and aggregated statuses on attach' do
      worker.perform([project.id], 'secret_detection')

      expect(statuses).to eq(
        'secret_detection_secret_push_protection' => 'success',
        'secret_detection_pipeline_based' => 'success',
        'secret_detection' => 'success'
      )
    end

    context 'when the profile is detached' do
      before do
        worker.perform([project.id], 'secret_detection')
        profile_project.destroy!
      end

      it 'resets all secret detection statuses' do
        worker.perform([project.id], 'secret_detection')

        expect(statuses).to eq(
          'secret_detection_secret_push_protection' => 'not_configured',
          'secret_detection_pipeline_based' => 'not_configured',
          'secret_detection' => 'not_configured'
        )
      end

      context 'when secret push protection is enabled' do
        before do
          project.security_setting.update!(secret_push_protection_enabled: true)
        end

        it 'keeps the push protection and aggregated statuses' do
          worker.perform([project.id], 'secret_detection')

          expect(statuses).to eq(
            'secret_detection_secret_push_protection' => 'success',
            'secret_detection_pipeline_based' => 'not_configured',
            'secret_detection' => 'success'
          )
        end
      end
    end
  end
end
