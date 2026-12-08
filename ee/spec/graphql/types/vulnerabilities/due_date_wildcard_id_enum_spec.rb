# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['VulnerabilityDueDateWildcardId'], feature_category: :vulnerability_management do
  it 'exposes the due date wildcard values' do
    expect(described_class.values.keys).to contain_exactly('NONE', 'ANY')
  end
end
