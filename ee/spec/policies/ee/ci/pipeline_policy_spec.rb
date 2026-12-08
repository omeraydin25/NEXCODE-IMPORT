# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::PipelinePolicy, feature_category: :continuous_integration do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create_default(:project) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }

  let(:current_user) { user }

  subject(:policy) { described_class.new(current_user, pipeline) }

  describe 'troubleshoot_job_with_ai' do
    let(:licensed) { true }
    let(:can_read_build) { true }
    let(:user_authorized) { true }
    let(:chat_authorized) { true }

    before do
      stub_licensed_features(troubleshoot_job: licensed)
      stub_permissions(read_build: can_read_build)

      allow(user).to receive(:allowed_to_use?).with(:troubleshoot_job).and_return(user_authorized)
      allow(::Gitlab::Llm::Chain::Utils::ChatAuthorizer).to receive_message_chain(:resource, :allowed?)
        .and_return(chat_authorized)
    end

    it { expect_allowed(:troubleshoot_job_with_ai) }

    context 'when the user cannot read builds' do
      let(:can_read_build) { false }

      it { expect_disallowed(:troubleshoot_job_with_ai) }
    end

    context 'when troubleshoot_job is not licensed' do
      let(:licensed) { false }

      it { expect_disallowed(:troubleshoot_job_with_ai) }
    end

    context 'when the user is not allowed to use troubleshoot_job' do
      let(:user_authorized) { false }

      it { expect_disallowed(:troubleshoot_job_with_ai) }
    end

    context 'when the chat authorizer denies the user' do
      let(:chat_authorized) { false }

      it { expect_disallowed(:troubleshoot_job_with_ai) }
    end

    context 'when the user is anonymous' do
      let(:current_user) { nil }

      it { expect_disallowed(:troubleshoot_job_with_ai) }
    end
  end

  describe 'read_pipeline_metadata', :enable_admin_mode do
    it { expect_disallowed(:read_pipeline_metadata) }

    context 'when the user has an admin role with read_admin_cicd' do
      before do
        stub_licensed_features(custom_roles: true)
        create(:admin_member_role, :read_admin_cicd, user: user)
      end

      it { expect_allowed(:read_pipeline_metadata) }
      it { expect_disallowed(:read_pipeline) }
    end
  end

  describe 'read_dependency' do
    let_it_be(:developer) { create(:user, developer_of: project) }
    let_it_be(:guest) { create(:user, guest_of: project) }

    before do
      stub_licensed_features(dependency_scanning: true)
    end

    context 'when the user can read the project dependencies' do
      let(:current_user) { developer }

      it { expect_allowed(:read_dependency) }
    end

    context 'when the user cannot read the project dependencies' do
      let(:current_user) { guest }

      it { expect_disallowed(:read_dependency) }
    end
  end
end
