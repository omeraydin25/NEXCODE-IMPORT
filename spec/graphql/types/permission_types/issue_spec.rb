# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Issue do
  include GraphqlHelpers

  it 'exposes issue, design, note and issue relation permissions as fields' do
    expected_permissions = [
      :read_issue, :admin_issue, :update_issue, :reopen_issue,
      :read_design, :create_design, :destroy_design,
      :create_note, :update_design, :move_design,
      :admin_issue_relation
    ]

    expected_permissions.each do |permission|
      expect(described_class).to have_graphql_field(permission)
    end
  end

  describe '#destroy_design' do
    include DesignManagementTestHelpers

    let_it_be(:project) { create(:project) }
    let_it_be(:issue) { create(:issue, project: project) }
    let_it_be(:reporter) { create(:user, reporter_of: project) }
    let_it_be(:guest) { create(:user, guest_of: project) }

    before do
      enable_design_management
    end

    it 'resolves from delete_design' do
      expect(resolve_field(:destroy_design, issue, current_user: reporter)).to be(true)
    end

    it 'is false for a user without delete_design' do
      expect(resolve_field(:destroy_design, issue, current_user: guest)).to be(false)
    end
  end
end
