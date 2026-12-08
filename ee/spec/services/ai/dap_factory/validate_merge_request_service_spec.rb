# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DapFactory::ValidateMergeRequestService, :aggregate_failures, feature_category: :dap_triggers do
  include ProjectForksHelper

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :repository, group: group) }
  let_it_be(:organization) { project.organization }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }
  let_it_be(:forked_project) { fork_project(project, reporter, repository: true, namespace: reporter.namespace) }
  let_it_be(:subscription_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_core, :self_managed) }
  let_it_be_with_reload(:merge_request) do
    create(:merge_request, source_project: project, target_project: project, author: maintainer,
      source_branch: 'feature', target_branch: 'master')
  end

  let(:path) { Gitlab::Ai::DapFactory::Configuration::PATH }
  let(:bot) { Users::Internal.in_organization(organization).automation_bot }
  let(:notes) { merge_request.notes.authored_by(bot) }
  let(:note) { notes.first.note }

  let(:document) { { 'schema' => 2, 'name' => 'Delivery', 'status' => { 'build' => 'In dev' } } }

  let(:content) { document.to_yaml }
  let(:read_limit) { Gitlab::Ai::DapFactory::Schema::READ_LIMIT }

  subject(:execute) { described_class.new(merge_request: merge_request).execute }

  before do
    stub_ee_application_setting(duo_features_enabled: true)
    allow(Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    Ai::Setting.for_organization(organization).update!(duo_core_features_enabled: true)
    stub_blobs(base_id: 'a', head_id: 'b')
    stub_file(content)
  end

  def stub_blobs(base_id:, head_id:)
    base_sha = merge_request.diff_base_sha
    head_sha = merge_request.source_branch_sha
    blobs = [[base_sha, base_id], [head_sha, head_id]].filter_map do |commit_id, blob_id|
      instance_double(Gitlab::Git::Blob, commit_id: commit_id, id: blob_id) if blob_id
    end

    allow(merge_request.source_project.repository).to receive(:blobs_at)
      .with([[base_sha, path], [head_sha, path]], blob_size_limit: 0).and_return(blobs)
  end

  def stub_file(content)
    blob = content && instance_double(Blob, data: content)
    allow(merge_request.source_project.repository).to receive(:blob_at)
      .with(merge_request.source_branch_sha, path, limit: read_limit).and_return(blob)
  end

  # Built with the same helpers the service uses, so the examples do not break under a non-default locale.
  # Message text inside the lists is asserted through its path and the file content it quotes instead.
  def valid_line
    format(s_('DapSoftwareFactory|**Software Factory:** `%{path}` is valid. When this merge request ' \
      'is merged into `%{branch}`, a new version of the Software Factory is published, provided whoever ' \
      'merges it can publish a Software Factory.'),
      path: path, branch: 'master')
  end

  def problem_line(count)
    format(
      ns_('DapSoftwareFactory|**Software Factory:** `%{path}` has %{count} problem. ' \
        'Fix it to publish the Software Factory.',
        'DapSoftwareFactory|**Software Factory:** `%{path}` has %{count} problems. ' \
          'Fix them to publish the Software Factory.', count),
      path: path, count: count
    )
  end

  def warnings_line
    s_('DapSoftwareFactory|Warnings:')
  end

  def not_checked_line
    s_('DapSoftwareFactory|Statuses and flows were not checked against the project, because the ' \
      'author of this merge request cannot publish its Software Factory. They are checked when the file is ' \
      'published.')
  end

  def removed_line
    format(s_('DapSoftwareFactory|**Software Factory:** this merge request removes `%{path}`. ' \
      'When it is merged into `%{branch}`, nothing is published, and a published Software Factory stays as ' \
      'it is.'),
      path: path, branch: 'master')
  end

  describe '#execute' do
    it 'posts one note saying that the file is valid' do
      expect(execute).to be_success
      expect(notes.count).to eq(1)
      expect(note).to include(described_class::MARKER, valid_line)
    end

    it 'lists the warnings of a valid file' do
      stub_file(document.merge('owner' => 'me').to_yaml)

      execute

      expect(note).to include(valid_line, warnings_line, '- `owner`:')
    end

    it 'lists the warnings with the problems' do
      stub_file(document.merge('owner' => 'me', 'stages' => { 'verify' => { 'enabled' => true } }).to_yaml)

      execute

      expect(note).to include(problem_line(2), '- `status.verify`:', '- `stages.verify.manual`:', warnings_line,
        '- `owner`:')
    end

    it 'checks the statuses against the project' do
      stub_file(document.merge('stages' => { 'build' => { 'enabled' => true, 'manual' => true } },
        'status' => { 'build' => 'Shipped' }).to_yaml)

      execute

      expect(note).to include(problem_line(1), '- `status.build`:')
      expect(note).not_to include(not_checked_line)
    end

    it 'asks for schema 2 when the file declares no schema' do
      stub_file(document.except('schema').to_yaml)

      execute

      expect(note).to include(problem_line(1), '- `schema`:')
    end

    it 'reports the item errors at the key they come from, like Publish' do
      stub_file(document.merge('name' => 'ab', 'visibility' => 'public').to_yaml)

      execute

      expect(note).to include(problem_line(2), '- `name`:', '- `visibility`:')
    end

    it 'lists a problem of the whole file without a path' do
      stub_file("- not a mapping\n")

      execute

      expect(note).to include(problem_line(1))
      expect(note).to match(/^- [^`]/)
    end

    it 'keeps file content from adding links or lines to the note' do
      allow_next_instance_of(Ai::Catalog::SoftwareFactories::FileValidator) do |validator|
        allow(validator).to receive(:validate).and_return(Gitlab::Ai::DapFactory::Validator::Result.new(
          configuration: nil, warnings: [],
          errors: [Gitlab::Ai::DapFactory::Validator::Message.new(path: "a\n- b", code: :invalid_item,
            message: "[link](www.example.com)\n- b")]
        ))
      end

      execute

      expect(note).to include('`a-b`: \\[link\\]\\(www\\.example\\.com\\) - b')
      expect(note).not_to include("\n- b")
    end

    it 'updates the note instead of posting another one' do
      execute
      stub_file(document.merge('schema' => 3).to_yaml)

      described_class.new(merge_request: merge_request).execute

      expect(notes.count).to eq(1)
      expect(note).to include(problem_line(1))
    end

    it 'leaves the note alone when nothing changed' do
      execute

      expect { described_class.new(merge_request: merge_request).execute }
        .not_to change { notes.first.reload.updated_at }
    end

    it 'says what merging does when the file is removed' do
      stub_blobs(base_id: 'a', head_id: nil)
      stub_file(nil)

      execute

      expect(note).to include(removed_line)
    end

    it 'treats a file added by the merge request as a change' do
      stub_blobs(base_id: nil, head_id: 'b')

      execute

      expect(note).to include(valid_line)
    end

    it 'posts nothing when the merge request has no merge base' do
      allow(merge_request).to receive(:diff_base_sha).and_return(nil)

      expect { execute }.not_to change { Note.count }
    end

    it 'posts nothing when neither side has the file' do
      allow(merge_request.source_project.repository).to receive(:blobs_at).and_call_original

      expect { execute }.not_to change { Note.count }
    end

    context 'when the author cannot publish the factory of the target project' do
      before do
        merge_request.update!(author: reporter)
      end

      it 'runs the file checks, but not the project checks' do
        stub_file(document.merge('name' => 'ab', 'stages' => { 'build' => { 'enabled' => true, 'manual' => true } },
          'status' => { 'build' => 'Shipped' }).to_yaml)

        execute

        expect(note).to include(problem_line(1), '- `name`:', not_checked_line)
        expect(note).not_to include('- `status.build`:')
      end

      it 'says the project was not checked on a valid file' do
        execute

        expect(note).to include(valid_line, not_checked_line)
      end
    end

    context 'when the merge request comes from a fork' do
      let(:merge_request) do
        create(:merge_request, source_project: forked_project, target_project: project, author: reporter,
          source_branch: 'feature', target_branch: 'master')
      end

      it 'reads the file from the fork and checks it without the project checks' do
        expect(Ai::Catalog::SoftwareFactories::FileValidator).to receive(:new)
          .with(project: project, content: content, check_project: false).and_call_original

        execute

        expect(merge_request.source_project).to eq(forked_project)
        expect(merge_request.source_project.repository).to have_received(:blob_at)
        expect(notes.count).to eq(1)
        expect(notes.first.project).to eq(project)
        expect(note).to include(valid_line, not_checked_line)
      end
    end

    context 'when ai_catalog_dap_factories is off' do
      let(:document) do
        { 'factory' => 'test', 'status' => { 'triage' => 'Start', 'build' => 'In dev', 'review' => 'In review',
                                             'ship' => 'Done' } }
      end

      let(:read_limit) { Ai::DapFactory::SyncService::READ_LIMIT }

      before_all do
        ['Start', 'In dev', 'In review', 'Done'].each do |name|
          create(:work_item_custom_status, namespace: group, name: name)
        end
      end

      before do
        stub_feature_flags(ai_catalog_dap_factories: false)
      end

      def valid_line
        format(s_('DapSoftwareFactory|**DAP Software Factory:** `%{path}` is valid. ' \
          'When this merge request is merged into `%{branch}`, Sync applies it, provided whoever ' \
          'merges it can manage flow triggers.'), path: path, branch: 'master')
      end

      def problem_line(count)
        format(
          ns_('DapSoftwareFactory|**DAP Software Factory:** `%{path}` has %{count} problem. ' \
            'Sync does not apply the file, and changes no triggers, until it is fixed.',
            'DapSoftwareFactory|**DAP Software Factory:** `%{path}` has %{count} problems. Sync does not apply the ' \
              'file, and changes no triggers, until they are fixed.', count),
          path: path, count: count
        )
      end

      def removed_line
        format(s_('DapSoftwareFactory|**DAP Software Factory:** this merge request removes `%{path}`. ' \
          'When it is merged into `%{branch}`, Sync deletes every trigger it created, provided whoever ' \
          'merges it can manage flow triggers.'), path: path, branch: 'master')
      end

      def not_checked_line
        s_('DapSoftwareFactory|Statuses and flows were not checked against the project, because the ' \
          'author of this merge request cannot manage its flow triggers. Sync checks them when the file is ' \
          'merged.')
      end

      def warnings_heading
        s_('DapSoftwareFactory|Warnings:')
      end

      it 'posts one note saying that the file is valid' do
        expect(execute).to be_success
        expect(notes.count).to eq(1)
        expect(note).to include(described_class::MARKER, valid_line)
        expect(note).not_to include(warnings_heading)
      end

      it 'lists the warnings, with markdown in them escaped' do
        stub_file(document.merge('extra_setting' => true).to_yaml)

        execute

        expect(note).to include(valid_line, warnings_heading, '- `extra_setting`: extra\_setting')
      end

      it 'keeps file content from adding links or lines to the note' do
        stub_file(document.merge('www.example.com' => true, "a\n- b" => true).to_yaml)

        execute

        expect(note).to include('`www.example.com`: www\.example\.com', '`a-b`: a - b')
        expect(note).not_to include("\n- b")
      end

      it 'lists the problems when the file is invalid' do
        stub_file(document.merge('factory' => ['x'], 'extra_setting' => true).to_yaml)

        execute

        expect(note).to include(problem_line(1), '- `factory`:', warnings_heading)
      end

      it 'reports a file with a newer schema as invalid' do
        stub_file(document.merge('schema' => 2).to_yaml)

        execute

        expect(note).to include(problem_line(1), '- `schema`:')
        expect(note).not_to include(valid_line)
      end

      it 'lists a problem of the whole file without a path' do
        stub_file("- not a mapping\n")

        execute

        expect(note).to include(problem_line(1))
        expect(note).to match(/^- [^`]/)
      end

      it 'reports a flow that is not enabled in the target project' do
        stub_file(document.merge('stages' => { 'build' => { 'start' => 'automated', 'flow' => 42 } }).to_yaml)

        execute

        expect(note).to include(problem_line(1), '- `stages.build.flow`: 42')
      end

      it 'says what Sync does when the file is removed' do
        stub_blobs(base_id: 'a', head_id: nil)
        stub_file(nil)

        execute

        expect(note).to include(removed_line)
      end

      context 'when the author cannot manage the flow triggers of the target project' do
        before do
          merge_request.update!(author: reporter)
        end

        it 'checks only the shape of the file and says so' do
          stub_file(document.merge('stages' => { 'build' => { 'start' => 'automated', 'flow' => 42 } }).to_yaml)

          execute

          expect(note).to include(valid_line, not_checked_line)
        end
      end

      context 'when the merge request comes from a fork' do
        let(:merge_request) do
          create(:merge_request, source_project: forked_project, target_project: project, author: reporter,
            source_branch: 'feature', target_branch: 'master')
        end

        it 'reads the file from the fork and posts a note in the target project without its project details' do
          stub_file(document.merge('stages' => { 'build' => { 'start' => 'automated', 'flow' => 42 } }).to_yaml)

          execute

          expect(merge_request.source_project).to eq(forked_project)
          expect(merge_request.source_project.repository).to have_received(:blob_at)
          expect(notes.count).to eq(1)
          expect(notes.first.project).to eq(project)
          expect(note).to include(valid_line, not_checked_line)
          expect(note).not_to include('42')
        end
      end
    end

    context 'when the merge request no longer changes the file' do
      before do
        stub_blobs(base_id: 'a', head_id: 'a')
      end

      it 'removes the note posted earlier' do
        merge_request.notes.create!(project: project, author: bot, note: "#{described_class::MARKER}\n\nold")

        expect(execute).to be_success
        expect(execute.payload).to eq(skipped: true)
        expect(notes).to be_empty
      end

      it 'posts nothing' do
        expect { execute }.not_to change { Note.count }
      end
    end

    context 'when the merge request was merged before the job ran' do
      before do
        merge_request.mark_as_merged!
        stub_blobs(base_id: 'a', head_id: 'a')
      end

      it 'keeps the note posted earlier' do
        merge_request.notes.create!(project: project, author: bot, note: "#{described_class::MARKER}\n\nold")

        expect(execute).to be_success
        expect(execute.payload).to eq(skipped: true)
        expect(note).to eq("#{described_class::MARKER}\n\nold")
      end

      it 'posts nothing' do
        expect { execute }.not_to change { Note.count }
      end
    end

    context 'when the merge request targets a branch other than the default one' do
      let(:merge_request) do
        create(:merge_request, source_project: project, target_project: project, source_branch: 'feature',
          target_branch: 'markdown')
      end

      it 'posts nothing' do
        expect { execute }.not_to change { Note.count }
      end
    end
  end
end
