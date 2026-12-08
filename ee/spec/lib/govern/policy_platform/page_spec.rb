# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Govern::PolicyPlatform::Page, feature_category: :security_policy_management do
  subject(:page) { described_class.new(items: %w[a b], next_page_token: 'cursor') }

  it 'exposes the items and the cursor', :aggregate_failures do
    expect(page.items).to eq(%w[a b])
    expect(page.next_page_token).to eq('cursor')
    expect(page).to be_next_page
  end

  it 'has no next page without a cursor' do
    expect(described_class.new(items: [], next_page_token: nil)).not_to be_next_page
  end

  it 'converts to a hash of its members' do
    expect(page.to_h).to eq(items: %w[a b], next_page_token: 'cursor')
  end
end
