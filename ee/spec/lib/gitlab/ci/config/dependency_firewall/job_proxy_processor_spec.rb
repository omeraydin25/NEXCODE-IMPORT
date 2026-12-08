# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Config::DependencyFirewall::JobProxyProcessor, feature_category: :dependency_firewall do
  subject(:processed) do
    described_class.new(config, before_script: ['proxy start'], after_script: ['ci-summary']).perform
  end

  let(:config) { project_config.deep_dup }
  let(:project_config) { {} }

  context 'when the job inherits the project default' do
    let(:project_config) do
      {
        default: { before_script: ['project setup'], after_script: ['project teardown'] },
        build: { script: ['make'] }
      }
    end

    it 'runs the proxy before the project default and the summary after it' do
      expect(processed[:build]).to include(
        before_script: ['proxy start', 'project setup'],
        after_script: ['project teardown', 'ci-summary']
      )
    end

    it 'leaves the project default unchanged for jobs it does not wrap' do
      expect(processed[:default]).to eq(before_script: ['project setup'], after_script: ['project teardown'])
    end
  end

  context 'when the job sets its own scripts' do
    let(:project_config) do
      {
        default: { before_script: ['project setup'] },
        build: { before_script: ['job setup'], after_script: ['job teardown'], script: ['make'] }
      }
    end

    it 'wraps the job own scripts instead of the default' do
      expect(processed[:build]).to include(
        before_script: ['proxy start', 'job setup'],
        after_script: ['job teardown', 'ci-summary']
      )
    end
  end

  context 'when the job sets its scripts to null' do
    let(:project_config) do
      {
        default: { before_script: ['project setup'], after_script: ['project teardown'] },
        build: { before_script: nil, after_script: nil, script: ['make'] }
      }
    end

    it 'still inherits the project default' do
      expect(processed[:build]).to include(
        before_script: ['proxy start', 'project setup'],
        after_script: ['project teardown', 'ci-summary']
      )
    end
  end

  context 'when the project uses the deprecated top-level before_script' do
    let(:project_config) { { before_script: ['global setup'], build: { script: ['make'] } } }

    it 'treats it as the default' do
      expect(processed[:build][:before_script]).to eq(['proxy start', 'global setup'])
    end
  end

  context 'when the job does not inherit the default' do
    let(:project_config) do
      {
        default: { before_script: ['project setup'], after_script: ['project teardown'] },
        none: { inherit: { default: false }, script: ['make'] },
        some: { inherit: { default: ['after_script'] }, script: ['make'] }
      }
    end

    it 'still wraps it, without the default it opted out of' do
      expect(processed[:none]).to include(before_script: ['proxy start'], after_script: ['ci-summary'])
      expect(processed[:some]).to include(
        before_script: ['proxy start'],
        after_script: ['project teardown', 'ci-summary']
      )
    end
  end

  context 'when the job is likely to run on a Windows runner' do
    let(:project_config) do
      {
        tagged: { tags: ['saas-windows-medium-amd64'], script: ['make'] },
        windows_image: { image: 'mcr.microsoft.com/windows/servercore:ltsc2022', script: ['make'] },
        image_hash: { image: { name: 'mcr.microsoft.com/dotnet/framework/sdk:4.8' }, script: ['make'] },
        linux: { tags: ['saas-linux-small-amd64'], image: 'alpine:3.20', script: ['make'] }
      }
    end

    it 'leaves it alone, since PowerShell cannot parse the scripts' do
      expect(processed.slice(:tagged, :windows_image, :image_hash))
        .to eq(project_config.slice(:tagged, :windows_image, :image_hash))
      expect(processed[:linux]).to include(before_script: ['proxy start'])
    end
  end

  context 'when the Windows tags or image come from the default' do
    let(:project_config) do
      {
        default: { tags: ['windows'] },
        image: 'mcr.microsoft.com/windows/nanoserver:ltsc2022',
        inherits: { script: ['make'] },
        opts_out: { inherit: { default: false }, script: ['make'] }
      }
    end

    it 'follows the job\'s inheritance' do
      expect(processed[:inherits]).to eq(script: ['make'])
      expect(processed[:opts_out]).to include(before_script: ['proxy start'])
    end
  end

  context 'with entries that are not script jobs' do
    let(:project_config) do
      {
        '.template': { script: ['make'] },
        downstream: { trigger: { project: 'group/other' } },
        steps: { run: [{ name: 'build', script: 'make' }] },
        # Reserved root keys are never jobs, even when they hold a `script` key.
        variables: { FOO: 'bar', script: 'run.sh' },
        cache: { key: 'deps', paths: ['vendor'], script: 'run.sh' }
      }
    end

    it 'leaves them alone' do
      expect(processed).to include(project_config)
    end
  end
end
