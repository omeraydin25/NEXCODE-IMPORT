# frozen_string_literal: true

require 'spec_helper'

RSpec.shared_examples 'performs the right authorization' do |permission|
  it "checks #{permission}" do
    allow(Ability).to receive(:allowed?).and_call_original
    expect(Ability).to receive(:allowed?).with(current_user, permission)

    request
  end
end
