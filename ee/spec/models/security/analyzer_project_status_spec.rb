# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::AnalyzerProjectStatus, feature_category: :security_asset_inventories do
  describe 'associations' do
    it { is_expected.to belong_to(:project) }
    it { is_expected.to belong_to(:build).optional }
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:analyzer_type) }
    it { is_expected.to validate_presence_of(:status) }
    it { is_expected.to validate_presence_of(:traversal_ids) }

    it { is_expected.to validate_numericality_of(:consecutive_absence_count).is_greater_than_or_equal_to(0) }
    it { is_expected.not_to allow_value(nil).for(:consecutive_absence_count) }
  end

  describe 'enums' do
    it { is_expected.to define_enum_for(:analyzer_type).with_values(Enums::Security.analyzer_types_for_status) }
    it { is_expected.to define_enum_for(:status).with_values(Enums::Security.analyzer_statuses) }
  end

  describe '.update_archived_for' do
    let_it_be(:status) { create(:analyzer_project_status, archived: false, updated_at: 1.day.ago) }

    it 'updates the archived flag and bumps updated_at', :freeze_time, :aggregate_failures do
      described_class.update_archived_for([status.project_id], archived: true)

      expect(status.reload).to have_attributes(archived: true, updated_at: Time.current)
    end

    it 'does not touch rows that already have the given archived value', :aggregate_failures do
      expect { described_class.update_archived_for([status.project_id], archived: false) }
        .not_to change { status.reload.updated_at }
    end
  end

  describe 'scopes' do
    let_it_be(:project) { create(:project) }
    let_it_be(:sast_analyzer) { create(:analyzer_project_status, project: project) }
    let_it_be(:dast_analyzer) { create(:analyzer_project_status, :dast, project: project) }
    let_it_be(:container_scanning_analyzer) { create(:analyzer_project_status, :container_scanning, project: project) }
    let_it_be(:another_analyzer_status) { create(:analyzer_project_status, :secret_detection) }
    let_it_be(:archived_project) { create(:project, archived: true) }
    let_it_be(:archived_sast_analyzer) { create(:analyzer_project_status, project: archived_project, archived: true) }

    describe '.by_projects' do
      subject { described_class.by_projects(project) }

      it 'returns analyzer statuses for the specified project only' do
        is_expected.to contain_exactly(sast_analyzer, dast_analyzer, container_scanning_analyzer)
      end
    end

    describe '.covered_project_ids' do
      let_it_be(:not_configured_dast) do
        create(:analyzer_project_status, :dast, project: archived_project, status: :not_configured)
      end

      let_it_be(:configured_other_type) do
        create(:analyzer_project_status, :secret_detection, project: archived_project, status: :success)
      end

      it 'returns projects with a configured status for the type only' do
        result = described_class.covered_project_ids(
          [project.id, archived_project.id, another_analyzer_status.project_id], :dast)

        expect(result).to contain_exactly(project.id)
      end
    end

    describe '.configured_types' do
      let_it_be(:not_configured_dast) do
        create(:analyzer_project_status, :dast, project: archived_project, status: :not_configured)
      end

      it 'returns the configured analyzer types of the projects' do
        result = described_class.configured_types([project.id, archived_project.id], %i[sast dast])

        expect(result).to contain_exactly([project.id, 'sast'], [project.id, 'dast'], [archived_project.id, 'sast'])
      end
    end

    describe '.without_types' do
      subject { described_class.without_types(excluded_types) }

      context 'when excluding a single type' do
        let(:excluded_types) { :sast }

        it 'returns analyzers of all types except the excluded one' do
          is_expected.to include(dast_analyzer, container_scanning_analyzer, another_analyzer_status)
          is_expected.not_to include(sast_analyzer)
        end
      end

      context 'when excluding multiple types' do
        let(:excluded_types) { [:sast, :dast] }

        it 'returns analyzers of all types except the excluded ones' do
          is_expected.to include(container_scanning_analyzer, another_analyzer_status)
          is_expected.not_to include(sast_analyzer, dast_analyzer)
        end
      end

      context 'when not excluding any types' do
        let(:excluded_types) { [] }

        it 'returns all analyzers' do
          is_expected.to include(sast_analyzer, dast_analyzer, container_scanning_analyzer, another_analyzer_status)
        end
      end
    end

    describe '.unarchived' do
      subject { described_class.unarchived }

      it 'returns unarchived analyzer statuses only' do
        is_expected.to not_include(archived_sast_analyzer)
      end
    end

    describe '.with_failed_scan' do
      let_it_be(:scanned_project) { create(:project) }
      let_it_be(:failed_scan) do
        create(:analyzer_project_status, :dast, project: scanned_project, status: :failed,
          build: create(:ci_build, project: scanned_project))
      end

      let_it_be(:failed_without_build) do
        create(:analyzer_project_status, :secret_detection, project: scanned_project, status: :failed)
      end

      let_it_be(:successful_scan) do
        create(:analyzer_project_status, project: scanned_project, status: :success,
          build: create(:ci_build, project: scanned_project))
      end

      subject { described_class.by_projects(scanned_project).with_failed_scan }

      it 'returns statuses written by a failed scan only' do
        is_expected.to contain_exactly(failed_scan)
      end
    end
  end

  context 'with loose foreign key on analyzer_project_statuses.project_id' do
    it_behaves_like 'cleanup by a loose foreign key' do
      let_it_be(:parent) { create(:project) }
      let_it_be(:model) { create(:analyzer_project_status, project: parent) }
    end

    it_behaves_like 'cleanup by a loose foreign key' do
      let_it_be(:parent) { create(:ci_build) }
      let_it_be(:model) { create(:analyzer_project_status, build: parent) }
    end
  end
end
