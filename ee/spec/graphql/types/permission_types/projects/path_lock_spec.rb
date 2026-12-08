# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Projects::PathLock, feature_category: :source_code_management do
  include GraphqlHelpers

  specify do
    expected_permissions = %i[delete_path_lock destroy_path_lock]

    expected_permissions.each do |permission|
      expect(described_class).to have_graphql_field(permission)
    end
  end

  describe 'destroyPathLock' do
    let_it_be(:project) { create(:project) }
    let_it_be(:developer) { create(:user, developer_of: project) }
    let_it_be(:non_member) { create(:user) }
    let_it_be(:path_lock) { create(:path_lock, user: developer, project: project) }

    subject { resolve_field(:destroy_path_lock, path_lock, current_user: user) }

    context 'when the user can delete the path lock' do
      let(:user) { developer }

      it { is_expected.to be(true) }
    end

    context 'when the user cannot delete the path lock' do
      let(:user) { non_member }

      it { is_expected.to be(false) }
    end
  end

  it 'skips granular token authorization because the parent authorizes' do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_code])
  end
end
