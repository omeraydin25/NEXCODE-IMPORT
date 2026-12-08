# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Git::BlobPairsDiffs, feature_category: :source_code_management do
  let(:mock_container) { instance_double(Project) }
  let(:git_repository) { instance_double(Gitlab::Git::Repository) }
  let(:repository) { instance_double(Repository, container: mock_container, raw_repository: git_repository) }
  let(:blob_pairs_service) { described_class.new(repository) }

  let(:diff_blobs) do
    [
      instance_double(::Gitlab::GitalyClient::DiffBlob, patch: 'diff1', over_patch_bytes_limit: false),
      instance_double(::Gitlab::GitalyClient::DiffBlob, patch: 'diff2', over_patch_bytes_limit: false),
      instance_double(::Gitlab::GitalyClient::DiffBlob,
        patch: "- Subproject commit sub_old\n+ Subproject commit sub_new", over_patch_bytes_limit: false)
    ]
  end

  let(:diff_refs) do
    Gitlab::Diff::DiffRefs.new(
      base_sha: "913c66a37b4a45b9769037c55c2d238bd0942d2e",
      head_sha: "874797c3a73b60d2187ed6e2fcabd289ff75171e"
    )
  end

  let(:changed_paths) do
    [
      Gitlab::Git::ChangedPath.new(
        status: :ADDED, path: "added_file.rb", old_path: '', old_mode: "0", new_mode: "100644",
        old_blob_id: '0000000000000000000000000000000000000000', new_blob_id: '470ad2fcf1e33798f1afc5781d08e60c40f51e7a'
      ),
      Gitlab::Git::ChangedPath.new(
        status: :RENAMED, path: "renamed_file.rb", old_path: 'original_file.rb', old_mode: "100644", new_mode: "100644",
        old_blob_id: '93e123ac8a3e6a0b600953d7598af629dec7b735', new_blob_id: '50b27c6518be44c42c4d87966ae2481ce895624c'
      ),
      Gitlab::Git::ChangedPath.new(
        status: :MODIFIED, path: "submodule", old_path: 'submodule', old_mode: "160000", new_mode: "160000",
        old_blob_id: 'sub_old', new_blob_id: 'sub_new'
      )
    ]
  end

  before do
    allow(git_repository).to receive_messages(
      find_changed_paths: changed_paths,
      diff_blobs: diff_blobs
    )
  end

  describe '#diffs_by_changed_paths' do
    it 'fetches changed paths and processes them' do
      expect(git_repository).to receive(:find_changed_paths).with(
        array_including(an_instance_of(Gitlab::Git::DiffTree)),
        hash_including(find_renames: true)
      ).and_return(changed_paths)

      expect do
        blob_pairs_service.diffs_by_changed_paths(diff_refs) { |diff_files| diff_files }
      end.not_to raise_error
    end

    it 'creates correct diff files' do
      expect(git_repository).to receive(:diff_blobs).with(
        an_instance_of(Array),
        patch_bytes_limit: Gitlab::Git::Diff.patch_hard_limit_bytes
      ).and_return(diff_blobs)

      blob_pairs_service.diffs_by_changed_paths(diff_refs) do |diff_files|
        expect(diff_files.length).to eq(3)
        expect(diff_files[0].diff.diff).to eq('diff1')
        expect(diff_files[1].diff.diff).to eq('diff2')
        expect(diff_files[2].diff.diff).to include("- Subproject commit sub_old")
        expect(diff_files[2].diff.diff).to include("+ Subproject commit sub_new")
      end
    end

    context 'when an offset is given' do
      it 'returns only one diff file and batch' do
        diff_files = []
        blob_pairs_service.diffs_by_changed_paths(diff_refs, 2, 10) do |batch|
          diff_files << batch
        end

        expect(diff_files.length).to eq(1)
        expect(diff_files.first.length).to eq(1)
      end
    end

    context 'when changed paths are not sorted' do
      let(:changed_paths) do
        %w[b.rb a.rb a/c.rb].map do |path|
          Gitlab::Git::ChangedPath.new(
            status: :MODIFIED, path: path, old_path: path, old_mode: "100644", new_mode: "100644",
            old_blob_id: '93e123ac8a3e6a0b600953d7598af629dec7b735',
            new_blob_id: '50b27c6518be44c42c4d87966ae2481ce895624c'
          )
        end
      end

      it 'returns diff files in the order of changed paths' do
        diff_files = []

        blob_pairs_service.diffs_by_changed_paths(diff_refs) do |batch|
          diff_files << batch
        end

        expect(diff_files.flatten.map(&:new_path)).to eq(%w[b.rb a.rb a/c.rb])
      end

      context 'when sorted is true' do
        it 'returns diff files sorted by path' do
          diff_files = []

          blob_pairs_service.diffs_by_changed_paths(diff_refs, sorted: true) do |batch|
            diff_files << batch
          end

          expect(diff_files.flatten.map(&:new_path)).to eq(%w[a/c.rb a.rb b.rb])
        end

        context 'when an offset is given' do
          it 'applies the offset to the sorted paths' do
            diff_files = []

            blob_pairs_service.diffs_by_changed_paths(diff_refs, 2, 10, sorted: true) do |batch|
              diff_files << batch
            end

            expect(diff_files.flatten.map(&:new_path)).to eq(%w[b.rb])
          end
        end
      end
    end

    context 'when submodule is deleted' do
      let(:changed_paths) do
        [
          Gitlab::Git::ChangedPath.new(
            status: :DELETED, path: "submodule", old_path: 'submodule', old_mode: "160000", new_mode: "0",
            old_blob_id: 'sub_old', new_blob_id: '0000000000000000000000000000000000000000'
          )
        ]
      end

      let(:diff_blobs) do
        [
          instance_double(::Gitlab::GitalyClient::DiffBlob, patch: "- Subproject commit sub_old",
            over_patch_bytes_limit: false)
        ]
      end

      before do
        allow(git_repository).to receive_messages(
          find_changed_paths: changed_paths,
          diff_blobs: diff_blobs
        )
      end

      it 'returns deleted submodule diffs' do
        diff_files = []

        blob_pairs_service.diffs_by_changed_paths(diff_refs) do |batch|
          diff_files << batch
        end

        submodule_diffs = diff_files.flatten.select { |f| f.new_path == 'submodule' }

        expect(submodule_diffs.count).to eq 1
        expect(submodule_diffs.first.diff.diff).to eq "- Subproject commit sub_old"
      end
    end

    context 'when a changed path keeps the same blob' do
      let(:old_blob_id) { '93e123ac8a3e6a0b600953d7598af629dec7b735' }
      let(:new_blob_id) { '50b27c6518be44c42c4d87966ae2481ce895624c' }

      let(:same_blob_paths) do
        [
          Gitlab::Git::ChangedPath.new(
            status: :RENAMED, path: 'renamed.rb', old_path: 'original.rb', old_mode: '100644', new_mode: '100644',
            old_blob_id: old_blob_id, new_blob_id: old_blob_id
          ),
          Gitlab::Git::ChangedPath.new(
            status: :MODIFIED, path: 'script.sh', old_path: 'script.sh', old_mode: '100644', new_mode: '100755',
            old_blob_id: old_blob_id, new_blob_id: old_blob_id
          )
        ]
      end

      let(:modified_path) do
        Gitlab::Git::ChangedPath.new(
          status: :MODIFIED, path: 'modified.rb', old_path: 'modified.rb', old_mode: '100644', new_mode: '100644',
          old_blob_id: old_blob_id, new_blob_id: new_blob_id
        )
      end

      let(:changed_paths) { same_blob_paths + [modified_path] }
      let(:diff_blobs) do
        [instance_double(::Gitlab::GitalyClient::DiffBlob, patch: 'diff1', over_patch_bytes_limit: false)]
      end

      it 'requests diffs only for paths whose blob changed', :aggregate_failures do
        expect(git_repository).to receive(:diff_blobs).with(
          [Gitaly::DiffBlobsRequest::BlobPair.new(left_blob: old_blob_id, right_blob: new_blob_id)],
          patch_bytes_limit: Gitlab::Git::Diff.patch_hard_limit_bytes
        ).and_return(diff_blobs)

        diff_files = []
        blob_pairs_service.diffs_by_changed_paths(diff_refs) { |batch| diff_files.concat(batch) }

        expect(diff_files.to_h { |diff_file| [diff_file.new_path, diff_file.diff.diff] })
          .to eq('renamed.rb' => '', 'script.sh' => '', 'modified.rb' => 'diff1')
      end

      context 'when no path in the batch changed its blob' do
        let(:changed_paths) { same_blob_paths }

        it 'returns empty diffs without calling DiffBlobs', :aggregate_failures do
          expect(git_repository).not_to receive(:diff_blobs)

          diff_files = []
          blob_pairs_service.diffs_by_changed_paths(diff_refs) { |batch| diff_files.concat(batch) }

          expect(diff_files.to_h { |diff_file| [diff_file.new_path, diff_file.diff.diff] })
            .to eq('renamed.rb' => '', 'script.sh' => '')
        end
      end
    end

    context 'with a Gitaly repository' do
      let_it_be(:project) do
        create(:project, :custom_repo,
          files: { 'original.txt' => "a\n", 'script.sh' => "echo\n", 'modified.rb' => "puts 1\n" })
      end

      let_it_be(:base_sha) { project.repository.commit.sha }
      let_it_be(:mixed_sha) do
        project.repository.commit_files(
          project.creator,
          branch_name: project.default_branch,
          message: 'Rename, chmod and modify',
          actions: [
            { action: :move, previous_path: 'original.txt', file_path: 'renamed.txt', infer_content: true },
            { action: :chmod, file_path: 'script.sh', execute_filemode: true },
            { action: :update, file_path: 'modified.rb', content: "puts 2\n" }
          ]
        )
      end

      let_it_be(:rename_only_sha) do
        project.repository.commit_files(
          project.creator,
          branch_name: project.default_branch,
          message: 'Rename only',
          actions: [{ action: :move, previous_path: 'renamed.txt', file_path: 'moved.txt', infer_content: true }]
        )
      end

      def diff_files_between(base, head)
        diff_refs = Gitlab::Diff::DiffRefs.new(base_sha: base, head_sha: head)
        diff_files = []

        described_class.new(project.repository).diffs_by_changed_paths(diff_refs) do |batch|
          diff_files.concat(batch)
        end

        diff_files.index_by(&:new_path)
      end

      it 'returns renames and mode changes alongside content changes', :aggregate_failures do
        diff_files = diff_files_between(base_sha, mixed_sha)

        expect(diff_files.keys).to match_array(%w[renamed.txt script.sh modified.rb])
        expect(diff_files['renamed.txt']).to have_attributes(renamed_file?: true, old_path: 'original.txt')
        expect(diff_files['renamed.txt'].diff.diff).to eq('')
        expect(diff_files['script.sh'].b_mode).to eq('100755')
        expect(diff_files['script.sh'].diff.diff).to eq('')
        expect(diff_files['modified.rb'].diff.diff).to include('+puts 2')
      end

      it 'returns the files of a root commit', :aggregate_failures do
        root_commit = project.repository.commits(base_sha, limit: 10).find { |commit| commit.parent_ids.empty? }
        root_diff_refs = root_commit.diff_refs
        diff_files = diff_files_between(root_diff_refs.base_sha, root_diff_refs.head_sha)

        expect(Gitlab::Git.blank_ref?(root_diff_refs.base_sha)).to be(true)
        expect(diff_files.keys).to eq(root_commit.raw_diffs.map(&:new_path))
        expect(diff_files.keys).not_to be_empty
      end

      it 'returns a batch that only contains a rename', :aggregate_failures do
        diff_files = diff_files_between(mixed_sha, rename_only_sha)

        expect(diff_files.keys).to eq(%w[moved.txt])
        expect(diff_files['moved.txt']).to have_attributes(renamed_file?: true, old_path: 'renamed.txt')
        expect(diff_files['moved.txt'].diff.diff).to eq('')
      end
    end
  end
end
