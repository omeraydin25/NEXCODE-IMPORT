# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::RemediationDismissalChecker,
  feature_category: :dependency_management do
  let_it_be(:project) { create(:project) }

  let(:purl_type) { 'gem' }
  let(:vulnerability) do
    instance_double(Vulnerability, sbom_occurrences: [instance_double(Sbom::Occurrence, purl_type: purl_type)])
  end

  subject(:checker) { described_class.new(project: project, vulnerability: vulnerability, sbom_occurrence: nil) }

  def output_with(*name_version_pairs)
    dependencies = name_version_pairs.map do |name, version|
      DependencyManagement::SecurityUpdate::OutputParser::DependencyChange.new(
        name: name, previous_version: '0.0.0', version: version
      )
    end

    DependencyManagement::SecurityUpdate::OutputParser::Result.new(dependencies: dependencies, updated_files: [])
  end

  def dismissed_mr(title, remediation: true)
    prefix = DependencyManagement::SecurityUpdate::Request::BRANCH_PREFIX
    branch = remediation ? "#{prefix}/rails-6.x" : 'some-other-branch'

    instance_double(MergeRequest, title: title, source_branch: branch)
  end

  def stub_finder(merge_requests)
    finder = instance_double(DependencyManagement::SecurityUpdate::UserClosedRemediationsFinder)
    allow(DependencyManagement::SecurityUpdate::UserClosedRemediationsFinder)
      .to receive(:new).with(project: project).and_return(finder)
    allow(finder).to receive(:for_vulnerability).with(vulnerability).and_return(merge_requests)
  end

  describe '#dismissed?' do
    context 'when there are no user-closed remediation MRs' do
      before do
        stub_finder([])
      end

      it 'returns false' do
        expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(false)
      end
    end

    context 'when the dismissed MR has a conventional title' do
      before do
        stub_finder([dismissed_mr('chore(deps): [security] update rails from 6.1.4 to 6.1.5')])
      end

      it 'is dismissed for the same version' do
        expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(true)
      end

      it 'is not dismissed for a newer version' do
        expect(checker.dismissed?(output_with(['rails', '6.1.6']))).to be(false)
      end
    end

    context 'when a same-finding MR dismissed a version' do
      before do
        stub_finder([dismissed_mr('Security: Update rails from 6.1.4 to 6.1.5')])
      end

      it 'is dismissed for the same version' do
        expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(true)
      end

      it 'is dismissed for a lower version' do
        expect(checker.dismissed?(output_with(['rails', '6.1.4']))).to be(true)
      end

      it 'is not dismissed for a newer version (resurface)' do
        expect(checker.dismissed?(output_with(['rails', '6.1.6']))).to be(false)
      end
    end

    context 'when the closed MR is not on a remediation branch' do
      before do
        stub_finder([dismissed_mr('Security: Update rails from 6.1.4 to 6.1.5', remediation: false)])
      end

      it 'ignores it' do
        expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(false)
      end
    end

    context 'with several dismissals for the same dependency' do
      before do
        stub_finder([
          dismissed_mr('Security: Update rails from 6.1.4 to 6.1.5'),
          dismissed_mr('Security: Update rails from 6.1.5 to 6.1.7')
        ])
      end

      it 'uses the highest dismissed version' do
        expect(checker.dismissed?(output_with(['rails', '6.1.7']))).to be(true)
      end
    end

    context 'when a proposed dependency has no matching dismissal' do
      before do
        stub_finder([dismissed_mr('Security: Update rails from 6.1.4 to 6.1.5')])
      end

      it 'is not dismissed (something new to propose)' do
        expect(checker.dismissed?(output_with(['rails', '6.1.5'], ['nokogiri', '1.2.3']))).to be(false)
      end
    end

    context 'with a Maven ecosystem (non-semver ordering)' do
      let(:purl_type) { 'maven' }

      before do
        stub_finder([dismissed_mr('Security: Update foo from 1.0-alpha to 1.0')])
      end

      it 'suppresses a pre-release older than the dismissed stable release' do
        expect(checker.dismissed?(output_with(['foo', '1.0-alpha']))).to be(true)
      end
    end

    context 'when a version cannot be parsed' do
      before do
        stub_finder([dismissed_mr('Security: Update rails from 6.1.4 to 6.1.5')])
        allow(SemverDialects).to receive(:parse_version).and_raise(SemverDialects::Error.new('unparseable'))
      end

      it 'logs an error and does not suppress' do
        expect(Gitlab::AppLogger).to receive(:error).with(
          hash_including(
            message: 'DependencyManagement: failed to compare versions for remediation dismissal',
            package_type: 'gem'
          )
        )

        expect(checker.dismissed?(output_with(['rails', '6.1.6']))).to be(false)
      end
    end

    context 'when the versions are not comparable (<=> returns nil)' do
      before do
        stub_finder([dismissed_mr('Security: Update rails from 6.1.4 to 6.1.5')])
        allow_next_instances_of_semver_dialects_result_to_be_incomparable
      end

      def allow_next_instances_of_semver_dialects_result_to_be_incomparable
        incomparable = Class.new { def <=>(_other); end }.new

        allow(SemverDialects).to receive(:parse_version).and_return(incomparable)
      end

      it 'logs an error and does not suppress (does not raise NoMethodError)' do
        expect(Gitlab::AppLogger).to receive(:error).with(
          hash_including(
            message: 'DependencyManagement: failed to compare versions for remediation dismissal',
            package_type: 'gem'
          )
        )

        expect(checker.dismissed?(output_with(['rails', '6.1.6']))).to be(false)
      end
    end

    context 'when the vulnerability has no SBOM occurrence' do
      let(:vulnerability) { instance_double(Vulnerability, sbom_occurrences: []) }

      before do
        stub_finder([dismissed_mr('Security: Update rails from 6.1.4 to 6.1.5')])
      end

      it 'suppresses the dismissed version' do
        expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(true)
      end

      it 'logs an error and does not suppress a version it cannot compare' do
        expect(Gitlab::AppLogger).to receive(:error).with(hash_including(error: 'missing package type'))

        expect(checker.dismissed?(output_with(['rails', '6.1.4']))).to be(false)
      end
    end
  end

  describe '#earlier_dismissal without an occurrence' do
    before do
      stub_finder([dismissed_mr('Security: Update rails from 6.1.4 to 6.1.5')])
    end

    it 'names no earlier dismissal' do
      expect(checker.earlier_dismissal(output_with(['rails', '6.1.4']))).to be_nil
    end
  end

  describe '#dismissed? against the persisted record' do
    let_it_be(:component) { create(:sbom_component, :bundler, name: 'rails') }
    let_it_be(:vulnerability) { create(:vulnerability, :with_finding, project: project) }
    let_it_be(:sbom_occurrence) do
      create(:sbom_occurrence,
        project: project,
        component: component,
        component_version: create(:sbom_component_version, component: component, version: '6.1.4'),
        package_manager: 'bundler',
        input_file_path: 'Gemfile.lock')
    end

    let_it_be(:row_merge_request) do
      create(:merge_request, :closed, source_project: project, source_branch: 'dependency-management/rails-6.x')
    end

    let(:state) { :dismissed }
    let(:target_version) { '6.1.5' }
    let(:row_merge_request_id) { row_merge_request.id }

    subject(:checker) do
      described_class.new(project: project, vulnerability: vulnerability, sbom_occurrence: sbom_occurrence)
    end

    before_all do
      create(:sbom_occurrences_vulnerability, occurrence: sbom_occurrence, vulnerability: vulnerability)
    end

    before do
      create(:dependency_management_remediation,
        project: project,
        purl_type: :gem,
        package_name: 'rails',
        input_file_path: 'Gemfile.lock',
        current_version: sbom_occurrence.version,
        target_version: target_version,
        merge_request_id: row_merge_request_id,
        dismissed_at: Time.zone.parse('2026-10-18 09:00'),
        state: state)
    end

    def open_mr_at(version)
      instance_double(MergeRequest, title: "Security: Update rails from 6.1.4 to #{version}")
    end

    def closed_remediation_mr(title, closed_at:)
      create(:merge_request, :closed, source_project: project, title: title,
        source_branch: "dependency-management/rails-#{SecureRandom.hex(4)}").tap do |merge_request|
        merge_request.ensure_metrics!
        merge_request.metrics.update!(latest_closed_at: Time.zone.parse(closed_at))
      end
    end

    it 'is dismissed when proposing the version that was dismissed' do
      expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(true)
    end

    it 'is dismissed when proposing the same version written differently' do
      expect(checker.dismissed?(output_with(['rails', '6.1.5.0']))).to be(true)
    end

    # The lowest fix is often below the closed version, and nobody has seen it yet.
    it 'resurfaces for an older version' do
      expect(checker.dismissed?(output_with(['rails', '6.1.4']))).to be(false)
    end

    it 'resurfaces when the proposed version cannot be compared, and logs it once' do
      output = output_with(['rails', 'not-a-version'])
      expect(Gitlab::AppLogger).to receive(:error).once.with(hash_including(
        message: 'DependencyManagement: failed to compare versions for remediation dismissal',
        purl_type: 'gem', compared_versions: ['not-a-version', '6.1.5'],
        Labkit::Fields::ERROR_MESSAGE => a_string_including('not-a-version')
      ))

      expect(checker.dismissed?(output)).to be(false)
      checker.earlier_dismissal(output)
    end

    it 'resurfaces for a newer version' do
      expect(checker.dismissed?(output_with(['rails', '6.1.6']))).to be(false)
    end

    it 'ignores dependencies the updater moved alongside the remediated one' do
      expect(checker.dismissed?(output_with(['rails', '6.1.5'], ['nokogiri', '1.2.3']))).to be(true)
    end

    %i[open merged].each do |other_state|
      context "when the record is #{other_state}" do
        let(:state) { other_state }

        it 'is not dismissed' do
          expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(false)
        end
      end
    end

    context 'when the remediated component is absent from the output' do
      it 'is not dismissed' do
        expect(checker.dismissed?(output_with(['nokogiri', '1.2.3']))).to be(false)
      end

      # The updater can bump a parent instead, and the title rule still blocks a set a maintainer closed.
      it 'is dismissed when a closed title covers every dependency in the output' do
        stub_finder([closed_remediation_mr('Security: Update nokogiri from 1.0.0 to 1.2.3', closed_at: '2026-10-23')])

        expect(checker.dismissed?(output_with(['nokogiri', '1.2.3']))).to be(true)
      end

      it 'names no earlier dismissal' do
        expect(checker.earlier_dismissal(output_with(['nokogiri', '1.2.3']))).to be_nil
      end

      it 'does not block a refresh, though a closed title covers every dependency in the output' do
        stub_finder([closed_remediation_mr('Security: Update nokogiri from 1.0.0 to 1.2.3', closed_at: '2026-10-23')])

        expect(checker.refresh_dismissed?(output_with(['nokogiri', '1.2.3']), open_mr_at('6.1.6'))).to be(false)
      end
    end

    context 'when the row recorded the installed version, as a closed parent-only bump does' do
      let(:target_version) { sbom_occurrence.version }

      it 'names no earlier dismissal, since nobody proposed that version' do
        expect(checker.earlier_dismissal(output_with(['rails', '6.1.6']))).to be_nil
      end
    end

    # Rows exist only since the table shipped, so a title still records a dismissal from before.
    context 'with closed merge requests at other versions' do
      let!(:higher_mr) do
        closed_remediation_mr('Security: Update rails from 6.1.4 to 6.1.7', closed_at: '2026-10-20 10:00')
      end

      let!(:lower_mr) do
        closed_remediation_mr('Security: Update rails from 6.1.4 to 6.1.3', closed_at: '2026-10-22 10:00')
      end

      before do
        stub_finder([higher_mr, lower_mr,
          closed_remediation_mr('Security: Update nokogiri from 1.0.0 to 1.6.1', closed_at: '2026-10-23 10:00')])
      end

      it 'blocks a version closed by title' do
        expect(checker.dismissed?(output_with(['rails', '6.1.7']))).to be(true)
      end

      it 'tells a pre-release apart from its release', :aggregate_failures do
        stub_finder([closed_remediation_mr('Security: Update rails from 6.1.4 to 6.1.8.rc1', closed_at: '2026-10-24')])

        expect(checker.dismissed?(output_with(['rails', '6.1.8.rc1']))).to be(true)
        expect(checker.dismissed?(output_with(['rails', '6.1.8']))).to be(false)
      end

      it 'blocks a refresh onto a version closed by title' do
        expect(checker.refresh_dismissed?(output_with(['rails', '6.1.7']), open_mr_at('6.1.6'))).to be(true)
      end

      it 'does not block a refresh that keeps the open merge request at its own version' do
        expect(checker.refresh_dismissed?(output_with(['rails', '6.1.7']), open_mr_at('6.1.7'))).to be(false)
      end

      it 'blocks a refresh when the open merge request title names another dependency' do
        open_mr = instance_double(MergeRequest, title: 'Security: Update nokogiri from 1.0.0 to 6.1.7')

        expect(checker.refresh_dismissed?(output_with(['rails', '6.1.7']), open_mr)).to be(true)
      end

      it 'ignores a closed title that names no single dependency' do
        stub_finder([closed_remediation_mr('Security: Update 2 dependencies', closed_at: '2026-10-24')])

        expect(checker.dismissed?(output_with(['rails', '6.1.7']))).to be(false)
      end

      it 'blocks a refresh when the open merge request title names no single version' do
        open_mr = instance_double(MergeRequest, title: 'Security: Update 2 dependencies')

        expect(checker.refresh_dismissed?(output_with(['rails', '6.1.7']), open_mr)).to be(true)
      end

      it 'does not block a version that was never closed' do
        expect(checker.dismissed?(output_with(['rails', '6.1.6']))).to be(false)
      end

      it 'blocks a version closed by a title that spells the name with other case' do
        stub_finder([
          closed_remediation_mr('Security: Update Rails from 6.1.4 to 6.1.8', closed_at: '2026-10-24 10:00')
        ])

        expect(checker.dismissed?(output_with(['rails', '6.1.8']))).to be(true)
      end

      it 'judges only the remediated dependency' do
        expect(checker.dismissed?(output_with(['rails', '6.1.6'], ['nokogiri', '1.6.1']))).to be(false)
      end

      it 'names the dismissal closed last at another version', :aggregate_failures do
        dismissal = checker.earlier_dismissal(output_with(['rails', '6.1.6']))

        expect(dismissal).to have_attributes(
          name: 'rails', version: '6.1.3', merge_request_reference: lower_mr.to_reference(project), source: :title
        )
        expect(dismissal.closed_at.to_date.iso8601).to eq('2026-10-22')
      end

      it 'names the higher dismissal when it closed last' do
        higher_mr.metrics.update!(latest_closed_at: Time.zone.parse('2026-10-24 10:00'))

        expect(checker.earlier_dismissal(output_with(['rails', '6.1.6'])))
          .to have_attributes(version: '6.1.7', merge_request_reference: higher_mr.to_reference(project))
      end

      it 'skips the dismissal at the proposed version' do
        expect(checker.earlier_dismissal(output_with(['rails', '6.1.3'])))
          .to have_attributes(version: '6.1.7')
      end

      # 6.1.3 closed last, but the old rule blocked everything up to 6.1.7.
      it 'gives the direction against the highest closed version', :aggregate_failures do
        expect(checker.reproposal(output_with(['rails', '6.1.6']))).to have_attributes(
          dismissal: have_attributes(version: '6.1.3'), proposed_version: '6.1.6',
          highest_dismissed_version: '6.1.7', direction: 'lower'
        )
        expect(checker.reproposal(output_with(['rails', '6.1.8']))).to have_attributes(direction: 'higher')
      end
    end

    context 'when only the row records a dismissal' do
      it 'names the row', :aggregate_failures do
        dismissal = checker.earlier_dismissal(output_with(['rails', '6.1.6']))

        expect(dismissal).to have_attributes(
          name: 'rails', version: '6.1.5', merge_request_reference: row_merge_request.to_reference(project),
          source: :row
        )
        expect(dismissal.closed_at.to_date.iso8601).to eq('2026-10-18')
      end

      it 'names nothing for the version the row dismissed' do
        expect(checker.earlier_dismissal(output_with(['rails', '6.1.5']))).to be_nil
      end

      # An imported merge request gets no metrics row, so its close has no date.
      it 'blocks a title closed without metrics, but names the row', :aggregate_failures do
        undated = create(:merge_request, :closed, source_project: project,
          title: 'Security: Update rails from 6.1.4 to 6.1.7', source_branch: 'dependency-management/rails-undated')
        MergeRequest::Metrics.where(merge_request: undated).delete_all
        stub_finder([undated.reload])

        expect(checker.dismissed?(output_with(['rails', '6.1.7']))).to be(true)
        expect(checker.earlier_dismissal(output_with(['rails', '6.1.6']))).to have_attributes(source: :row)
      end

      context 'when the merge request is gone' do
        let(:row_merge_request_id) { nil }

        it 'names nothing, since there is no reference to give' do
          expect(checker.earlier_dismissal(output_with(['rails', '6.1.6']))).to be_nil
        end

        it 'still blocks the dismissed version' do
          expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(true)
        end
      end
    end

    context 'when dependency_management_exact_version_dismissals is disabled' do
      before do
        stub_feature_flags(dependency_management_exact_version_dismissals: false)
      end

      it 'is dismissed when proposing an older version' do
        expect(checker.dismissed?(output_with(['rails', '6.1.4']))).to be(true)
      end

      it 'resurfaces for a newer version' do
        expect(checker.dismissed?(output_with(['rails', '6.1.6']))).to be(false)
      end

      it 'names no earlier dismissal' do
        expect(checker.earlier_dismissal(output_with(['rails', '6.1.6']))).to be_nil
      end

      it 'never blocks a refresh, as an open merge request sits above every closed version' do
        expect(checker.refresh_dismissed?(output_with(['rails', '6.1.5']), open_mr_at('6.1.6'))).to be(false)
      end

      it 'gives no re-proposal' do
        expect(checker.reproposal(output_with(['rails', '6.1.6']))).to be_nil
      end

      context 'with a closed merge request above the proposed version' do
        before do
          stub_finder([
            closed_remediation_mr('Security: Update rails from 6.1.4 to 6.1.7', closed_at: '2026-10-20 10:00')
          ])
        end

        it 'blocks a lower version by title, as today' do
          expect(checker.dismissed?(output_with(['rails', '6.1.6']))).to be(true)
        end
      end
    end

    context 'when the dismissal was recorded against another installed version' do
      let_it_be(:other_version_occurrence) do
        create(:sbom_occurrence,
          project: project,
          component: component,
          component_version: create(:sbom_component_version, component: component, version: '5.0.0'),
          package_manager: 'bundler',
          input_file_path: 'Gemfile.lock')
      end

      subject(:checker) do
        described_class.new(project: project, vulnerability: vulnerability, sbom_occurrence: other_version_occurrence)
      end

      it 'is not dismissed' do
        expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(false)
      end
    end

    context 'when the occurrence is another manifest' do
      let_it_be(:other_occurrence) do
        create(:sbom_occurrence,
          project: project,
          component: component,
          package_manager: 'bundler',
          input_file_path: 'other/Gemfile.lock')
      end

      subject(:checker) do
        described_class.new(project: project, vulnerability: vulnerability, sbom_occurrence: other_occurrence)
      end

      before_all do
        create(:sbom_occurrences_vulnerability, occurrence: other_occurrence, vulnerability: vulnerability)
      end

      it 'is not dismissed' do
        expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(false)
      end
    end

    context 'when the occurrence could not be resolved' do
      subject(:checker) { described_class.new(project: project, vulnerability: vulnerability, sbom_occurrence: nil) }

      it 'does not read another manifest\'s row' do
        expect(checker.dismissed?(output_with(['rails', '6.1.5']))).to be(false)
      end
    end

    context 'with a Maven dependency' do
      let_it_be(:maven_component) { create(:sbom_component, name: 'org.apache/commons-text', purl_type: :maven) }
      let_it_be(:maven_occurrence) do
        create(:sbom_occurrence,
          project: project,
          component: maven_component,
          package_manager: 'maven',
          input_file_path: 'pom.xml')
      end

      let_it_be(:maven_vulnerability) { create(:vulnerability, :with_finding, project: project) }

      subject(:checker) do
        described_class.new(project: project, vulnerability: maven_vulnerability, sbom_occurrence: maven_occurrence)
      end

      before_all do
        create(:sbom_occurrences_vulnerability, occurrence: maven_occurrence, vulnerability: maven_vulnerability)
      end

      before do
        create(:dependency_management_remediation,
          project: project,
          purl_type: :maven,
          package_name: 'org.apache/commons-text',
          input_file_path: 'pom.xml',
          current_version: maven_occurrence.version,
          target_version: '1.10.0',
          state: :dismissed)
      end

      it 'finds the proposal under the updater spelling' do
        expect(checker.dismissed?(output_with(['org.apache:commons-text', '1.10.0']))).to be(true)
      end
    end
  end
end
