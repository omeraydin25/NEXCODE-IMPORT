# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::AnalyzersStatus::ScanProfileTriggersChangedWorker, feature_category: :security_asset_inventories do
  let_it_be(:group) { create(:group) }
  let_it_be(:profile) { create(:security_scan_profile, namespace: group, scan_type: :secret_detection) }
  let_it_be(:projects) { create_list(:project, 3, group: group) }

  let(:worker) { described_class.new }
  let(:update_worker) { Security::AnalyzersStatus::SettingChangedUpdateWorker }
  let(:delay) { Security::AnalyzersStatus::ScheduleSettingChangedUpdateWorker::DELAY }

  before_all do
    projects.each { |project| create(:security_scan_profile_project, scan_profile: profile, project: project) }

    other_profile = create(:security_scan_profile, namespace: group, scan_type: :sast)
    create(:security_scan_profile_project, scan_profile: other_profile, project: create(:project, group: group))
  end

  before do
    stub_const('Security::AnalyzersStatus::ScheduleSettingChangedUpdateWorker::BATCH_SIZE', 2)
    allow(update_worker).to receive(:perform_in)
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [profile.id] }
  end

  describe '#perform' do
    it 'schedules updates for the projects attached to the profile in batches', :aggregate_failures do
      worker.perform(profile.id)

      expect(update_worker).to have_received(:perform_in).twice
      expect(update_worker).to have_received(:perform_in)
        .with(0, match_array(projects.first(2).map(&:id)), 'secret_detection')
      expect(update_worker).to have_received(:perform_in)
        .with(delay, match_array([projects.last.id]), 'secret_detection')
    end

    context 'when the profile does not exist' do
      it 'does not schedule any updates' do
        worker.perform(non_existing_record_id)

        expect(update_worker).not_to have_received(:perform_in)
      end
    end

    context 'when the profile has no attached projects' do
      let_it_be(:unattached_profile) do
        create(:security_scan_profile, namespace: group, scan_type: :dependency_scanning)
      end

      it 'does not schedule any updates' do
        worker.perform(unattached_profile.id)

        expect(update_worker).not_to have_received(:perform_in)
      end
    end
  end
end
