# frozen_string_literal: true

RSpec.shared_context 'with an isolated current organization' do
  include_context 'with current_organization setting'

  before do
    stub_feature_flags(data_isolation: false)
    current_organization.mark_as_isolated!
    stub_current_data_context(organization: current_organization)
  end
end
