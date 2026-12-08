# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['WorkforceSyncDefect'], feature_category: :value_stream_management do
  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(
      :id, :subject_kind, :reason, :external_xid, :related_xid, :row_number, :created_at
    )
  end

  it 'exposes no email or name' do
    expect(described_class.fields.keys).not_to include('email', 'fullName')
  end
end
