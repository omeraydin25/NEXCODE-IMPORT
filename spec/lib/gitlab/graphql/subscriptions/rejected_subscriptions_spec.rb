# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Graphql::Subscriptions::RejectedSubscriptions, feature_category: :api do
  describe '.count' do
    let(:counter) { instance_double(Prometheus::Client::Counter, increment: nil) }

    before do
      allow(described_class).to receive(:counter).and_return(counter)
    end

    it 'counts the rejection under the snake_case subscription name' do
      described_class.count('workflowEventsUpdated', :session_cap_exceeded)

      expect(counter).to have_received(:increment)
        .with({ subscription: 'workflow_events_updated', reason: 'session_cap_exceeded' })
    end
  end
end
