# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ActiveContext::DisableWorker, :with_active_context_adapter_reset, feature_category: :semantic_code_search do
  let(:worker) { described_class.new }

  it { is_expected.to be_a(ApplicationWorker) }

  it 'has the `until_executing` deduplicate strategy including scheduled jobs' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executing)
    expect(described_class.get_deduplication_options).to include(including_scheduled: true)
  end

  describe '#perform' do
    context 'when no active connection exists' do
      it 'returns false' do
        expect(worker.perform).to be false
      end
    end

    context 'when an active connection exists' do
      let_it_be(:connection) do
        create(:ai_active_context_connection, adapter_class: '::ActiveContext::Databases::Elasticsearch::Adapter')
      end

      it 'calls deactivate! on the connection' do
        allow_next_instance_of(Ai::ActiveContext::Connection) do |instance|
          expect(instance).to receive(:deactivate!)
        end

        worker.perform
      end
    end
  end
end
