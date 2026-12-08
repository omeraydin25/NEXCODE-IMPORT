# frozen_string_literal: true

require 'gitlab/dangerfiles/spec_helper'
require 'fast_spec_helper'

require_relative '../../../danger/plugins/pipeline_config'

RSpec.describe Tooling::Danger::PipelineConfig, feature_category: :tooling do
  include_context 'with dangerfile'

  subject(:pipeline_config) { fake_danger.new(helper: fake_helper) }

  let(:fake_danger) { DangerSpecHelper.fake_danger.include(described_class) }
  let(:ci) { true }
  let(:changed_lines) do
    {
      '.gitlab-ci.yml' => ['+  artifacts:', '+    paths:'],
      '.gitlab/ci/rails.gitlab-ci.yml' => ['-  artifacts:'],
      '.gitlab/ci/docs.gitlab-ci.yml' => ['+  script: echo'],
      'app/models/user.rb' => ['+  artifacts: true']
    }
  end

  before do
    allow(fake_helper).to receive_messages(ci?: ci, all_changed_files: changed_lines.keys)
    allow(fake_helper).to receive(:changed_lines) { |file| changed_lines.fetch(file) }
  end

  describe '#check!' do
    context 'when CI YAML files change artifact settings' do
      it 'warns and lists only the CI YAML files with artifact changes', :aggregate_failures do
        expect(pipeline_config).to receive(:warn).with(described_class::ARTIFACTS_WARNING)
        expect(pipeline_config).to receive(:markdown) do |text|
          expect(text).to include("* `.gitlab-ci.yml`\n* `.gitlab/ci/rails.gitlab-ci.yml`\n")
          expect(text).not_to include('docs.gitlab-ci.yml')
          expect(text).not_to include('app/models/user.rb')
        end

        pipeline_config.check!
      end

      context 'when not running in CI' do
        let(:ci) { false }

        it 'warns without markdown', :aggregate_failures do
          expect(pipeline_config).to receive(:warn).with(described_class::ARTIFACTS_WARNING)
          expect(pipeline_config).not_to receive(:markdown)

          pipeline_config.check!
        end
      end
    end

    context 'when no CI YAML file changes artifact settings' do
      let(:changed_lines) do
        {
          '.gitlab/ci/docs.gitlab-ci.yml' => ['+  script: echo'],
          'app/models/user.rb' => ['+  artifacts: true']
        }
      end

      it 'does not warn or add markdown', :aggregate_failures do
        expect(pipeline_config).not_to receive(:warn)
        expect(pipeline_config).not_to receive(:markdown)

        pipeline_config.check!
      end
    end
  end
end
