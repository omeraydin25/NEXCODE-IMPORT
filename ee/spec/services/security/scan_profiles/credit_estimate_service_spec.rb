# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanProfiles::CreditEstimateService, :freeze_time, feature_category: :security_testing_configuration do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:other_group) { create(:group) }

  let_it_be(:project_a) { create(:project, group: group) }
  let_it_be(:project_b) { create(:project, group: subgroup) }
  let_it_be(:stale_project) do
    create(:project, group: group).tap { |project| project.update_column(:last_repository_updated_at, 2.months.ago) }
  end

  let_it_be(:archived_project) { create(:project, :archived, group: group) }
  let_it_be(:foreign_project) { create(:project, group: other_group) }

  let(:project_ids) { nil }
  let(:triggers) { {} }
  let(:advanced_vulnerability_management) { false }

  before_all do
    # project_a runs SAST and secret detection, so a 0.6 SAST share and a 0.4 secret share.
    [
      [project_a, :sast], [project_a, :secret_detection_pipeline_based], [project_b, :sast],
      [archived_project, :sast], [foreign_project, :sast]
    ].each do |project, analyzer_type|
      create(:analyzer_project_status, analyzer_type, project: project)
    end

    create(:vulnerability_statistic, project: project_a, critical: 2, high: 1, medium: 1, low: 1)
    # project_b has no snapshot, so all of its open vulnerabilities count as arrivals.
    create(:vulnerability_statistic, project: project_b, high: 1)
    create(:vulnerability_statistic, project: stale_project, critical: 1)
    create(:vulnerability_statistic, project: archived_project, critical: 1)
    create(:vulnerability_statistic, project: foreign_project, critical: 1)

    # project_a arrivals: critical 1 + 1, high 2, medium 3 (the later drops are ignored), low 1
    create(:vulnerability_historical_statistic, project: project_a, date: 42.days.ago.to_date)
    create(:vulnerability_historical_statistic, project: project_a, date: 21.days.ago.to_date,
      critical: 1, high: 2, medium: 3)

    create(:namespace_descendants, :up_to_date, namespace: group)
  end

  subject(:payload) do
    described_class.new(group: group, current_user: user, project_ids: project_ids, triggers: triggers)
      .execute.payload
  end

  before do
    stub_ability(user, group, access_advanced_vulnerability_management: advanced_vulnerability_management)
    stub_const("#{described_class}::REPORT_TYPE_WEIGHTS",
      { sast: 3, secret_detection: 2, dependency_scanning: 5, container_scanning: 5 })
  end

  def auto(severity_level = 'medium')
    { run_mode: 'auto', severity_level: severity_level }
  end

  def estimate(trigger_type)
    payload[:triggers].find { |trigger| trigger[:trigger_type] == trigger_type.to_s }
  end

  context 'when no trigger runs automatically' do
    let(:triggers) do
      {
        sast_false_positive: { run_mode: 'manual', severity_level: 'info' },
        vulnerability_enrichment: { run_mode: 'manual', severity_level: 'info' }
      }
    end

    it 'estimates no runs' do
      expect(payload).to eq(
        triggers: [
          { trigger_type: 'sast_false_positive', runs: 0, credits: 0 },
          { trigger_type: 'vulnerability_enrichment', runs: 0, credits: 0 }
        ],
        window_days: 30,
        sampled: false
      )
    end
  end

  context 'when a trigger has no estimate' do
    let(:triggers) { { sbom_ingested: {} } }

    it { expect(estimate(:sbom_ingested)).to include(runs: nil, credits: nil) }

    context 'when it has a credit rate' do
      let(:triggers) { { sbom_ingested: auto } }

      before do
        stub_const("#{described_class}::CREDITS_PER_RUN", { sbom_ingested: 1 })
      end

      it { expect(estimate(:sbom_ingested)).to include(runs: 0, credits: 0) }
    end
  end

  # Postgres counts are the arrivals at or above the threshold, times the analyzer share, times 30/42.
  context 'with Postgres counts' do
    context 'when SAST false positive detection runs automatically' do
      let(:triggers) { { sast_false_positive: auto } }

      # (project_a 7 x 0.6 + project_b 1) x 30/42 = 3.7
      it 'rounds the runs up', :aggregate_failures do
        expect(estimate(:sast_false_positive)).to include(runs: 4, credits: 4)
        expect(payload[:sampled]).to be(false)
      end
    end

    context 'when secret detection false positive detection runs automatically' do
      let(:triggers) { { secret_detection_false_positive: auto('low') } }

      # project_a 8 x 0.4 x 30/42 = 2.3
      it { expect(estimate(:secret_detection_false_positive)).to include(runs: 3, credits: 3) }
    end

    context 'when vulnerability resolution runs automatically' do
      let(:triggers) { { sast_false_positive: auto('low'), sast_vulnerability_resolution: auto('high') } }

      before do
        stub_const("#{described_class}::SAST_RESOLUTION_RATIO", 1)
      end

      # 2.4 SAST at high and above, at 4 credits per run
      it 'counts findings at or above both thresholds' do
        expect(estimate(:sast_vulnerability_resolution)).to include(runs: 3, credits: 12)
      end

      context 'when the false positive threshold is the higher one' do
        let(:triggers) { { sast_false_positive: auto('high'), sast_vulnerability_resolution: auto('low') } }

        it { expect(estimate(:sast_vulnerability_resolution)).to include(runs: 3) }
      end

      context 'when false positive detection does not run automatically' do
        let(:triggers) { { sast_false_positive: { run_mode: 'manual' }, sast_vulnerability_resolution: auto } }

        it { expect(estimate(:sast_vulnerability_resolution)).to include(runs: 0, credits: 0) }
      end
    end

    context 'when a project does not run SAST' do
      let(:triggers) { { sast_false_positive: auto } }

      before do
        Security::AnalyzerProjectStatus.by_projects(project_a).sast.delete_all
      end

      # Only project_b: 1 x 30/42
      it { expect(estimate(:sast_false_positive)).to include(runs: 1) }
    end

    context 'when a project also runs dependency and container scanning' do
      let(:triggers) { { sast_false_positive: auto } }

      before do
        create(:analyzer_project_status, :dependency_scanning, project: project_a)
        create(:analyzer_project_status, :container_scanning_pipeline_based, project: project_a)
      end

      # (project_a 7 x 0.2 + project_b 1) x 30/42 = 1.7
      it { expect(estimate(:sast_false_positive)).to include(runs: 2) }
    end

    context 'when vulnerability context runs automatically' do
      let(:triggers) { { vulnerability_enrichment: auto } }

      it 'counts recently updated projects with a vulnerability at or above the severity' do
        expect(estimate(:vulnerability_enrichment)).to include(runs: 40, credits: 320)
      end

      context 'with a higher severity level' do
        let(:triggers) { { vulnerability_enrichment: auto('critical') } }

        it { expect(estimate(:vulnerability_enrichment)).to include(runs: 20, credits: 160) }
      end
    end

    context 'when project IDs are given' do
      let(:project_ids) { [project_b.id, foreign_project.id, archived_project.id] }
      let(:triggers) { { sast_false_positive: auto } }

      it 'ignores archived projects and projects outside the group' do
        expect(estimate(:sast_false_positive)).to include(runs: 1)
      end

      context 'when none of them are in the group' do
        let(:project_ids) { [foreign_project.id] }

        it { expect(estimate(:sast_false_positive)).to include(runs: 0) }
      end

      context 'when the list is empty' do
        let(:project_ids) { [] }

        it 'estimates no runs without counting vulnerabilities', :aggregate_failures do
          expect(Vulnerabilities::HistoricalStatistic).not_to receive(:latest_on)

          expect(estimate(:sast_false_positive)).to include(runs: 0)
          expect(payload[:sampled]).to be(false)
        end
      end
    end

    context 'when the scope has more projects than the sample size' do
      let(:triggers) { { sast_false_positive: auto, vulnerability_enrichment: auto } }

      before do
        stub_const("#{described_class}::SAMPLED_PROJECTS_COUNT", 1)
        # Picks the first candidate, project_a.
        allow(Random).to receive(:new).with(Date.current.jd).and_return(instance_double(Random, rand: 0))
      end

      # project_a scaled to the 3 unarchived projects: 4.2 x 30/42 x 3 = 9, and 1 x 20 x 3 = 60
      it 'scales a sample seeded by the date', :aggregate_failures do
        expect(estimate(:sast_false_positive)).to include(runs: 9)
        expect(estimate(:vulnerability_enrichment)).to include(runs: 60, credits: 480)
        expect(payload[:sampled]).to be(true)
      end

      context 'when the group has more projects than the candidate limit' do
        before do
          stub_const("#{described_class}::MAX_CANDIDATE_PROJECTS", 1)
        end

        # Every third project in ID order, so the candidate is still project_a.
        it 'scales to the count of all unarchived projects' do
          expect(estimate(:vulnerability_enrichment)).to include(runs: 60)
        end
      end

      context 'when project IDs are given' do
        let(:project_ids) { [project_a.id, foreign_project.id, archived_project.id] }

        # project_a scaled to the 3 given projects: 4.2 x 30/42 x 3 = 9
        it 'scales the checked sample to the given projects', :aggregate_failures do
          expect(estimate(:sast_false_positive)).to include(runs: 9)
          expect(payload[:sampled]).to be(true)
        end
      end

      context 'when no trigger runs automatically' do
        let(:triggers) { { sast_false_positive: { run_mode: 'manual' } } }

        it { expect(payload[:sampled]).to be(false) }
      end
    end
  end

  context 'with Elasticsearch counts' do
    let(:advanced_vulnerability_management) { true }
    let(:es_counts) do
      {
        'sast' => { 'critical' => { 'count' => 600 }, 'medium' => { 'count' => 64 }, 'low' => { 'count' => 900 } },
        'secret_detection' => { 'high' => { 'count' => 527 } }
      }
    end

    let(:triggers) do
      {
        sast_false_positive: auto,
        secret_detection_false_positive: auto,
        sast_vulnerability_resolution: auto
      }
    end

    before do
      allow(Search::AdvancedFinders::Security::Vulnerability::CountBySeverityFinder)
        .to receive(:new) do |_vulnerable, params|
          instance_double(Search::AdvancedFinders::Security::Vulnerability::CountBySeverityFinder,
            execute: es_counts.fetch(params[:report_type].first))
        end
    end

    # Resolution: 664 x 0.1 = 66.4 runs
    it 'counts every project without loading the project IDs', :aggregate_failures do
      expect(group).not_to receive(:all_unarchived_project_ids)

      expect(payload).to eq(
        triggers: [
          { trigger_type: 'sast_false_positive', runs: 664, credits: 664 },
          { trigger_type: 'secret_detection_false_positive', runs: 527, credits: 527 },
          { trigger_type: 'sast_vulnerability_resolution', runs: 67, credits: 268 }
        ],
        window_days: 30,
        sampled: false
      )
      expect(Search::AdvancedFinders::Security::Vulnerability::CountBySeverityFinder).to have_received(:new)
        .with(group, { report_type: ['sast'], created_after: 29.days.ago.beginning_of_day,
                       created_before: Time.current.end_of_day, tracked_refs_scope: :all_refs })
      expect(Search::AdvancedFinders::Security::Vulnerability::CountBySeverityFinder).to have_received(:new)
        .with(group, hash_including(report_type: ['secret_detection'], tracked_refs_scope: :all_refs))
      expect(Search::AdvancedFinders::Security::Vulnerability::CountBySeverityFinder).to have_received(:new)
        .with(group, hash_excluding(:tracked_refs_scope)).once
    end

    context 'when the scope has more projects than the sample size' do
      before do
        stub_const("#{described_class}::SAMPLED_PROJECTS_COUNT", 1)
        allow(Random).to receive(:new).with(Date.current.jd).and_return(instance_double(Random, rand: 0))
      end

      it 'does not sample the counts', :aggregate_failures do
        expect(estimate(:sast_false_positive)).to include(runs: 664)
        expect(payload[:sampled]).to be(false)
      end

      context 'when vulnerability context runs automatically' do
        let(:triggers) { super().merge(vulnerability_enrichment: auto) }

        # project_a scaled to the 3 unarchived projects: 1 x 3 x 20
        it 'samples the active projects', :aggregate_failures do
          expect(estimate(:vulnerability_enrichment)).to include(runs: 60, credits: 480)
          expect(payload[:sampled]).to be(true)
        end
      end
    end

    context 'when project IDs are given' do
      let(:project_ids) { [project_a.id, foreign_project.id] }

      it 'filters the counts by the projects' do
        payload

        expect(Search::AdvancedFinders::Security::Vulnerability::CountBySeverityFinder).to have_received(:new)
          .with(group, hash_including(report_type: ['sast'], project_id: project_ids)).twice
      end

      context 'when the list is empty' do
        let(:project_ids) { [] }

        it 'estimates no runs without counting vulnerabilities', :aggregate_failures do
          expect(estimate(:sast_false_positive)).to include(runs: 0)
          expect(Search::AdvancedFinders::Security::Vulnerability::CountBySeverityFinder).not_to have_received(:new)
        end
      end
    end
  end
end
