# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::FixLoop::Config, feature_category: :dap_triggers do
  using RSpec::Parameterized::TableSyntax

  subject(:config) { described_class.new(content) }

  shared_examples 'a configuration with the defaults' do
    it 'applies the defaults', :aggregate_failures do
      expect(config).to be_valid
      expect(config.reviewer).to be_nil
      expect(config.max_fix_runs).to eq(3)
    end
  end

  describe '.for_project' do
    subject(:config) { described_class.for_project(project) }

    context 'with the file on the default branch' do
      let_it_be(:project) do
        create(:project, :custom_repo, files: { '.gitlab-dap-factory.yml' => "review:\n  max_fix_runs: 2\n" })
      end

      it 'reads the file' do
        expect(config.max_fix_runs).to eq(2)
      end
    end

    context 'without the file' do
      let_it_be(:project) { create(:project, :small_repo) }

      it_behaves_like 'a configuration with the defaults'
    end

    context 'with an empty repository' do
      let_it_be(:project) { create(:project, :empty_repo) }

      it_behaves_like 'a configuration with the defaults'
    end

    context 'with a Software Factory' do
      let_it_be(:project) do
        create(:project, :custom_repo, :in_group,
          files: { '.gitlab-dap-factory.yml' => "review:\n  max_fix_runs: 2\n" })
      end

      let(:review) { { 'enabled' => true, 'reviewer' => 'a-reviewer', 'max_fix_runs' => 5 } }
      let(:stage) { { 'manual' => false, 'checkpoint' => true, 'mark_merge_requests_ready' => false } }
      let(:consumer_enabled) { true }

      before do
        item = create(:ai_catalog_software_factory, :restricted, project: project,
          versions: build_list(:ai_catalog_software_factory_version, 1, :released, item: nil, version: '1.0.0',
            definition: { 'schema' => 2, 'name' => 'D', 'stages' => { 'review' => stage.merge(review) },
                          'system' => { 'definition_version' => 1 }, 'yaml_definition' => "schema: 2\nname: D\n" }))
        create(:ai_catalog_item_consumer, project: project, item: item, enabled: consumer_enabled)
      end

      it 'reads `stages.review` of the factory instead of the file', :aggregate_failures do
        expect(config.reviewer).to eq('a-reviewer')
        expect(config.max_fix_runs).to eq(5)
      end

      context 'when Review is manual' do
        let(:stage) { { 'manual' => true, 'checkpoint' => true, 'mark_merge_requests_ready' => false } }

        it 'reads `stages.review` of the factory' do
          expect(config.max_fix_runs).to eq(5)
        end
      end

      context 'when Review has no settings' do
        let(:review) { { 'enabled' => true } }

        it_behaves_like 'a configuration with the defaults'
      end

      context 'when Review is not enabled' do
        let(:review) { { 'enabled' => false, 'max_fix_runs' => 5 } }

        it_behaves_like 'a configuration with the defaults'
      end

      context 'when the factory is not enabled in the project' do
        let(:consumer_enabled) { false }

        it 'reads the file' do
          expect(config.max_fix_runs).to eq(2)
        end
      end

      context 'when ai_catalog_dap_factories is disabled' do
        before do
          stub_feature_flags(ai_catalog_dap_factories: false)
        end

        it 'reads the file' do
          expect(config.max_fix_runs).to eq(2)
        end
      end
    end
  end

  describe '.from_settings' do
    subject(:config) { described_class.from_settings(settings) }

    context 'with settings' do
      let(:settings) { { 'reviewer' => 'a-reviewer', 'max_fix_runs' => 5 } }

      it 'reads the settings', :aggregate_failures do
        expect(config).to be_valid
        expect(config.reviewer).to eq('a-reviewer')
        expect(config.max_fix_runs).to eq(5)
      end
    end

    context 'with empty settings' do
      let(:settings) { {} }

      it_behaves_like 'a configuration with the defaults'
    end
  end

  describe '.new' do
    where(:case_name, :content) do
      'no file'              | nil
      'an empty file'        | ''
      'only comments'        | "# review:\n#   max_fix_runs: 2\n"
      'an empty document'    | "---\n"
      'no review key'        | "other:\n  key: value\n"
      'an empty review key'  | "review:\n"
      'keys without a value' | "review:\n  reviewer:\n  max_fix_runs:\n"
    end

    with_them do
      it_behaves_like 'a configuration with the defaults'
    end

    context 'with all keys' do
      let(:content) { "review:\n  reviewer: a-reviewer\n  max_fix_runs: 10\n" }

      it 'reads the keys', :aggregate_failures do
        expect(config).to be_valid
        expect(config.reviewer).to eq('a-reviewer')
        expect(config.max_fix_runs).to eq(10)
      end
    end

    context 'with a reviewer written as a mention' do
      let(:content) { "review:\n  reviewer: '@ GitLabDuo'\n" }

      it 'reads the username' do
        expect(config.reviewer).to eq('GitLabDuo')
      end
    end

    context 'with an invalid key' do
      let(:fix_runs_error) { '`max_fix_runs` must be a number from 1 to 10.' }
      let(:unknown_keys) { "review:\n  max_rounds: 3\n  cap_round: true\n" }

      where(:case_name, :content, :error) do
        'a review list'        | "review: [1]\n"                   | '`review` must be a mapping.'
        'a label key'          | "review:\n  label: a\n"           | 'Unknown keys: `label`.'
        'a blank reviewer'     | "review:\n  reviewer: ' @'\n"     | '`reviewer` must be a username.'
        'a number reviewer'    | "review:\n  reviewer: 1\n"        | '`reviewer` must be a username.'
        'zero fix runs'        | "review:\n  max_fix_runs: 0\n"    | ref(:fix_runs_error)
        'too many fix runs'    | "review:\n  max_fix_runs: 11\n"   | ref(:fix_runs_error)
        'fix runs as a string' | "review:\n  max_fix_runs: '3'\n"  | ref(:fix_runs_error)
        'fractional fix runs'  | "review:\n  max_fix_runs: 2.5\n"  | ref(:fix_runs_error)
        'unknown keys'         | ref(:unknown_keys)                | 'Unknown keys: `max_rounds`, `cap_round`.'
        'an unknown odd key'   | "review:\n  '@all': 1\n"          | '`review` has unknown keys.'
        'invalid YAML'         | "review: {\n"                     | 'The file is not a valid YAML mapping.'
        'a top-level list'     | "- review\n"                      | 'The file is not a valid YAML mapping.'
      end

      with_them do
        it 'is not valid', :aggregate_failures do
          expect(config).not_to be_valid
          expect(config.errors).to include(error)
        end
      end
    end

    context 'with a review key that cannot be read' do
      where(:case_name, :content) do
        'invalid YAML'     | "review: {\n"
        'a top-level list' | "- review\n"
        'a review list'    | "review: [1]\n"
      end

      with_them do
        it 'has no values', :aggregate_failures do
          expect(config.reviewer).to be_nil
          expect(config.max_fix_runs).to be_nil
        end
      end
    end

    context 'with an invalid max_fix_runs only' do
      let(:content) { "review:\n  reviewer: a-reviewer\n  max_fix_runs: 50\n" }

      it 'keeps the valid keys', :aggregate_failures do
        expect(config).not_to be_valid
        expect(config.reviewer).to eq('a-reviewer')
      end
    end
  end

  describe '#other_reviewer?' do
    context 'without a reviewer key' do
      let(:content) { nil }

      it 'matches the Duo Code Review bot by its type, whatever its username', :aggregate_failures do
        expect(config.other_reviewer?(build_stubbed(:user, :duo_code_review_bot, username: 'GitLabDuo_org')))
          .to be(false)
        expect(config.other_reviewer?(build_stubbed(:user, username: 'gitlabduo'))).to be(true)
      end
    end

    context 'with a reviewer key' do
      let(:content) { "review:\n  reviewer: GitLabDuo\n" }

      it 'matches the username of the reviewer in any case', :aggregate_failures do
        expect(config.other_reviewer?(build_stubbed(:user, username: 'gitlabduo'))).to be(false)
        expect(config.other_reviewer?(build_stubbed(:user, username: 'someone-else'))).to be(true)
      end
    end

    context 'with an invalid reviewer key' do
      let(:content) { "review:\n  reviewer: 1\n" }

      it 'counts no verdict as the verdict of another reviewer' do
        expect(config.other_reviewer?(build_stubbed(:user, username: 'someone-else'))).to be(false)
      end
    end

    context 'with a review key that cannot be read' do
      let(:content) { "review: {\n" }

      it 'counts no verdict as the verdict of another reviewer' do
        expect(config.other_reviewer?(build_stubbed(:user, username: 'someone-else'))).to be(false)
      end
    end
  end
end
