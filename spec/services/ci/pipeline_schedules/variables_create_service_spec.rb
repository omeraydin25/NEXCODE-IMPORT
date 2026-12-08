# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::PipelineSchedules::VariablesCreateService, feature_category: :pipeline_composition do
  let_it_be(:reporter) { create(:user) }
  let_it_be_with_reload(:user) { create(:user) }
  let_it_be_with_reload(:developer) { create(:user) }
  let_it_be_with_reload(:project) do
    create(:project, :public, :repository, maintainers: user, developers: developer, reporters: reporter)
  end

  let_it_be_with_refind(:pipeline_schedule) { create(:ci_pipeline_schedule, project: project, owner: user) }

  subject(:service) { described_class.new(pipeline_schedule, user, params) }

  before do
    project.update!(ci_pipeline_variables_minimum_override_role: :maintainer)
  end

  describe 'execute' do
    context 'when user does not have permission' do
      subject(:service) { described_class.new(pipeline_schedule, reporter, {}) }

      it 'returns ServiceResponse.error' do
        result = service.execute

        expect(result).to be_a(ServiceResponse)
        expect(result.error?).to be(true)

        error_message = _('The current user is not authorized to create the pipeline schedule variables')
        expect(result.message).to match_array([error_message])
        expect(result.payload.errors).to match_array([error_message])
      end
    end

    context 'when user limited with permission on a project' do
      let(:pipeline_schedule) { create(:ci_pipeline_schedule, project: project, owner: developer) }

      subject(:service) { described_class.new(pipeline_schedule, developer, {}) }

      before do
        project.update!(ci_pipeline_variables_minimum_override_role: :maintainer)
      end

      it 'returns ServiceResponse.error' do
        result = service.execute

        expect(result).to be_a(ServiceResponse)
        expect(result.error?).to be(true)

        error_message = _('The current user is not authorized to set pipeline schedule variables')
        expect(result.message).to match_array([error_message])
        expect(result.payload.errors).to match_array([error_message])
      end
    end

    context 'when user has permissions' do
      let(:params) do
        {
          key: 'variable1',
          value: 'value1',
          variable_type: 'file'
        }
      end

      subject(:service) { described_class.new(pipeline_schedule, user, params) }

      it 'saves variable with passed params' do
        result = service.execute

        expect(result.payload).to have_attributes(
          key: 'variable1',
          value: 'value1',
          variable_type: 'file'
        )
      end

      it 'returns ServiceResponse.success' do
        result = service.execute

        expect(result).to be_a(ServiceResponse)
        expect(result.success?).to be(true)
      end
    end

    context 'when a plan limit is exceeded' do
      let(:params) { { key: 'variable1', value: 'value1' } }

      subject(:service) { described_class.new(pipeline_schedule, user, params) }

      it 'returns ServiceResponse.error when the count limit is reached' do
        create(:ci_pipeline_schedule_variable, pipeline_schedule: pipeline_schedule)
        project.actual_limits.update!(ci_pipeline_schedule_variables_count: 1)

        result = service.execute

        expect(result.error?).to be(true)
        expect(result.message).to contain_exactly(
          'The number of pipeline schedule variables exceeds the limit of 1. ' \
            "For more information, see #{Ci::PipelineScheduleVariable.limits_doc_link}"
        )
      end

      it 'saves the variable that brings the schedule up to the limit' do
        create(:ci_pipeline_schedule_variable, pipeline_schedule: pipeline_schedule)
        project.actual_limits.update!(ci_pipeline_schedule_variables_count: 2)

        result = service.execute

        expect(result.success?).to be(true)
        expect(pipeline_schedule.variables.count).to eq(2)
      end

      it 'returns ServiceResponse.error when the value size limit is exceeded' do
        project.actual_limits.update!(ci_variable_value_size: 3)

        result = service.execute

        expect(result.error?).to be(true)
        expect(result.message).to contain_exactly(
          'Value for variable variable1 exceeds the 3 B limit. ' \
            "For more information, see #{Ci::PipelineScheduleVariable.limits_doc_link}"
        )
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ci_pipeline_schedule_variable_limits: false)
        end

        it 'saves the variable over both limits and logs each check once' do
          create(:ci_pipeline_schedule_variable, pipeline_schedule: pipeline_schedule)
          project.actual_limits.update!(ci_pipeline_schedule_variables_count: 1, ci_variable_value_size: 3)

          allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
          expect(Gitlab::AppJsonLogger).to receive(:info)
            .with(hash_including('extra' => hash_including(variables_count: 2, rejected: false))).once
          expect(Gitlab::AppJsonLogger).to receive(:info)
            .with(hash_including('extra' => hash_including(value_size: 6, rejected: false))).once

          result = service.execute

          expect(result.success?).to be(true)
          expect(pipeline_schedule.variables.count).to eq(2)
        end
      end
    end

    context 'when schedule save fails' do
      subject(:service) { described_class.new(pipeline_schedule, user, {}) }

      before do
        errors = ActiveModel::Errors.new(project)
        errors.add(:base, 'An error occurred')

        allow_next_instance_of(Ci::PipelineScheduleVariable) do |instance|
          allow(instance).to receive_messages(save: false, errors: errors)
        end
      end

      it 'returns ServiceResponse.error' do
        result = service.execute

        expect(result).to be_a(ServiceResponse)
        expect(result.error?).to be(true)
        expect(result.message).to match_array(['An error occurred'])
      end
    end
  end
end
