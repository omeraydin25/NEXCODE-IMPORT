# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project factory', feature_category: :source_code_management do
  describe ':small_repo trait' do
    shared_examples 'a commit by project.creator' do |files|
      it 'commits the files through Gitaly as project.creator instead of cloning the seed', :aggregate_failures do
        files.each { |path, content| expect(project.repository.blob_at('HEAD', path).data).to eq(content) }
        expect(project.commit.author_email).to eq(project.creator.commit_email_or_default)
      end
    end

    context 'with the default file' do
      it 'clones the seed bundle on the default branch', :aggregate_failures do
        expect(TestEnv).to receive(:small_repo_bundle_path).with('master').and_call_original

        project = create(:project, :small_repo)

        expect(project.repository.blob_at('HEAD', 'test.txt').data).to eq('test')
        expect(project.commit.author_email).to eq(TestEnv::SMALL_REPO_AUTHOR_EMAIL)
        expect(project.repository.root_ref).to eq('master')
      end

      it 'uses the group default branch name' do
        group = create(:group)
        group.namespace_settings.update!(default_branch_name: 'main')

        expect(TestEnv).to receive(:small_repo_bundle_path).with('main').and_call_original

        expect(create(:project, :small_repo, group: group).repository.root_ref).to eq('main')
      end
    end

    context 'with a files override' do
      it_behaves_like 'a commit by project.creator', { 'other.txt' => 'other' } do
        let_it_be(:project) { create(:project, :small_repo, files: { 'other.txt' => 'other' }) }
      end
    end

    context 'with commit_as_creator' do
      it_behaves_like 'a commit by project.creator', { 'test.txt' => 'test' } do
        let_it_be(:project) { create(:project, :small_repo, commit_as_creator: true) }
      end
    end

    context 'with the SHA-256 object format' do
      it_behaves_like 'a commit by project.creator', { 'test.txt' => 'test' } do
        let_it_be(:project) { create(:project, :small_repo, object_format: Repository::FORMAT_SHA256) }
      end
    end
  end
end
