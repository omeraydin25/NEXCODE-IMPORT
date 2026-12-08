# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SyncLinkedPipelineExecutionPolicyConfigsWorker, '#perform', feature_category: :security_policy_management do
  let_it_be(:project) { create(:project, :small_repo) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:policy_author) { create(:user, developer_of: project) }
  let_it_be(:configuration) { create_configuration_authored_by(policy_author, project: project) }
  let!(:policy) do
    create(:security_policy, :pipeline_execution_policy,
      security_orchestration_policy_configuration: configuration,
      content: {
        pipeline_config_strategy: 'inject_ci',
        content: { include: [{ project: project.full_path, file: 'policy.yml', ref: 'master' }] }
      }).tap do |policy|
      create(:security_pipeline_execution_policy_config_link, security_policy: policy, project: project)
    end
  end

  let(:content) { policy.content['content'] }
  let(:project_id) { project.id }
  let(:user_id) { user.id }
  let(:oldrev) { 'oldrev' }
  let(:newrev) { 'newrev' }
  let(:ref) { 'refs/heads/master' }
  let(:modified_paths) { %w[policy.yml] }
  let(:branch_updated) { true }

  subject(:perform) { described_class.new.perform(project_id, user_id, oldrev, newrev, ref) }

  def create_configuration_authored_by(author, **attributes)
    create(:security_orchestration_policy_configuration, **attributes).tap do |configuration|
      create(:merge_request, :merged, source_project: configuration.security_policy_management_project, author: author)
    end
  end

  def create_linked_policy(configuration, content)
    create(:security_policy, :pipeline_execution_policy,
      security_orchestration_policy_configuration: configuration,
      content: { pipeline_config_strategy: 'inject_ci', content: content }).tap do |policy|
      create(:security_pipeline_execution_policy_config_link, security_policy: policy, project: project)
    end
  end

  before do
    git_push_double = instance_double(::Gitlab::Git::Push,
      modified_paths: modified_paths, branch_updated?: branch_updated)
    allow(::Gitlab::Git::Push).to receive(:new).with(project, oldrev, newrev, ref).and_return(git_push_double)
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [project_id, user_id, oldrev, newrev, ref] }
  end

  shared_examples_for 'does not enqueue the worker' do
    it 'does not enqueue the SyncPipelineExecutionPolicyMetadataWorker' do
      expect(Security::SyncPipelineExecutionPolicyMetadataWorker).not_to receive(:perform_async)

      perform
    end
  end

  it 'enqueues a SyncPipelineExecutionPolicyMetadataWorker as the policy author, not the pusher' do
    expect(Security::SyncPipelineExecutionPolicyMetadataWorker)
      .to receive(:perform_async).with(project_id, policy_author.id, content, [policy.id])

    perform
  end

  # Security: the result is stored on the attacker's policy, so it must not reflect what the pusher can read
  context 'when the policy author cannot read the pushed project' do
    let_it_be(:attacker) { create(:user) }
    let_it_be(:attacker_configuration) { create_configuration_authored_by(attacker) }
    let!(:policy) { create_linked_policy(attacker_configuration, content) }
    let(:content) { { include: [{ project: project.full_path, file: 'policy.yml', ref: 'master' }] } }

    before_all do
      attacker_configuration.security_policy_management_project.add_reporter(user)
    end

    it 'analyzes as the policy author even when the pusher is a member of the security policy project' do
      expect(Security::SyncPipelineExecutionPolicyMetadataWorker)
        .to receive(:perform_async).with(project_id, attacker.id, policy.content['content'], [policy.id])

      perform
    end
  end

  # Security: a shared file the author can read must not let the pusher's access resolve its nested includes
  context 'when the included file includes a project only the pusher can read' do
    include RepoHelpers

    let_it_be(:attacker) { create(:user, developer_of: project) }
    let_it_be(:attacker_configuration) { create_configuration_authored_by(attacker) }
    let_it_be(:victim_project) do
      create(:project, :custom_repo, developers: user,
        files: { 'scans.yml' => YAML.dump('include' => [{ 'template' => 'Jobs/SAST.gitlab-ci.yml' }]) })
    end

    let!(:policy) { create_linked_policy(attacker_configuration, content) }
    let(:content) { { include: [{ project: project.full_path, file: 'policy.yml', ref: 'master' }] } }
    let(:policy_file) do
      { 'include' => [
        { 'template' => 'Jobs/Secret-Detection.gitlab-ci.yml' },
        { 'project' => victim_project.full_path, 'file' => 'scans.yml', 'ref' => 'master' }
      ] }
    end

    around do |example|
      create_and_delete_files(project, { 'policy.yml' => YAML.dump(policy_file) }) do
        example.run
      end
    end

    it 'does not persist the scans of the project the author cannot read' do
      Sidekiq::Testing.inline! { perform }

      expect(policy.reload.metadata).not_to include('enforced_scans' => include('sast'))
    end
  end

  context 'when the policy author is blocked' do
    let_it_be(:blocked_author) { create(:user, :blocked, developer_of: project) }
    let_it_be(:blocked_configuration) { create_configuration_authored_by(blocked_author) }
    let!(:policy) { create_linked_policy(blocked_configuration, content) }
    let(:content) { { include: [{ project: project.full_path, file: 'policy.yml', ref: 'master' }] } }

    it_behaves_like 'does not enqueue the worker'
  end

  context 'when the policy has no author' do
    let_it_be(:authorless_configuration) { create(:security_orchestration_policy_configuration) }
    let!(:policy) { create_linked_policy(authorless_configuration, content) }
    let(:content) { { include: [{ project: project.full_path, file: 'policy.yml', ref: 'master' }] } }

    it_behaves_like 'does not enqueue the worker'
  end

  it 'does not query per affected policy' do
    other_configuration = create_configuration_authored_by(create(:user))
    create_linked_policy(other_configuration, content)
    run_worker = -> { described_class.new.perform(project_id, user_id, oldrev, newrev, ref) }
    control = ActiveRecord::QueryRecorder.new { run_worker.call }

    [configuration, other_configuration].product([1, 2]).each do |config, index|
      new_policy = create(:security_policy, :pipeline_execution_policy, policy_index: index,
        security_orchestration_policy_configuration: config,
        content: { pipeline_config_strategy: 'inject_ci', content: content })
      create(:security_pipeline_execution_policy_config_link, security_policy: new_policy, project: project)
    end

    expect { run_worker.call }.not_to exceed_query_limit(control)
  end

  context 'with multiple affected policies' do
    context 'when policies reference the same content' do
      let!(:policy_2) do
        create(:security_policy, :pipeline_execution_policy, name: 'Policy 2', policy_index: 1,
          security_orchestration_policy_configuration: configuration,
          content: { pipeline_config_strategy: 'inject_ci', content: content }).tap do |policy|
          create(:security_pipeline_execution_policy_config_link, security_policy: policy, project: project)
        end
      end

      it 'groups by content to remove duplicate processing' do
        expect(Security::SyncPipelineExecutionPolicyMetadataWorker)
          .to receive(:perform_async).with(project_id, policy_author.id, content, [policy.id, policy_2.id])

        perform
      end
    end

    context 'when policies reference different content' do
      let(:modified_paths) { %w[policy.yml policy_2.yml] }
      let!(:policy_2) do
        create(:security_policy, :pipeline_execution_policy, name: 'Policy 2', policy_index: 1,
          security_orchestration_policy_configuration: configuration,
          content: {
            pipeline_config_strategy: 'inject_ci',
            content: { include: [{ project: project.full_path, file: 'policy_2.yml' }] }
          }).tap do |policy|
          create(:security_pipeline_execution_policy_config_link, security_policy: policy, project: project)
        end
      end

      it 'enqueues the worker for each policy' do
        expect(Security::SyncPipelineExecutionPolicyMetadataWorker)
          .to receive(:perform_async).with(project_id, policy_author.id, policy.content['content'], [policy.id])
        expect(Security::SyncPipelineExecutionPolicyMetadataWorker)
          .to receive(:perform_async).with(project_id, policy_author.id, policy_2.content['content'], [policy_2.id])

        perform
      end
    end

    context 'when policies with the same content belong to different configurations' do
      let_it_be(:other_author) { create(:user) }
      let_it_be(:other_configuration) { create_configuration_authored_by(other_author) }
      let!(:policy_2) { create_linked_policy(other_configuration, content) }

      it 'analyzes each policy as its own author' do
        expect(Security::SyncPipelineExecutionPolicyMetadataWorker)
          .to receive(:perform_async).with(project_id, policy_author.id, content, [policy.id])
        expect(Security::SyncPipelineExecutionPolicyMetadataWorker)
          .to receive(:perform_async).with(project_id, other_author.id, content, [policy_2.id])

        perform
      end
    end

    context 'when the author of one configuration is blocked' do
      let_it_be(:blocked_configuration) { create_configuration_authored_by(create(:user, :blocked)) }
      let!(:policy_2) { create_linked_policy(blocked_configuration, content) }

      it 'enqueues the worker only for the active author' do
        expect(Security::SyncPipelineExecutionPolicyMetadataWorker)
          .to receive(:perform_async).once.with(project_id, policy_author.id, content, [policy.id])

        perform
      end
    end
  end

  context 'when ref in the policy does not match the ref of the push' do
    let(:ref) { 'refs/heads/feature' }

    it_behaves_like 'does not enqueue the worker'
  end

  context 'when policy does not specify ref' do
    let!(:policy) do
      create(:security_policy, :pipeline_execution_policy,
        security_orchestration_policy_configuration: configuration,
        content: {
          pipeline_config_strategy: 'inject_ci',
          content: { include: [{ project: project.full_path, file: 'policy.yml' }] }
        }).tap do |policy|
        create(:security_pipeline_execution_policy_config_link, security_policy: policy, project: project)
      end
    end

    context 'when ref is the default branch' do
      it 'enqueues the worker on the default branch' do
        expect(Security::SyncPipelineExecutionPolicyMetadataWorker)
          .to receive(:perform_async).with(project_id, policy_author.id, content, [policy.id])

        perform
      end
    end

    context 'when ref is not the default branch' do
      let(:ref) { 'refs/heads/feature' }

      it_behaves_like 'does not enqueue the worker'
    end
  end

  context 'when policy config file is not modified' do
    let(:modified_paths) { %w[README.md] }

    it_behaves_like 'does not enqueue the worker'
  end

  context 'when branch is not updated' do
    let(:branch_updated) { false }

    it_behaves_like 'does not enqueue the worker'
  end

  context 'when project cannot be found' do
    let(:project_id) { non_existing_record_id }

    it_behaves_like 'does not enqueue the worker'
  end

  context 'when a config link has no associated security_policy (orphaned)' do
    before do
      # Simulate the policy being deleted between loading the link and calling
      # `security_policy` on it; `links.filter_map(&:security_policy)` should drop nils.
      # Use `allow_any_instance_of` rather than `allow_next_instance_of` because the link
      # is loaded via `includes(:security_policy)`, whose eager-loading instantiation path
      # is not reliably intercepted by `allow_next_instance_of`.
      allow_any_instance_of(Security::PipelineExecutionPolicyConfigLink) # rubocop:disable RSpec/AnyInstanceOf -- eager-loaded AR instance, see comment above
        .to receive(:security_policy).and_return(nil)
    end

    it 'skips the orphaned link without raising NoMethodError' do
      expect(Security::SyncPipelineExecutionPolicyMetadataWorker).not_to receive(:perform_async)

      expect { perform }.not_to raise_error
    end
  end
end
