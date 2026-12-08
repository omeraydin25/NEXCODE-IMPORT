# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::DapFactory::ProjectConfiguration::V2::Reader, :aggregate_failures,
  feature_category: :dap_triggers do
  using RSpec::Parameterized::TableSyntax

  subject(:result) { described_class.new(content, load_yaml(content)).read }

  let(:content) do
    <<~YAML
      schema: 2
      name: Delivery
      description: Ships issues
      visibility: private
      status:
        build: In dev
        review: In review
        plan_approved: Approved
      stages:
        build:
          enabled: true
          flow: developer/v1
          mark_merge_requests_ready: true
          metadata: { branch_prefix: sf }
        review:
          enabled: true
          flow: '42'
          reviewer: duo-bot
          max_fix_runs: 5
    YAML
  end

  def load_yaml(yaml)
    Gitlab::Config::Loader::Yaml.new(yaml).load_raw!
  end

  def configuration_for(yaml)
    described_class.new(yaml, load_yaml(yaml)).read
  end

  context 'with a valid file' do
    it 'returns the configuration with the file' do
      configuration = result.configuration

      expect(result).to be_valid
      expect(result.warnings).to be_empty
      expect(configuration).to have_attributes(schema: 2, name: 'Delivery', description: 'Ships issues',
        visibility: 'private', plan_approved_status: 'Approved', yaml: content)
      expect(configuration.stage('build')).to have_attributes(enabled: true, manual: false, checkpoint: false,
        flow: 'developer/v1', mark_merge_requests_ready: true, metadata: { 'branch_prefix' => 'sf' },
        status: 'In dev')
      expect(configuration.stage('review')).to have_attributes(checkpoint: true, flow: 42, status: 'In review')
      expect(configuration.review).to have_attributes(reviewer: 'duo-bot', max_fix_runs: 5)
      expect(configuration.stage('triage')).to have_attributes(enabled: false, status: nil)
    end
  end

  context 'with only a name' do
    let(:content) { "schema: 2\nname: 7\n" }

    it 'reads every Stage as disabled and leaves the review settings unset' do
      expect(result).to be_valid
      expect(result.configuration.name).to eq('7')
      expect(result.configuration.stages).to all(have_attributes(enabled: false))
      expect(result.configuration.review).to have_attributes(reviewer: nil, max_fix_runs: nil)
    end
  end

  context 'with a Stage that has no settings' do
    let(:content) { "schema: 2\nname: D\nstages:\n  build:\n  plan: { enabled: false }\n" }

    it 'reads the Stages as disabled without a warning' do
      expect(result).to be_valid
      expect(result.warnings).to be_empty
      expect(result.configuration.stage('build')).not_to be_enabled
    end
  end

  context 'with a foundational flow that has no released version yet' do
    let(:content) { "schema: 2\nname: D\nstages:\n  build:\n    enabled: true\n    flow: fix_pipeline/experimental\n" }

    it 'reads the reference' do
      expect(result).to be_valid
      expect(result.configuration.stage('build').flow).to eq('fix_pipeline/experimental')
    end
  end

  context 'with empty settings on a manual and a disabled Stage' do
    let(:content) do
      "schema: 2\nname: D\nstages:\n  build:\n    enabled: true\n    manual: true\n    flow:\n  " \
        "review:\n    max_fix_runs:\n"
    end

    it 'treats the empty settings as not set' do
      expect(result).to be_valid
      expect(result.warnings).to be_empty
    end
  end

  context 'with an empty max_fix_runs' do
    let(:content) { "schema: 2\nname: D\nstages:\n  review:\n    max_fix_runs:\n" }

    it 'leaves max_fix_runs unset' do
      expect(result.configuration.review.max_fix_runs).to be_nil
    end
  end

  describe 'errors' do
    where(:body, :path, :code) do
      "name: '  '\n"                                            | 'name'                  | :missing_name
      "name: { a: 1 }\n"                                        | 'name'                  | :missing_name
      "status: [a]\n"                                           | 'status'                | :invalid_status_block
      "status: { build: 5 }\n"                                  | 'status.build'          | :invalid_status
      "status: { build: '' }\n"                                 | 'status.build'          | :invalid_status
      "status: { build: #{'x' * 33} }\n"                        | 'status.build'          | :invalid_status
      "stages: [a]\n"                                           | 'stages'                | :invalid_stages
      "stages: { deploy: {} }\n"                                | 'stages.deploy'         | :unknown_stage
      "stages: { build: yes please }\n"                         | 'stages.build'          | :invalid_stage
      "stages: { build: { enabled: 'yes' } }\n"                 | 'stages.build.enabled'  | :invalid_boolean
      "stages: { build: { flow: developer } }\n"                | 'stages.build.flow'     | :invalid_flow
      "stages: { build: { flow: developer/beta } }\n"           | 'stages.build.flow'     | :invalid_flow
      "stages: { build: { flow: 0 } }\n"                        | 'stages.build.flow'     | :invalid_flow
      "stages: { build: { metadata: [a] } }\n"                  | 'stages.build.metadata' | :invalid_metadata
      "description: [a]\n"                                      | 'description'           | :invalid_text
      "visibility: { a: 1 }\n"                                  | 'visibility'            | :invalid_text
      "stages: { review: { max_fix_runs: 11 } }\n"              | 'stages.review'         | :invalid_review
      "stages: { build: { enabled: true, manual: true, metadata: {} } }\n" |
        'stages.build.metadata' | :setting_on_manual_stage
    end

    it 'asks for a name' do
      expect(configuration_for("schema: 2\n").errors).to contain_exactly(have_attributes(path: 'name',
        code: :missing_name, message: 'Add a name for the Software Factory.'))
    end

    with_them do
      it 'returns the error and no configuration' do
        result = configuration_for("schema: 2\n#{"name: D\n" unless body.start_with?('name')}#{body}")

        expect(result).not_to be_valid
        expect(result.configuration).to be_nil
        expect(result.errors).to include(have_attributes(path: path, code: code))
      end
    end

    it 'reports Stage errors when the status block is invalid' do
      result = configuration_for("schema: 2\nname: D\nstatus: [a]\nstages: { build: yes please }\n")

      expect(result.errors.map(&:code)).to contain_exactly(:invalid_status_block, :invalid_stage)
    end

    it 'names the setting that cannot be used on a manual stage' do
      result = configuration_for("schema: 2\nname: D\nstages: { build: { enabled: true, manual: true, " \
        "flow: developer/v1 } }\n")

      expect(result.errors.map(&:message))
        .to contain_exactly('You cannot set `flow` on a manual stage, because no flow runs.')
    end

    it 'lists at most 20 unknown Stages and counts the rest' do
      stages = (1..22).map { |n| "s#{n}: {}" }.join(', ')
      result = configuration_for("schema: 2\nname: D\nstages: { #{stages} }\n")

      expect(result.errors.count { |error| error.code == :unknown_stage }).to eq(20)
      expect(result.errors.last).to have_attributes(path: 'stages', code: :unknown_stages_omitted,
        message: '2 more keys are not Software Factory stages.')
    end
  end

  describe 'warnings' do
    it 'ignores unknown keys, including a symbol key' do
      result = configuration_for("schema: 2\nname: D\nowner: me\n:status: {}\nstatus: { build: B, done: D }\n" \
        "stages: { build: { enabled: false, flow: developer/v1, color: red } }\n")

      expect(result).to be_valid
      expect(result.warnings.map { |warning| [warning.path, warning.code] }).to contain_exactly(
        ['owner', :unknown_key], [':status', :unknown_key], ['status.done', :unknown_key],
        ['stages.build.color', :unknown_key], ['stages.build', :settings_on_disabled_stage])
    end

    it 'lists at most 20 unknown keys and counts the rest' do
      keys = (1..21).map { |n| "k#{n}: 1" }.join("\n")
      result = configuration_for("schema: 2\nname: D\n#{keys}\n")

      expect(result.warnings.count { |warning| warning.code == :unknown_key }).to eq(20)
      expect(result.warnings.last).to have_attributes(path: nil, code: :unknown_keys_omitted,
        message: '1 more unknown setting is ignored.')
    end
  end
end
