# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::PipelineScheduleVariable, feature_category: :continuous_integration do
  subject { build(:ci_pipeline_schedule_variable) }

  it { is_expected.to delegate_method(:project).to(:pipeline_schedule) }

  it_behaves_like "CI variable"

  describe 'plan limits' do
    let_it_be(:project) { create(:project) }
    let_it_be_with_refind(:pipeline_schedule) { create(:ci_pipeline_schedule, project: project) }

    it_behaves_like 'includes Ci::SizeLimitedVariable concern',
      feature_flag: :ci_pipeline_schedule_variable_limits do
      let(:limit_owner) { project }

      def build_variable(**attrs)
        pipeline_schedule.variables.build(**attrs)
      end
    end

    describe 'when the schedule has no project' do
      it 'enforces nothing rather than raising' do
        schedule = Ci::PipelineSchedule.new(description: 'd', ref: 'master', cron: '* * * * *',
          cron_timezone: 'UTC')
        variable = schedule.variables.build(key: 'KEY', value: 'value')

        expect { variable.valid? }.not_to raise_error
      end
    end
  end
end
