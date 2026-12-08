# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Security::VulnerabilitiesResolvedBySourceType, feature_category: :vulnerability_management do
  subject { described_class }

  it { is_expected.to have_graphql_fields(%i[source count]) }
end
