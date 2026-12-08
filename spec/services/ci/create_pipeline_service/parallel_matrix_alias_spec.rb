# frozen_string_literal: true

require 'spec_helper'

# rubocop:disable RSpec/SpecFilePathFormat -- Groups pipeline creation specs by feature
RSpec.describe Ci::CreatePipelineService, feature_category: :pipeline_composition do
  # rubocop:enable RSpec/SpecFilePathFormat
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:user)    { project.first_owner }

  let(:service)  { described_class.new(project, user, { ref: 'master' }) }
  let(:pipeline) { service.execute(:push).payload }

  before do
    stub_ci_pipeline_yaml_file(config)
  end

  context 'with parallel:matrix value aliases' do
    let(:config) do
      <<-YAML
      build:
        script: "echo build"
        parallel:
          matrix:
            - OS: [ubuntu, alpine]
              IMAGE:
                - value: registry.gitlab.com/org/proj/builder-u20:0.0.3
                  alias: u20
                - registry.gitlab.com/org/proj/builder-u22:0.0.1
            - OS: debian
              IMAGE:
                value: registry.gitlab.com/org/proj/builder-deb:1
                alias: deb
      YAML
    end

    it 'creates the pipeline' do
      expect(pipeline).to be_created_successfully
    end

    it 'creates builds named with the alias instead of the full value' do
      expect(pipeline.processables.pluck(:name)).to contain_exactly(
        'build: [ubuntu, u20]',
        'build: [ubuntu, registry.gitlab.com/org/proj/builder-u22:0.0.1]',
        'build: [alpine, u20]',
        'build: [alpine, registry.gitlab.com/org/proj/builder-u22:0.0.1]',
        'build: [debian, deb]'
      )
    end

    it 'keeps the full value in the IMAGE variable' do
      job = find_job('build: [ubuntu, u20]')

      expect(job.scoped_variables.to_hash).to include(
        'OS' => 'ubuntu',
        'IMAGE' => 'registry.gitlab.com/org/proj/builder-u20:0.0.3'
      )
    end

    context 'when a needs job references the target by alias or by full value' do
      let(:config) do
        <<-YAML
        build:
          script: "echo build"
          parallel:
            matrix:
              - OS: [ubuntu, alpine]
                IMAGE:
                  value: registry.gitlab.com/org/proj/builder-u20:0.0.3
                  alias: u20

        test_by_alias:
          script: "echo test"
          needs:
            - job: build
              parallel:
                matrix:
                  - OS: ubuntu
                    IMAGE: u20

        test_by_value:
          script: "echo test"
          needs:
            - job: build
              parallel:
                matrix:
                  - OS: ubuntu
                    IMAGE: registry.gitlab.com/org/proj/builder-u20:0.0.3
        YAML
      end

      it 'resolves both needs to the aliased job name' do
        expect(pipeline).to be_created_successfully

        test_by_alias = find_job('test_by_alias')
        test_by_value = find_job('test_by_value')

        expect(test_by_alias.needs.map(&:name)).to match_array(['build: [ubuntu, u20]'])
        expect(test_by_value.needs.map(&:name)).to match_array(['build: [ubuntu, u20]'])
      end
    end

    context 'when a hash is used in needs:parallel:matrix' do
      let(:config) do
        <<-YAML
        build:
          script: "echo build"
          parallel:
            matrix:
              - OS: [ubuntu, alpine]
                IMAGE:
                  value: registry.gitlab.com/org/proj/builder-u20:0.0.3
                  alias: u20

        test:
          script: "echo test"
          needs:
            - job: build
              parallel:
                matrix:
                  - OS: ubuntu
                    IMAGE:
                      value: registry.gitlab.com/org/proj/builder-u20:0.0.3
                      alias: u20
        YAML
      end

      it 'does not create the pipeline' do
        expect(pipeline).not_to be_created_successfully
        expect(pipeline.failure_reason).to eq('config_error')
        expect(pipeline.errors.full_messages).to include(
          a_string_matching(/parallel:matrix value aliases are not supported in needs/)
        )
      end
    end

    context 'when the ci_parallel_matrix_value_alias feature flag is disabled' do
      before do
        stub_feature_flags(ci_parallel_matrix_value_alias: false)
      end

      it 'does not create the pipeline' do
        expect(pipeline).not_to be_created_successfully
        expect(pipeline.failure_reason).to eq('config_error')
        expect(pipeline.errors.full_messages).to include(
          a_string_matching(/matrix value aliases are not supported/)
        )
      end
    end
  end

  private

  def find_job(name)
    pipeline.processables.find { |job| job.name == name }
  end
end
