# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::AutomaticBypassCommitsChecker, feature_category: :security_policy_management do
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:service_account) { create(:user, :service_account) }
  let_it_be(:human) { create(:user) }

  let(:user) { service_account }
  let(:commit_signers) { [user, user] }
  let(:commits) do
    commit_signers.map do |signer|
      signature = instance_double(CommitSignatures::GpgSignature,
        verified_committer?: signer.present?, verified?: true, signed_by_user: signer)

      instance_double(Commit, signature: signature)
    end
  end

  let(:merge_request) { create(:merge_request, source_project: project, author: user) }

  let(:checker) { described_class.new(merge_request: merge_request, user: user) }

  before do
    allow(merge_request).to receive(:commits).with(load_from_gitaly: true).and_return(commits)
  end

  describe '#signed_by_user?' do
    subject(:signed_by_user) { checker.signed_by_user? }

    context 'when every commit is signed by the user' do
      it { is_expected.to be(true) }

      it 'loads the commits from Gitaly once' do
        expect(merge_request).to receive(:commits).with(load_from_gitaly: true).once.and_return(commits)

        checker.signed_by_user?
        checker.commit_not_signed_by_user
      end
    end

    context 'when a commit is not signed with a verified signature' do
      let(:commit_signers) { [user, nil] }

      it { is_expected.to be(false) }
    end

    context 'when a commit has no signature' do
      let(:commits) { [instance_double(Commit, signature: nil)] }

      it { is_expected.to be(false) }
    end

    context 'when a commit is signed by another user' do
      let(:commit_signers) { [user, human] }

      it { is_expected.to be(false) }
    end

    context 'when the diff has no commits' do
      let(:commit_signers) { [] }

      it { is_expected.to be(false) }
    end

    context 'when the diff has more commits than the limit' do
      before do
        stub_const("#{described_class}::MAX_COMMITS", 1)
        merge_request.merge_request_diff.update_column(:commits_count, 2)
      end

      it { is_expected.to be(false) }

      it 'does not load commits from Gitaly' do
        expect(merge_request).not_to receive(:commits)

        signed_by_user
      end
    end

    context 'when the diff has exactly the limit of commits' do
      before do
        stub_const("#{described_class}::MAX_COMMITS", 2)
        merge_request.merge_request_diff.update_column(:commits_count, 2)
      end

      it { is_expected.to be(true) }
    end

    context 'with a real GPG-signed commit' do
      # The commit's committer email is GpgHelpers::User1.emails.first.
      let_it_be(:signing_service_account) { create(:user, :service_account, email: GpgHelpers::User1.emails.first) }

      let(:user) { signing_service_account }
      let(:merge_request) do
        create(:merge_request, source_project: project, author: user,
          source_branch: 'auto-bypass-signed', target_branch: 'auto-bypass-base')
      end

      before_all do
        # The source branch adds a single commit, signed by GpgHelpers::User1.
        project.repository.create_branch('auto-bypass-signed', GpgHelpers::SIGNED_AND_AUTHORED_SHA)
        project.repository.create_branch('auto-bypass-base', '5d4a1cbaeaa11e886e055f546b23c973b9f0fbda')
      end

      before do
        allow(merge_request).to receive(:commits).and_call_original
      end

      context 'when the signing key belongs to the user' do
        before do
          create(:gpg_key, key: GpgHelpers::User1.public_key, user: signing_service_account)
        end

        it 'is true' do
          expect(merge_request.commits(load_from_gitaly: true).map(&:id))
            .to contain_exactly(GpgHelpers::SIGNED_AND_AUTHORED_SHA)

          expect(signed_by_user).to be(true)
        end
      end

      context 'when the user has no matching signing key' do
        it { is_expected.to be(false) }
      end

      context "when the user owns the signing key but the commit's committer email belongs to another user" do
        let_it_be(:other_service_account) { create(:user, :service_account) }

        let(:user) { other_service_account }

        before do
          create(:gpg_key, key: GpgHelpers::User1.public_key, user: other_service_account)
        end

        it { is_expected.to be(false) }
      end

      context 'with an SSH signature stubbed on the commit' do
        let_it_be(:other_service_account) { create(:user, :service_account) }

        let(:commit) { project.commit(GpgHelpers::SIGNED_AND_AUTHORED_SHA) }

        before do
          # Like a real Gitaly or certificate signature, the signing key belongs to no user.
          signature = build(:ssh_signature, project: project, commit_sha: commit.sha, key: nil, user: nil,
            committer_email: commit.committer_email, verification_status: verification_status)

          allow(commit).to receive(:signature).and_return(signature)
          allow(merge_request).to receive(:commits).with(load_from_gitaly: true).and_return([commit])
        end

        context 'when GitLab signed the commit on behalf of the user' do
          let(:verification_status) { :verified_system }

          it { is_expected.to be(true) }

          context "when the commit's committer email belongs to another user" do
            let(:user) { other_service_account }

            it { is_expected.to be(false) }
          end
        end

        context "when the commit is signed with a certificate from the group's SSH certificate authority" do
          let(:verification_status) { :verified_ca }

          it { is_expected.to be(true) }

          context "when the commit's committer email belongs to another user" do
            let(:user) { other_service_account }

            it { is_expected.to be(false) }
          end
        end

        context 'when the signature is not verified' do
          let(:verification_status) { :unverified }

          it { is_expected.to be(false) }
        end
      end
    end
  end

  describe '#commit_not_signed_by_user' do
    subject(:commit_not_signed_by_user) { checker.commit_not_signed_by_user }

    context 'when every commit is signed by the user' do
      it { is_expected.to be_nil }
    end

    context 'when a commit is signed by another user' do
      let(:commit_signers) { [user, human] }

      it { is_expected.to eq(commits.last) }
    end
  end
end
