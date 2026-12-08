# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe SeedCiJobVariablesCountLimit, migration: :gitlab_main, feature_category: :pipeline_composition do
  let(:plans) { table(:plans) }
  let(:plan_limits) { table(:plan_limits) }

  let(:plan_name_uids) do
    {
      default: 1,
      free: 2,
      bronze: 3,
      silver: 4,
      premium: 5,
      gold: 6,
      ultimate: 7,
      ultimate_trial: 8,
      premium_trial: 9,
      ultimate_trial_paid_customer: 10,
      opensource: 11
    }
  end

  let!(:default_plan_limits) { create_plan_limits!('default') }
  let!(:seeded_plan_limits) do
    described_class::PLANS.index_with { |plan_name| create_plan_limits!(plan_name) }
  end

  def create_plan_limits!(plan_name)
    plan = plans.create!(name: plan_name, plan_name_uid: plan_name_uids.fetch(plan_name.to_sym))

    plan_limits.create!(plan_id: plan.id)
  end

  before do
    allow(Gitlab).to receive(:com?).and_return(true)
  end

  describe '#up' do
    it 'sets the job variable count limit on every GitLab.com plan', :aggregate_failures do
      migrate!

      seeded_plan_limits.each_value do |record|
        expect(record.reload.ci_job_variables_count).to eq(200)
      end
    end

    it 'leaves the default plan unlimited' do
      migrate!

      expect(default_plan_limits.reload.ci_job_variables_count).to eq(0)
    end
  end

  describe '#down' do
    it 'resets every seeded plan back to zero', :aggregate_failures do
      migrate!
      schema_migrate_down!

      seeded_plan_limits.each_value do |record|
        expect(record.reload.ci_job_variables_count).to eq(0)
      end
    end
  end

  context 'when not on GitLab.com' do
    before do
      allow(Gitlab).to receive(:com?).and_return(false)
    end

    it 'does not change any plan', :aggregate_failures do
      migrate!

      seeded_plan_limits.each_value do |record|
        expect(record.reload.ci_job_variables_count).to eq(0)
      end
    end
  end
end
