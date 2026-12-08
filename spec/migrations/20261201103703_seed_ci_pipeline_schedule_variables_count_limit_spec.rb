# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe SeedCiPipelineScheduleVariablesCountLimit, migration: :gitlab_main, feature_category: :pipeline_composition do
  let(:plans) { table(:plans) }
  let(:plan_limits) { table(:plan_limits) }

  let!(:default_plan_limits) { create_plan_limits!('default') }
  let!(:seeded_plan_limits) { described_class::PLANS.index_with { |plan_name| create_plan_limits!(plan_name) } }

  before do
    allow(Gitlab).to receive(:com?).and_return(true)
  end

  def create_plan_limits!(plan_name)
    plan_name_uid = GitlabSubscriptions::SystemDefined::Plan.find_by(name: plan_name).id
    plan = plans.create!(name: plan_name, plan_name_uid: plan_name_uid)

    plan_limits.create!(plan_id: plan.id, plan_name_uid: plan_name_uid)
  end

  describe '#up' do
    it 'sets the limit for every GitLab.com plan', :aggregate_failures do
      migrate!

      seeded_plan_limits.each_value do |record|
        expect(record.reload.ci_pipeline_schedule_variables_count).to eq(1200)
      end
    end

    it 'leaves the default plan unlimited' do
      migrate!

      expect(default_plan_limits.reload.ci_pipeline_schedule_variables_count).to eq(0)
    end

    context 'when not on GitLab.com' do
      before do
        allow(Gitlab).to receive(:com?).and_return(false)
      end

      it 'changes no plan limits' do
        expect { migrate! }.not_to change { plan_limits.pluck(:ci_pipeline_schedule_variables_count) }
      end
    end
  end

  describe '#down' do
    it 'resets every seeded plan to zero', :aggregate_failures do
      migrate!
      schema_migrate_down!

      seeded_plan_limits.each_value do |record|
        expect(record.reload.ci_pipeline_schedule_variables_count).to eq(0)
      end
    end
  end
end
