# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Notifications::TargetedMessages::DestroyWorker, feature_category: :acquisition do
  describe '#perform' do
    let(:job_args) { [non_existing_record_id] }

    subject(:perform) { described_class.new.perform(*job_args) }

    it_behaves_like 'an idempotent worker'

    it 'does nothing' do
      expect(perform).to be_nil
    end
  end
end
