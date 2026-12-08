# frozen_string_literal: true

require 'tmpdir'
require 'rubocop'
require 'spec_helper'
require './keeps/rubocop_fixer'

RSpec.describe Keeps::RubocopFixer, feature_category: :tooling do
  let(:todo_dir) { Dir.mktmpdir }
  let(:rubocop_fixer) { described_class.new }
  let(:autocorrector) { rubocop_fixer.send(:autocorrector) }
  let(:rule1_violating_files) do
    %w[
      rule1_violation1.rb
      rule1_violation2.rb
      rule1_violation3.rb
      rule1_violation4.rb
      rule1_violation5.rb
    ]
  end

  let(:rule2_violating_files) do
    %w[
      rule2_violation1.rb
      rule2_violation2.rb
      rule2_violation3.rb
      rule2_violation4.rb
      rule2_violation5.rb
      rule2_violation6.rb
      rule2_violation7.rb
      rule2_violation8.rb
    ]
  end

  let(:rule1_file) { Pathname(todo_dir).join('rule1.yml').to_s }
  let(:rule2_file) { Pathname(todo_dir).join('rule2.yml').to_s }
  let(:not_autocorrectable_file) { Pathname(todo_dir).join('not_autocorrectable.yml').to_s }
  let(:todo_dir_pattern) { Pathname(todo_dir).join('**/*.yml').to_s }
  let(:skipped_cops_file) { Pathname(Dir.mktmpdir).join('skipped_cops.yml').to_s }

  before do
    stub_const("#{described_class}::RUBOCOP_TODO_DIR_PATTERN", todo_dir_pattern)
    stub_const("#{described_class}::LIMIT_FIXES", 5)
    stub_const("#{described_class}::SKIPPED_COPS_FILE_PATH", skipped_cops_file)
    Pathname.new(todo_dir)
    FileUtils.cp('spec/fixtures/keeps/rubocop_todo1.yml', rule1_file)
    FileUtils.cp('spec/fixtures/keeps/rubocop_todo2.yml', rule2_file)
    FileUtils.cp('spec/fixtures/keeps/rubocop_todo_not_autocorrectable.yml', not_autocorrectable_file)
    allow(autocorrector).to receive(:offending_files).and_return([])
  end

  after do
    FileUtils.remove_entry(todo_dir)
  end

  describe '#recreate_when_closed?' do
    it 'returns true so MRs are recreated even after being closed' do
      expect(rubocop_fixer.recreate_when_closed?).to be(true)
    end
  end

  describe '#each_identified_change' do
    it 'iterates over todo_dir_pattern files' do
      yielded_times = 0

      # Stub out git
      allow(::Gitlab::Housekeeper::Shell).to receive(:execute)
      # Spy on autocorrect
      allow(autocorrector).to receive(:autocorrect)

      rubocop_fixer.each_identified_change do |change|
        rubocop_fixer.make_change!(change)
        yielded_times += 1

        expect(change.title).to include("rubocop violations")
        expect(change.description).to include("Fixes")
        expect(change.description).to include(described_class::REVIEWERS_DOC_URL)
        expect(change.labels).to include("backend", "type::maintenance", "maintenance::refactor")

        if change.identifiers.include?('RuboCop/FakeRule1')
          # rule1 contained only 5 exclusions and we fixed all of them so we should have deleted the file
          expect(File).not_to exist(rule1_file)

          expect(change.changed_files).to eq([
            rule1_file,
            *rule1_violating_files
          ])

          expect(autocorrector).to have_received(:autocorrect)
            .with(rule1_violating_files)
        elsif change.identifiers.include?('RuboCop/FakeRule2')
          # rule2 contained 8 total exclusions and we fixed 5 of them so there should be 3 left
          expect(File).to exist(rule2_file)
          rule2_content = YAML.load_file(rule2_file)
          expect(rule2_content['RuboCop/FakeRule2']['Exclude']).to eq(rule2_violating_files.last(3))

          expect(change.changed_files).to eq([
            rule2_file,
            *rule2_violating_files.first(5)
          ])

          expect(autocorrector).to have_received(:autocorrect)
            .with(rule2_violating_files.first(5))
        else
          raise "Unexpected change: #{change.identifiers}"
        end
      end

      expect(yielded_times).to eq(2)
    end

    context 'when rubocop fails to fix any file in the list' do
      it 'tries every batch, then only skips the cops from now on', :aggregate_failures do
        allow(autocorrector).to receive(:autocorrect)
        allow(autocorrector).to receive(:offending_files) { |files| files }

        expect(::Gitlab::Housekeeper::Shell).to receive(:execute)
          .once
          .with('git', 'checkout', rule1_file, *rule1_violating_files)
        expect(::Gitlab::Housekeeper::Shell).to receive(:execute)
          .once
          .with('git', 'checkout', rule2_file, *rule2_violating_files.first(5))
        expect(::Gitlab::Housekeeper::Shell).to receive(:execute)
          .once
          .with('git', 'checkout', rule2_file, *rule2_violating_files.last(3))

        changes = []
        rubocop_fixer.each_identified_change { |change| changes << rubocop_fixer.make_change!(change) }

        expect(changes.map(&:title))
          .to match_array(['Skip RuboCop/FakeRule1 in RubocopFixer', 'Skip RuboCop/FakeRule2 in RubocopFixer'])
        expect(changes.map(&:changed_files)).to all(eq([skipped_cops_file]))
        expect(YAML.load_file(skipped_cops_file)).to eq(%w[RuboCop/FakeRule1 RuboCop/FakeRule2])
      end
    end

    context 'when the first batch fixes nothing but a later batch fixes files' do
      before do
        allow(autocorrector).to receive(:autocorrect)
        allow(autocorrector).to receive(:offending_files) do |files|
          files == rule2_violating_files.first(5) ? files : []
        end
        allow(::Gitlab::Housekeeper::Shell).to receive(:execute)
        # `git checkout` restores the todo file, which isn't tracked here.
        allow(::Gitlab::Housekeeper::Shell).to receive(:execute)
          .with('git', 'checkout', rule2_file, *rule2_violating_files.first(5)) do
            FileUtils.cp('spec/fixtures/keeps/rubocop_todo2.yml', rule2_file)
          end
      end

      it 'ships the later batch and does not skip the cop', :aggregate_failures do
        changes = []
        rubocop_fixer.each_identified_change { |change| changes << rubocop_fixer.make_change!(change) }
        change = changes.find { |c| c.identifiers.include?('RuboCop/FakeRule2') }

        expect(change.title).to eq('Fix 3 rubocop violations for RuboCop/FakeRule2')
        expect(change.changed_files).to match_array([rule2_file, *rule2_violating_files.last(3)])
        expect(YAML.load_file(rule2_file)['RuboCop/FakeRule2']['Exclude']).to eq(rule2_violating_files.first(5))
        expect(File).not_to exist(skipped_cops_file)
      end
    end

    context 'when autocorrect fails or is killed' do
      it 'checks out the files and skips the change without skipping the cop', :aggregate_failures do
        allow(autocorrector).to receive(:autocorrect).and_raise(::Gitlab::Housekeeper::Shell::Error, 'Killed')
        allow(autocorrector).to receive(:offending_files) { |files| files }

        expect(::Gitlab::Housekeeper::Shell).to receive(:execute)
          .once
          .with('git', 'checkout', rule1_file, *rule1_violating_files)
        expect(::Gitlab::Housekeeper::Shell).to receive(:execute)
          .once
          .with('git', 'checkout', rule2_file, *rule2_violating_files.first(5))

        changes = []
        rubocop_fixer.each_identified_change { |change| changes << rubocop_fixer.make_change!(change) }

        expect(changes).to match_array([nil, nil])
        expect(File).not_to exist(skipped_cops_file)
      end
    end

    context 'when checking for offenses fails' do
      it 'checks out the files and skips the change' do
        allow(autocorrector).to receive(:autocorrect)
        allow(autocorrector).to receive(:offending_files)
          .and_raise(::Gitlab::Housekeeper::Shell::Error, 'RuboCop crashed')

        expect(::Gitlab::Housekeeper::Shell).to receive(:execute)
          .once
          .with('git', 'checkout', rule1_file, *rule1_violating_files)
        expect(::Gitlab::Housekeeper::Shell).to receive(:execute)
          .once
          .with('git', 'checkout', rule2_file, *rule2_violating_files.first(5))

        changes = []
        rubocop_fixer.each_identified_change { |change| changes << rubocop_fixer.make_change!(change) }

        expect(changes).to match_array([nil, nil])
      end
    end

    context 'when rubocop fixes only some of the files' do
      let(:still_offending) { %w[rule2_violation2.rb rule2_violation4.rb] }

      before do
        allow(autocorrector).to receive(:autocorrect)
        allow(autocorrector).to receive(:offending_files) { |files| files & still_offending }
        allow(::Gitlab::Housekeeper::Shell).to receive(:execute)
        # `git checkout` restores the todo file, which isn't tracked here.
        allow(::Gitlab::Housekeeper::Shell).to receive(:execute)
          .with('git', 'checkout', rule2_file, *still_offending) do
            FileUtils.cp('spec/fixtures/keeps/rubocop_todo2.yml', rule2_file)
          end
      end

      it 'ships the fixed files, keeps the others excluded and stops there', :aggregate_failures do
        changes = []
        rubocop_fixer.each_identified_change { |change| changes << rubocop_fixer.make_change!(change) }
        change = changes.compact.find { |c| c.identifiers.include?('RuboCop/FakeRule2') }

        fixed = rule2_violating_files.first(5) - still_offending
        still_excluded = rule2_violating_files - fixed

        expect(change.title).to eq('Fix 3 rubocop violations for RuboCop/FakeRule2')
        expect(change.changed_files).to match_array([rule2_file, *fixed])
        expect(YAML.load_file(rule2_file)['RuboCop/FakeRule2']['Exclude']).to eq(still_excluded)
        expect(autocorrector).not_to have_received(:offending_files)
          .with(rule2_violating_files.last(3))
      end

      it 'does not skip the cop' do
        rubocop_fixer.each_identified_change { |change| rubocop_fixer.make_change!(change) }

        expect(File).not_to exist(skipped_cops_file)
      end
    end

    context 'when some rules can be autocorrected and others cannot' do
      it 'only processes rules that can be autocorrected' do
        yielded_times = 0

        # Stub config_helper to return true for rule1 and false for rule2
        allow(rubocop_fixer.send(:config_helper)).to receive(:can_autocorrect?) do |rule|
          rule == 'RuboCop/FakeRule1'
        end

        # Stub out git and autocorrect calls
        allow(::Gitlab::Housekeeper::Shell).to receive(:execute)
        allow(autocorrector).to receive(:autocorrect)

        expect(autocorrector).to receive(:autocorrect).once.with(rule1_violating_files)

        rubocop_fixer.each_identified_change do |change|
          rubocop_fixer.make_change!(change)
          yielded_times += 1

          # Should only process rule1, not rule2
          expect(change.identifiers).to include('RuboCop/FakeRule1')
          expect(change.identifiers).not_to include('RuboCop/FakeRule2')
        end

        expect(yielded_times).to eq(1)
      end
    end

    context 'when a rule is in the skipped cops file' do
      it 'does not pick it' do
        File.write(skipped_cops_file, ['RuboCop/FakeRule2'].to_yaml)

        identifiers = []
        rubocop_fixer.each_identified_change { |change| identifiers << change.identifiers }

        expect(identifiers).to eq([%w[Keeps::RubocopFixer RuboCop/FakeRule1]])
      end
    end
  end

  describe '#after_merge_request' do
    let(:change) { ::Gitlab::Housekeeper::Change.new.tap { |change| change.identifiers = %w[Keeps::RubocopFixer RuboCop/FakeRule1] } }
    let(:merge_request) { { 'project_id' => 278964, 'iid' => 1234, 'reviewers' => [] } }
    let(:gitlab_client) { instance_double(::Gitlab::Housekeeper::GitlabClient) }
    let(:roulette) { instance_double(Keeps::Helpers::ReviewerRoulette) }
    let(:busy_code_owner) { { 'id' => 7, 'username' => 'busy-owner' } }
    let(:available_code_owner) { { 'id' => 8, 'username' => 'owner' } }
    let(:person) { { 'id' => 9, 'username' => 'someone' } }
    let(:gitlab_bot) { { 'id' => 1, 'username' => 'gitlab-bot' } }
    let(:flagged_bots) do
      [{ 'id' => 2, 'username' => 'GitLabDuo' }, { 'id' => 3, 'username' => 'some-new-service-account' }]
    end

    let(:rule) do
      {
        'rule_type' => 'code_owner',
        'approvals_required' => 1,
        'approved_by' => [],
        'eligible_approvers' => [busy_code_owner, available_code_owner]
      }
    end

    before do
      allow(::Gitlab::Housekeeper::GitlabClient).to receive(:new).and_return(gitlab_client)
      allow(Keeps::Helpers::ReviewerRoulette).to receive(:instance).and_return(roulette)
      allow(roulette).to receive(:reviewer_available?) { |username| username == available_code_owner['username'] }
      allow(rubocop_fixer).to receive(:sleep)
      allow(gitlab_client).to receive(:bot?) do |user|
        user['username'] == gitlab_bot['username'] || flagged_bots.pluck('id').include?(user['id'])
      end
      allow(gitlab_client).to receive(:approval_state)
        .with(target_project_id: 278964, iid: 1234)
        .and_return({ 'rules' => [rule, { 'rule_type' => 'any_approver', 'approvals_required' => 1 }] })
    end

    it 'sets an available code owner as the reviewer' do
      expect(gitlab_client).to receive(:update_merge_request_reviewers)
        .with(target_project_id: 278964, iid: 1234, reviewer_ids: [available_code_owner['id']])

      rubocop_fixer.after_merge_request(change, merge_request)
    end

    it 'waits for the code owner rules while GitLab creates them' do
      allow(gitlab_client).to receive(:approval_state).and_return({ 'rules' => [] }, { 'rules' => [rule] })

      expect(rubocop_fixer).to receive(:sleep).with(1).once
      expect(gitlab_client).to receive(:update_merge_request_reviewers)

      rubocop_fixer.after_merge_request(change, merge_request)
    end

    it 'backs off and gives up when the code owner rules never appear' do
      allow(gitlab_client).to receive(:approval_state).and_return({ 'rules' => [] })
      sleeps = []
      allow(rubocop_fixer).to receive(:sleep) { |seconds| sleeps << seconds }

      expect(gitlab_client).to receive(:approval_state).exactly(described_class::APPROVAL_RULES_ATTEMPTS).times
      expect(gitlab_client).not_to receive(:update_merge_request_reviewers)

      rubocop_fixer.after_merge_request(change, merge_request)

      expect(sleeps).to eq([1, 2, 4, 8, 16, 32])
    end

    it 'stops waiting once any code owner rule exists' do
      allow(gitlab_client).to receive(:approval_state).and_return({ 'rules' => [rule.merge('approved' => true)] })

      expect(rubocop_fixer).not_to receive(:sleep)
      expect(gitlab_client).not_to receive(:update_merge_request_reviewers)

      rubocop_fixer.after_merge_request(change, merge_request)
    end

    it 'does not clear the reviewers when no one can approve' do
      rule['eligible_approvers'] = []

      expect(gitlab_client).not_to receive(:update_merge_request_reviewers)

      rubocop_fixer.after_merge_request(change, merge_request)
    end

    it 'keeps the reviewers the MR already has' do
      merge_request['reviewers'] = [person]

      expect(gitlab_client).not_to receive(:approval_state)

      rubocop_fixer.after_merge_request(change, merge_request)
    end

    it 'adds a code owner again when every person was removed' do
      change.non_housekeeper_changes = [:reviewers]

      expect(gitlab_client).to receive(:update_merge_request_reviewers)
        .with(target_project_id: 278964, iid: 1234, reviewer_ids: [available_code_owner['id']])

      rubocop_fixer.after_merge_request(change, merge_request)
    end

    it 'adds a code owner when only bots review, including ones the users API flags, and keeps the bots' do
      merge_request['reviewers'] = [gitlab_bot, *flagged_bots]
      bots_and_code_owner_ids = [gitlab_bot, *flagged_bots, available_code_owner].pluck('id')

      expect(gitlab_client).to receive(:update_merge_request_reviewers)
        .with(target_project_id: 278964, iid: 1234, reviewer_ids: bots_and_code_owner_ids)

      rubocop_fixer.after_merge_request(change, merge_request)
    end

    it 'keeps a person who reviews alongside bots' do
      merge_request['reviewers'] = [gitlab_bot, person]

      expect(gitlab_client).not_to receive(:approval_state)

      rubocop_fixer.after_merge_request(change, merge_request)
    end
  end
end
