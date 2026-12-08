# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::TokenExchange::AuthorizationDetails::Repository, feature_category: :system_access do
  describe '.build' do
    let_it_be(:project) { create(:project) }

    it 'names the repository by its repository_uuid and its project path, and no project ID' do
      repository_uuid = SecureRandom.uuid
      # A fresh copy: the let_it_be project and its loaded repository record are frozen.
      fresh_project = Project.find(project.id)
      create(:project_repository, project: fresh_project, repository_uuid: repository_uuid)

      details = described_class.build(Project.find(project.id), %w[read write])

      expect(details).to eq(
        type: 'gitlab_repository',
        actions: %w[read write],
        repository_uuid: repository_uuid,
        gl_project_path: project.full_path
      )
    end

    it 'names nothing for a repository without a repository_uuid' do
      expect(described_class.build(project, %w[read])).to be_nil
    end
  end
end
