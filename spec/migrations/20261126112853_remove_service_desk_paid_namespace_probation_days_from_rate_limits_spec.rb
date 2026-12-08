# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe RemoveServiceDeskPaidNamespaceProbationDaysFromRateLimits,
  migration: :gitlab_main, feature_category: :service_desk do
  let(:application_settings) { table(:application_settings) }

  describe '#up' do
    context 'when rate_limits stores the probation days' do
      let!(:app_setting) do
        application_settings.create!(
          rate_limits: { 'service_desk_paid_namespace_probation_days' => 14, 'pipeline_limit_per_user' => 5 }
        )
      end

      it 'removes only that key' do
        migrate!

        expect(app_setting.reload.rate_limits).to eq({ 'pipeline_limit_per_user' => 5 })
      end
    end

    context 'when rate_limits does not store the probation days' do
      let!(:app_setting) { application_settings.create!(rate_limits: { 'pipeline_limit_per_user' => 5 }) }

      it 'leaves the row untouched' do
        expect { migrate! }.not_to change { app_setting.reload.updated_at }

        expect(app_setting.reload.rate_limits).to eq({ 'pipeline_limit_per_user' => 5 })
      end
    end
  end
end
