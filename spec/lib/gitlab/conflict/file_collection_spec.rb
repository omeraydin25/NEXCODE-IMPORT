# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Conflict::FileCollection do
  include ProjectForksHelper

  let(:merge_request) { create(:merge_request, source_branch: 'conflict-resolvable', target_branch: 'conflict-start') }
  let(:allow_tree_conflicts) { false }
  let(:skip_content) { false }

  let(:file_collection) do
    described_class.new(
      merge_request,
      allow_tree_conflicts: allow_tree_conflicts,
      skip_content: skip_content
    )
  end

  describe '#initialize' do
    where(missing_head: %i[source_branch_head target_branch_head])

    with_them do
      it 'raises ConflictSideMissing when the branch head cannot be loaded' do
        allow(merge_request).to receive(missing_head).and_return(nil)

        expect { file_collection }.to raise_error(Gitlab::Git::Conflict::Resolver::ConflictSideMissing)
      end
    end
  end

  describe '#files' do
    let(:conflict_files) { [instance_double(Gitlab::Conflict::File, path: 'file.md')] }
    let(:git_conflict_files) { [instance_double(Gitlab::Git::Conflict::File, path: 'file.md')] }
    let(:resolver) { instance_double(Gitlab::Git::Conflict::Resolver, conflicts: git_conflict_files) }

    it 'returns an array of Conflict::Files' do
      expect(file_collection.files).to all(be_an_instance_of(Gitlab::Conflict::File))
    end

    it 'returns conflict files' do
      expect(Gitlab::Git::Conflict::Resolver)
        .to receive(:new)
        .with(
          merge_request.source_project.repository.raw,
          merge_request.source_branch_head.raw.id,
          merge_request.target_branch_head.raw.id,
          allow_tree_conflicts: false,
          skip_content: false
        )
        .and_return(resolver)

      expect(file_collection.files.map(&:path)).to eq(conflict_files.map(&:path))
    end

    context 'when allow_tree_conflicts is set to true' do
      let(:allow_tree_conflicts) { true }

      it 'returns conflict files with allow_tree_conflicts as true' do
        expect(Gitlab::Git::Conflict::Resolver)
          .to receive(:new)
          .with(
            merge_request.source_project.repository.raw,
            merge_request.source_branch_head.raw.id,
            merge_request.target_branch_head.raw.id,
            allow_tree_conflicts: true,
            skip_content: false
          )
          .and_return(resolver)

        expect(file_collection.files.map(&:path)).to eq(conflict_files.map(&:path))
      end
    end

    context 'when skip_content is set to true' do
      let(:skip_content) { true }

      it 'returns conflict files with skip_content as true' do
        expect(Gitlab::Git::Conflict::Resolver)
          .to receive(:new)
          .with(
            merge_request.source_project.repository.raw,
            merge_request.source_branch_head.raw.id,
            merge_request.target_branch_head.raw.id,
            allow_tree_conflicts: false,
            skip_content: true
          )
          .and_return(resolver)

        expect(file_collection.files.map(&:path)).to eq(conflict_files.map(&:path))
      end
    end
  end

  describe '#cache' do
    it 'specifies a custom namespace with the merge request commit ids' do
      our_commit = merge_request.source_branch_head.raw
      their_commit = merge_request.target_branch_head.raw
      custom_namespace = "#{our_commit.id}:#{their_commit.id}"

      expect(file_collection.send(:cache).namespace).to include(custom_namespace)
    end
  end

  describe '#can_be_resolved_in_ui?' do
    it 'returns true if conflicts for this collection can be resolved in the UI' do
      expect(file_collection.can_be_resolved_in_ui?).to be true
    end

    it "returns false if conflicts for this collection can't be resolved in the UI" do
      expect(file_collection).to receive(:files).and_raise(Gitlab::Git::Conflict::Resolver::ConflictSideMissing)

      expect(file_collection.can_be_resolved_in_ui?).to be false
    end

    context 'when Gitaly is unavailable' do
      def raise_command_error_with_cause(grpc_error)
        raise grpc_error
      rescue StandardError
        raise Gitlab::Git::CommandError, grpc_error.message
      end

      it 'propagates Gitlab::Git::CommandError for GRPC::Unavailable' do
        grpc_error = GRPC::Unavailable.new('Gitaly unavailable')

        expect(file_collection).to receive(:files) { raise_command_error_with_cause(grpc_error) }

        expect { file_collection.can_be_resolved_in_ui? }.to raise_error(Gitlab::Git::CommandError)
      end

      it 'propagates Gitlab::Git::CommandError for GRPC::DeadlineExceeded' do
        grpc_error = GRPC::DeadlineExceeded.new('Gitaly timeout')

        expect(file_collection).to receive(:files) { raise_command_error_with_cause(grpc_error) }

        expect { file_collection.can_be_resolved_in_ui? }.to raise_error(Gitlab::Git::CommandError)
      end
    end

    context 'when ref is missing (not Gitaly unavailability)' do
      def raise_command_error_with_cause(grpc_error)
        raise grpc_error
      rescue StandardError
        raise Gitlab::Git::CommandError, grpc_error.message
      end

      it 'returns false for GRPC::Unknown (missing ref)' do
        grpc_error = GRPC::Unknown.new('reference not found')

        expect(file_collection).to receive(:files) { raise_command_error_with_cause(grpc_error) }

        expect(file_collection.can_be_resolved_in_ui?).to be false
      end

      it 'returns false for CommandError without GRPC cause' do
        expect(file_collection).to receive(:files).and_raise(Gitlab::Git::CommandError, 'some error')

        expect(file_collection.can_be_resolved_in_ui?).to be false
      end
    end

    it 'caches the result' do
      expect(file_collection).to receive(:files).twice.and_call_original

      expect(file_collection.can_be_resolved_in_ui?).to be true

      expect(file_collection).not_to receive(:files)

      expect(file_collection.can_be_resolved_in_ui?).to be true
    end
  end

  describe '#resolve' do
    let(:user) { merge_request.author }

    def expect_resolve_conflicts_with(sign:)
      expect(file_collection.resolver).to receive(:resolve_conflicts).with(
        merge_request.source_project.repository.raw,
        kind_of(Gitlab::Git::Conflict::Resolution),
        source_branch: merge_request.source_branch,
        target_branch: merge_request.target_branch,
        sign: sign
      )
    end

    where(:sign_commits) { [true, false] }

    with_them do
      it 'signs the commit according to the source repository setting' do
        allow(merge_request.source_project.repository).to receive(:sign_commits?).and_return(sign_commits)

        expect_resolve_conflicts_with(sign: sign_commits)

        file_collection.resolve(user, 'Resolve conflicts', [])
      end
    end

    context 'when the source and target projects differ' do
      let(:target_project) { create(:project, :repository) }

      let(:merge_request) do
        create(:merge_request,
          source_project: fork_project(target_project, nil, repository: true),
          target_project: target_project,
          source_branch: 'conflict-resolvable',
          target_branch: 'conflict-start')
      end

      it 'uses the source repository setting' do
        allow(merge_request.target_project.repository).to receive(:sign_commits?).and_return(true)
        allow(merge_request.source_project.repository).to receive(:sign_commits?).and_return(false)

        expect_resolve_conflicts_with(sign: false)

        file_collection.resolve(user, 'Resolve conflicts', [])
      end
    end
  end

  describe '#default_commit_message' do
    it 'matches the format of the git CLI commit message' do
      expect(file_collection.default_commit_message).to eq(<<TEXT.chomp)
Merge branch 'conflict-start' into 'conflict-resolvable'

# Conflicts:
#   files/ruby/popen.rb
#   files/ruby/regex.rb
TEXT
    end
  end
end
