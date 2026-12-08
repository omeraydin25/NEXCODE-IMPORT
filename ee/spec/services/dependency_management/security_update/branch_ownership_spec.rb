# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::BranchOwnership, :clean_gitlab_redis_cache,
  feature_category: :dependency_management do
  include ProjectForksHelper

  let_it_be_with_reload(:project) { create(:project, :small_repo) }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  # The account as provisioned: a Guest, so a role-based protected branch already refuses it.
  let_it_be_with_reload(:service_account) do
    create(:service_account,
      provisioned_by_project: project,
      organization: project.organization,
      name: DependencyManagement::ProvisionServiceAccountService::SERVICE_ACCOUNT_NAME
    ).tap { |account| project.add_guest(account) }
  end

  let(:branch) { 'dependency-management/rack-3.x' }

  describe '.hold_reason' do
    let(:args) do
      { project: project, branch: branch, service_account: service_account }
    end

    # Gitlab::Git::Commit defines these readers, while Commit only forwards them through method_missing.
    let(:bot_commit_double) do
      instance_double(Gitlab::Git::Commit, author_email: service_account.commit_email_or_default,
        committer_email: service_account.commit_email_or_default)
    end

    before do
      project.repository.add_branch(service_account, branch, project.default_branch)
    end

    after do
      project.repository.delete_branch(branch) if project.repository.branch_exists?(branch)
    end

    # @note The committer is the user who writes the commit, and the author email is set explicitly.
    def bot_commit_on_branch(author_email: service_account.commit_email_or_default, committer: service_account)
      project.repository.create_file(committer, 'Gemfile.lock', SecureRandom.hex, message: 'Update rack',
        branch_name: branch, author_email: author_email, author_name: 'GitLab Dependency Management')
    end

    def rebase(merge_request)
      response = MergeRequests::RebaseService.new(project: project, current_user: maintainer)
        .execute(MergeRequest.find(merge_request.id))
      raise "rebase failed: #{response.message}" if response.error?
    end

    context 'with an open merge request' do
      let!(:merge_request) do
        create(:merge_request, source_project: project, source_branch: branch, target_branch: project.default_branch)
      end

      # The rebase makes the person who asked for it the committer, as GitLab's rebase does. The
      # merge request's diff versions are not refreshed afterwards, as they lag in production.
      context 'when a person rebases the bot commit onto a moved target' do
        let!(:original_head) { project.repository.commit(project.default_branch).sha }

        before do
          bot_commit_on_branch
          # Fresh records throughout: a loaded merge request memoizes its source branch head.
          MergeRequest.find(merge_request.id).reload_diff(service_account)
          project.repository.create_file(maintainer, 'MAIN.md', 'x', message: 'move',
            branch_name: project.default_branch)
          rebase(merge_request)
        end

        after do
          project.repository.update_branch(project.default_branch, user: maintainer, newrev: original_head,
            oldrev: project.repository.commit(project.default_branch).sha)
        end

        it 'stays bot-owned when the change is as the bot wrote it', :aggregate_failures do
          expect(project.repository.commit(branch).committer_email).to eq(maintainer.commit_email_or_default)
          expect(described_class.hold_reason(**args)).to be_nil
        end

        context 'when the diff versions have caught up with the rebase' do
          def reload_diff
            MergeRequest.find(merge_request.id).reload_diff(maintainer)
          end

          it 'stays bot-owned, comparing against the version the bot wrote' do
            reload_diff

            expect(described_class.hold_reason(**args)).to be_nil
          end

          it 'stays held when no patch ID can be computed' do
            reload_diff
            allow(project.repository).to receive(:get_patch_id).and_return(nil)

            expect(described_class.hold_reason(**args)).to eq(:human_owned)
          end

          it 'loads the head commits of the versions in one call' do
            reload_diff

            expect(project.repository).to receive(:commits_by).once.and_call_original

            described_class.hold_reason(**args)
          end

          it 'treats a bot version older than the versions it reads as a history it cannot check' do
            reload_diff
            stub_const("#{described_class}::MAX_DIFF_VERSIONS", 1)

            expect(described_class.hold_reason(**args)).to eq(:history_unchecked)
          end

          it 'is human-owned when the change was edited, not compared against the edited version' do
            project.repository.update_file(maintainer, 'Gemfile.lock', 'person edit', message: 'tweak',
              branch_name: branch, author_email: service_account.commit_email_or_default,
              author_name: 'GitLab Dependency Management')
            reload_diff

            expect(described_class.hold_reason(**args)).to eq(:human_owned)
          end
        end

        it 'is human-owned when the change was edited under the bot as author' do
          project.repository.update_file(maintainer, 'Gemfile.lock', 'person edit', message: 'tweak',
            branch_name: branch, author_email: service_account.commit_email_or_default,
            author_name: 'GitLab Dependency Management')

          expect(described_class.hold_reason(**args)).to eq(:human_owned)
        end
      end

      # Git merges an edit to an abutting line as a conflict, so the target edits a line two above the
      # bump: inside the diff context, but clear of the bump itself.
      context 'when a person rebases onto a target that edited a line in the context of the bump' do
        let!(:original_head) { project.repository.commit(project.default_branch).sha }

        before do
          project.repository.create_file(maintainer, 'Gemfile.lock', "a\nb\nc\nrack 1.0\nd\n",
            message: 'Add the lockfile', branch_name: project.default_branch)
          project.repository.update_branch(branch, user: service_account,
            newrev: project.repository.commit(project.default_branch).sha,
            oldrev: project.repository.commit(branch).sha)
          project.repository.update_file(service_account, 'Gemfile.lock', "a\nb\nc\nrack 2.0\nd\n",
            message: 'Update rack', branch_name: branch, author_email: service_account.commit_email_or_default,
            author_name: 'GitLab Dependency Management')
          MergeRequest.find(merge_request.id).reload_diff(service_account)
          project.repository.update_file(maintainer, 'Gemfile.lock', "a\nB\nc\nrack 1.0\nd\n",
            message: 'Edit near rack', branch_name: project.default_branch)
          rebase(merge_request)
        end

        after do
          project.repository.update_branch(project.default_branch, user: maintainer, newrev: original_head,
            oldrev: project.repository.commit(project.default_branch).sha)
        end

        it 'is not human-owned after the clean rebase' do
          expect(described_class.hold_reason(**args)).to be_nil
        end

        it 'is human-owned after the rebase plus an edit' do
          project.repository.create_file(maintainer, 'NOTE.md', 'x', message: 'human edit', branch_name: branch)

          expect(described_class.hold_reason(**args)).to eq(:human_owned)
        end
      end

      it 'treats a branch with only bot commits as bot-owned' do
        bot_commit_on_branch

        expect(described_class.hold_reason(**args)).to be_nil
      end

      it 'treats a commit by another author as human-owned' do
        project.repository.create_file(maintainer, 'NOTE.md', 'x', message: 'human edit', branch_name: branch)

        expect(described_class.hold_reason(**args)).to eq(:human_owned)
      end

      context 'when a person commits after the bot' do
        before do
          bot_commit_on_branch
          MergeRequest.find(merge_request.id).reload_diff(service_account)
          project.repository.create_file(maintainer, 'NOTE.md', 'x', message: 'human edit', branch_name: branch)
        end

        def revert_last_commit
          project.repository.revert(maintainer, project.repository.commit(branch), branch, 'Revert "human edit"')
        end

        it "stays human-owned while the person's change remains" do
          expect(described_class.hold_reason(**args)).to eq(:human_owned)
        end

        it "is bot-owned again once a revert leaves exactly the bot's change", :aggregate_failures do
          revert_last_commit

          expect(project.repository.commit(branch).author_email).to eq(maintainer.commit_email_or_default)
          expect(described_class.hold_reason(**args)).to be_nil
        end

        it 'stays human-owned when the revert leaves another change behind' do
          revert_last_commit
          project.repository.create_file(maintainer, 'OTHER.md', 'y', message: 'another edit', branch_name: branch)

          expect(described_class.hold_reason(**args)).to eq(:human_owned)
        end
      end

      it 'stays human-owned after a revert when the bot never wrote a version', :aggregate_failures do
        project.repository.create_file(maintainer, 'NOTE.md', 'x', message: 'human edit', branch_name: branch)
        project.repository.revert(maintainer, project.repository.commit(branch), branch, 'Revert "human edit"')

        expect(project.repository).not_to receive(:get_patch_id)
        expect(described_class.hold_reason(**args)).to eq(:human_owned)
      end

      it 'compares email addresses case-insensitively' do
        bot_commit_on_branch(author_email: service_account.commit_email_or_default.upcase)

        expect(described_class.hold_reason(**args)).to be_nil
      end

      it 'treats a private-email bot commit as bot-owned after the service account is renamed' do
        bot_commit_on_branch(author_email: service_account.private_commit_email)
        service_account.update!(username: "#{service_account.username}-renamed")

        expect(described_class.hold_reason(**args)).to be_nil
      end

      it 'holds a private-email bot commit after the commit email hostname changes' do
        bot_commit_on_branch(author_email: service_account.private_commit_email)
        stub_application_setting(commit_email_hostname: 'new.example.com')

        expect(described_class.hold_reason(**args)).to eq(:human_owned)
      end

      it 'treats an address on another domain that starts with the account id as a person' do
        bot_commit_on_branch(author_email: "#{service_account.id}-ops@example.com")

        expect(described_class.hold_reason(**args)).to eq(:human_owned)
      end

      it 'treats a bot commit amended by a human as human-owned' do
        bot_commit_on_branch(committer: maintainer)

        expect(described_class.hold_reason(**args)).to eq(:human_owned)
      end

      it 'is not held when the branch is gone' do
        project.repository.delete_branch(branch)

        expect(described_class.hold_reason(**args)).to be_nil
      end

      it 'treats a missing target as a history it cannot check, and logs why', :aggregate_failures do
        bot_commit_on_branch
        merge_request.update_column(:target_branch, 'missing-target')

        allow(Gitlab::AppLogger).to receive(:info)
        expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
          cause: :target_missing, Labkit::Fields::GL_PROJECT_ID => project.id, merge_request_iid: merge_request.iid
        ))
        expect(described_class.hold_reason(**args)).to eq(:history_unchecked)
      end

      it 'treats a tip it cannot read as a history it cannot check, while the branch exists' do
        allow(project.repository).to receive(:commit).and_call_original
        allow(project.repository).to receive(:commit).with(branch).and_return(nil)

        expect(described_class.hold_reason(**args)).to eq(:history_unchecked)
      end

      it 'treats a Gitaly failure as a history it cannot check, without raising', :aggregate_failures do
        error = Gitlab::Git::CommandTimedOut.new('deadline exceeded')
        allow(project.repository).to receive(:merge_base).and_raise(error)

        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(error, project_id: project.id, merge_request_iid: merge_request.iid)
        expect(described_class.hold_reason(**args)).to eq(:history_unchecked)
      end

      context 'when the merge request targets another branch' do
        let(:target_branch) { 'stable' }

        before do
          project.repository.add_branch(maintainer, target_branch, project.default_branch)
          project.repository.create_file(maintainer, 'STABLE.md', 'x', message: 'stable only',
            branch_name: target_branch)
          project.repository.delete_branch(branch)
          project.repository.add_branch(service_account, branch, target_branch)
          bot_commit_on_branch
          merge_request.update!(target_branch: target_branch)
        end

        after do
          project.repository.delete_branch(target_branch)
        end

        # From the default branch, the person's commit on stable would be in the diff.
        it 'compares against that branch, not the default branch' do
          expect(described_class.hold_reason(**args)).to be_nil
        end
      end

      it 'treats a branch with no merge base as a history it cannot check, without raising' do
        allow(project.repository).to receive(:merge_base).and_return(nil)

        expect(described_class.hold_reason(**args)).to eq(:history_unchecked)
      end

      it 'treats 100 or more commits since the merge base as a history it cannot check' do
        allow(project.repository).to receive(:commits_between).with(anything, anything, limit: 100)
          .and_return(Array.new(100) { bot_commit_double })

        expect(described_class.hold_reason(**args)).to eq(:history_unchecked)
      end
    end

    context 'when only a fork has an open merge request from a branch of that name' do
      it 'is not held, because that merge request is not the remediation' do
        fork = fork_project(project, maintainer, repository: true)
        create(:merge_request, source_project: fork, target_project: project, source_branch: branch,
          target_branch: project.default_branch)
        project.repository.create_file(maintainer, 'NOTE.md', 'x', message: 'human edit', branch_name: branch)

        expect(described_class.hold_reason(**args)).to be_nil
      end
    end

    context 'without an open merge request' do
      it 'is never held, and reads no commits' do
        project.repository.create_file(maintainer, 'NOTE.md', 'x', message: 'human edit', branch_name: branch)

        expect(project.repository).not_to receive(:commit)
        expect(described_class.hold_reason(**args)).to be_nil
      end
    end
  end

  describe '.last_bot_version_created_at' do
    subject(:last_bot_version_created_at) do
      described_class.last_bot_version_created_at(merge_request: merge_request, service_account: service_account)
    end

    before do
      project.repository.add_branch(maintainer, branch, project.default_branch)
    end

    after do
      project.repository.delete_branch(branch) if project.repository.branch_exists?(branch)
    end

    let!(:merge_request) do
      create(:merge_request, source_project: project, source_branch: branch, target_branch: project.default_branch)
    end

    # @param user [User]
    # @return [MergeRequestDiff] the version the push recorded
    # @note Fresh records throughout, because a loaded merge request memoizes its source branch head.
    def push_and_record_version(user)
      project.repository.create_file(user, "#{SecureRandom.hex}.md", 'x', message: 'edit', branch_name: branch)
      MergeRequest.find(merge_request.id).reload_diff(user)
      MergeRequest.find(merge_request.id).merge_request_diff
    end

    it 'is nil when no version has a head commit the service account wrote' do
      push_and_record_version(maintainer)

      expect(last_bot_version_created_at).to be_nil
    end

    it 'is when the newest version the service account wrote was recorded' do
      bot_version = travel_to(1.minute.from_now) { push_and_record_version(service_account) }
      travel_to(2.minutes.from_now) { push_and_record_version(maintainer) }

      expect(last_bot_version_created_at).to eq(bot_version.created_at)
    end
  end

  describe '.writable?' do
    subject(:writable) { described_class.writable?(project: project, branch: branch, service_account: service_account) }

    before do
      stub_licensed_features(protected_refs_for_users: true)
      project.repository.add_branch(project.creator, branch, project.default_branch)
    end

    after do
      project.repository.delete_branch(branch) if project.repository.branch_exists?(branch)
    end

    it 'is writable when the branch is not protected' do
      expect(writable).to be(true)
    end

    context 'when the branch is protected by role' do
      before do
        create(:protected_branch, :developers_can_push, project: project, name: 'dependency-management/*',
          allow_force_push: true)
      end

      it 'is not writable, because a Guest cannot push to it' do
        expect(writable).to be(false)
      end
    end

    # Only the force-push check decides these: the account may push to the branch by name.
    context 'when the protected branch lets the service account push' do
      let(:allow_force_push) { false }
      let!(:protected_branch) do
        create(:protected_branch, project: project, name: 'dependency-management/*',
          authorize_user_to_push: service_account, allow_force_push: allow_force_push)
      end

      it 'is not writable without force push, because the refresh is a forced update' do
        expect(writable).to be(false)
      end

      context 'when the branch does not exist yet' do
        before do
          project.repository.delete_branch(branch)
        end

        it 'is writable, because creating it is not a forced update' do
          expect(writable).to be(true)
        end
      end

      context 'with force push allowed' do
        let(:allow_force_push) { true }

        it 'is writable' do
          expect(writable).to be(true)
        end

        context 'when a security policy blocks force push to the branch' do
          let_it_be(:policy_configuration) do
            create(:security_orchestration_policy_configuration, project: project,
              security_policy_management_project: create(:project, :small_repo))
          end

          let(:branch_name) { branch }

          include_context 'with approval security policy preventing force pushing'

          it 'is not writable, because the policy rejects the forced update' do
            expect(writable).to be(false)
          end

          context 'when security policies are not licensed' do
            before do
              stub_licensed_features(security_orchestration_policies: false)
            end

            it 'is writable, because the policy is not enforced' do
              expect(writable).to be(true)
            end
          end

          context 'when the policy covers another branch' do
            let(:branch_name) { 'main' }

            it 'is writable, because the policy does not apply to this branch' do
              expect(writable).to be(true)
            end
          end
        end
      end
    end
  end
end
