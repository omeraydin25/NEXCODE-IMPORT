# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Security::RefreshProjectPoliciesWorker, feature_category: :security_policy_management do
  it 'does nothing with an event, as nothing schedules it any more' do
    expect { described_class.new.handle_event(instance_double(::Gitlab::EventStore::Event)) }.not_to raise_error
  end
end
