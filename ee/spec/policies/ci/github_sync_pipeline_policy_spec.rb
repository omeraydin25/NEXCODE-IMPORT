# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Ci policies on a GitHub synced project', :clean_gitlab_redis_cache, feature_category: :importers do
  let_it_be_with_reload(:project) { create(:project, :repository) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }

  let(:user) { developer }
  let(:authority_state) { :provider_canonical }
  let(:ref) { project.default_branch }
  let(:tag) { false }

  let(:pipeline) { create(:ci_pipeline, project: project, ref: ref, tag: tag, user: developer) }
  let(:build) { create(:ci_build, :manual, pipeline: pipeline, ref: ref, tag: tag, user: developer) }

  before do
    stub_feature_flags(github_continuous_import_enforcement: true)
    project.update!(import_type: 'github')
    create(:import_sync_repository, project: project, authority_state: authority_state)
    project.association(:import_sync_repository).reset
  end

  shared_examples 'a pipeline that can be managed' do
    describe Ci::PipelinePolicy do
      subject { described_class.new(user, pipeline) }

      it { expect_allowed(:update_pipeline, :cancel_pipeline) }
    end

    describe Ci::BuildPolicy do
      subject { described_class.new(user, build) }

      it { expect_allowed(:update_build, :cancel_build) }
    end
  end

  shared_examples 'a pipeline that cannot be managed' do
    describe Ci::PipelinePolicy do
      subject { described_class.new(user, pipeline) }

      it { expect_disallowed(:update_pipeline, :cancel_pipeline) }
    end

    describe Ci::BuildPolicy do
      subject { described_class.new(user, build) }

      it { expect_disallowed(:update_build, :cancel_build) }
    end
  end

  context 'when the project is read-only' do
    it 'keeps pushes and tag creation blocked' do
      expect(Ability.allowed?(user, :push_code, project)).to be(false)
      expect(Ability.allowed?(user, :create_repository_tag, project)).to be(false)
    end

    context 'on an unprotected branch' do
      it_behaves_like 'a pipeline that can be managed'
    end

    context 'on an unprotected tag' do
      let(:ref) { 'v1.0.0' }
      let(:tag) { true }

      it_behaves_like 'a pipeline that can be managed'
    end

    context 'on a branch only maintainers can push to' do
      before do
        create(:protected_branch, :maintainers_can_push, :maintainers_can_merge, project: project, name: ref)
      end

      it_behaves_like 'a pipeline that cannot be managed'

      context 'when the user is a maintainer' do
        let(:user) { maintainer }

        it_behaves_like 'a pipeline that can be managed'
      end
    end

    context 'on a tag only maintainers can create' do
      let(:ref) { 'v1.0.0' }
      let(:tag) { true }

      before do
        create(:protected_tag, :maintainers_can_create, project: project, name: ref)
      end

      it_behaves_like 'a pipeline that cannot be managed'

      context 'when the user is a maintainer' do
        let(:user) { maintainer }

        it_behaves_like 'a pipeline that can be managed'
      end
    end

    context 'when the user is a reporter' do
      let(:user) { reporter }

      it_behaves_like 'a pipeline that cannot be managed'
    end

    # Schedules are GitLab-only records that the sync never touches.
    describe Ci::PipelineSchedulePolicy do
      let(:schedule_ref) { ref }
      let(:pipeline_schedule) do
        create(:ci_pipeline_schedule, :nightly, project: project, ref: schedule_ref, owner: developer)
      end

      subject { described_class.new(user, pipeline_schedule) }

      context 'on an unprotected branch' do
        it { expect_allowed(:create_pipeline_schedule, :update_pipeline_schedule, :play_pipeline_schedule) }
      end

      context 'on an unprotected tag' do
        let(:schedule_ref) { 'v1.0.0' }

        it { expect_allowed(:create_pipeline_schedule, :update_pipeline_schedule, :play_pipeline_schedule) }
      end
    end

    describe Ci::BridgePolicy do
      let_it_be_with_reload(:downstream_project) { create(:project, :repository, developers: developer) }
      let_it_be(:bridge_pipeline) { create(:ci_pipeline, project: project) }
      let_it_be_with_refind(:bridge) { create(:ci_bridge, :playable, pipeline: bridge_pipeline) }

      subject { described_class.new(user, bridge) }

      before do
        downstream_project.update!(import_type: 'github')
        create(:import_sync_repository, project: downstream_project, authority_state: :provider_canonical)
        downstream_project.association(:import_sync_repository).reset

        allow(bridge).to receive_messages(
          downstream_project: downstream_project,
          target_revision_ref: downstream_project.default_branch
        )
      end

      it { expect_allowed(:play_job) }
    end
  end

  context 'when GitHub updates have stopped' do
    let(:authority_state) { :gitlab_canonical }

    it_behaves_like 'a pipeline that can be managed'
  end
end
