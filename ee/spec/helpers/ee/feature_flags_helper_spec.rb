# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EE::FeatureFlagsHelper, feature_category: :feature_flags do
  include Devise::Test::ControllerHelpers

  let(:project) { build_stubbed(:project) }
  let(:feature_flag) { build_stubbed(:operations_feature_flag, project: project, iid: 1) }
  let(:user) { build_stubbed(:user) }

  before do
    stub_licensed_features(feature_flags_code_references: feature_flags_code_references?)
    allow(helper).to receive(:can?).with(user, :read_feature_flag_issue_link, project).and_return(read_feature_flag_issue_link?)
    allow(helper).to receive(:can?).with(user, :create_feature_flag_issue_link, project).and_return(read_feature_flag_issue_link?)
    allow(helper).to receive(:can?).with(user, :delete_feature_flag_issue_link, project).and_return(read_feature_flag_issue_link?)
    allow(helper).to receive(:current_user).and_return(user)

    instance_variable_set(:@project, project)
    instance_variable_set(:@feature_flag, feature_flag)
  end

  describe "#edit_feature_flags_data" do
    subject { helper.edit_feature_flag_data }

    context 'with permissions' do
      let(:read_feature_flag_issue_link?) { true }
      let(:feature_flags_code_references?) { true }

      it 'adds the search path' do
        is_expected.to include(search_path: "/search?project_id=#{project.id}&scope=blobs&search=#{feature_flag.name}")
      end

      it 'adds the issue links path' do
        is_expected.to include(feature_flag_issues_endpoint: "/#{project.full_path}/-/feature_flags/#{feature_flag.iid}/issues")
      end

      it 'allows creating and deleting issue links' do
        is_expected.to include(
          can_create_feature_flag_issue_link: 'true',
          can_delete_feature_flag_issue_link: 'true'
        )
      end
    end

    context 'without permissions' do
      let(:read_feature_flag_issue_link?) { false }
      let(:feature_flags_code_references?) { false }

      it 'adds a blank search path' do
        is_expected.to include(search_path: '')
      end

      it 'adds a blank issue links path' do
        is_expected.to include(feature_flag_issues_endpoint: '')
      end

      it 'does not allow creating or deleting issue links' do
        is_expected.to include(
          can_create_feature_flag_issue_link: 'false',
          can_delete_feature_flag_issue_link: 'false'
        )
      end
    end
  end
end
