# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe SeedCiProjectAndGroupVariablesCountLimits, migration: :gitlab_main, feature_category: :pipeline_composition do
  let(:plans) { table(:plans) }
  let(:plan_limits) { table(:plan_limits) }

  let!(:default_plan_limits) { create_plan_limits!('default', 1) }
  let!(:free_plan_limits) { create_plan_limits!('free', 2) }
  let!(:premium_plan_limits) { create_plan_limits!('premium', 5) }
  let!(:ultimate_plan_limits) { create_plan_limits!('ultimate', 7) }

  def create_plan_limits!(plan_name, plan_name_uid)
    plan = plans.create!(name: plan_name, plan_name_uid: plan_name_uid)

    plan_limits.create!(plan_id: plan.id)
  end

  before do
    allow(Gitlab).to receive_messages(com?: true, jh?: false)
  end

  describe '#up' do
    it 'sets the count limits on the GitLab.com plans', :aggregate_failures do
      migrate!

      [free_plan_limits, premium_plan_limits, ultimate_plan_limits].each do |record|
        record.reload

        expect(record.ci_project_variables_count).to eq(1000)
        expect(record.ci_group_variables_count).to eq(1000)
      end
    end

    it 'leaves the default plan unlimited', :aggregate_failures do
      migrate!

      default_plan_limits.reload

      expect(default_plan_limits.ci_project_variables_count).to eq(0)
      expect(default_plan_limits.ci_group_variables_count).to eq(0)
    end
  end

  describe '#down' do
    it 'resets the count limits to zero', :aggregate_failures do
      migrate!
      schema_migrate_down!

      [free_plan_limits, premium_plan_limits, ultimate_plan_limits].each do |record|
        record.reload

        expect(record.ci_project_variables_count).to eq(0)
        expect(record.ci_group_variables_count).to eq(0)
      end
    end
  end

  shared_examples 'a migration that changes no plan' do
    it 'does not change any plan', :aggregate_failures do
      migrate!

      [default_plan_limits, free_plan_limits, premium_plan_limits, ultimate_plan_limits].each do |record|
        record.reload

        expect(record.ci_project_variables_count).to eq(0)
        expect(record.ci_group_variables_count).to eq(0)
      end
    end
  end

  context 'when not on GitLab.com' do
    before do
      allow(Gitlab).to receive(:com?).and_return(false)
    end

    it_behaves_like 'a migration that changes no plan'
  end

  context 'when on JiHu' do
    before do
      allow(Gitlab).to receive(:jh?).and_return(true)
    end

    it_behaves_like 'a migration that changes no plan'
  end
end
