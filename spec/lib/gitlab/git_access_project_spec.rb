# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::GitAccessProject do
  include ProjectForksHelper

  let_it_be_with_reload(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository) }

  let(:container) { project }
  let(:actor) { user }
  let(:project_path) { project.path }
  let(:namespace_path) { project&.namespace&.path }
  let(:repository_path) { "#{namespace_path}/#{project_path}.git" }
  let(:protocol) { 'ssh' }
  let(:authentication_abilities) { %i[read_project download_code push_code] }
  let(:changes) { Gitlab::GitAccess::ANY }
  let(:push_access_check) { access.check('git-receive-pack', changes) }
  let(:pull_access_check) { access.check('git-upload-pack', changes) }
  let(:supports_pending_repository_creation) { false }
  let(:access) do
    described_class.new(actor, container, protocol,
      authentication_abilities: authentication_abilities,
      repository_path: repository_path,
      supports_pending_repository_creation: supports_pending_repository_creation)
  end

  describe '#check_namespace!' do
    context 'when namespace is nil' do
      let(:namespace_path) { nil }

      it 'does not allow push and pull access' do
        aggregate_failures do
          expect { push_access_check }.to raise_namespace_not_found
          expect { pull_access_check }.to raise_namespace_not_found
        end
      end
    end
  end

  describe '#check_project_accessibility!' do
    context 'when the project is nil' do
      let(:container) { nil }
      let(:project_path) { "new-project" }

      context 'when user is allowed to create project in namespace' do
        let(:namespace_path) { user.namespace.path }

        it 'blocks pull access with "not found"' do
          expect { pull_access_check }.to raise_not_found
        end

        it 'allows push access' do
          expect { push_access_check }.not_to raise_error
        end
      end

      context 'when user is not allowed to create project in namespace' do
        let(:user2) { create(:user) }
        let(:namespace_path) { user2.namespace.path }

        it 'blocks push and pull with "not found"' do
          aggregate_failures do
            expect { pull_access_check }.to raise_not_found
            expect { push_access_check }.to raise_not_found
          end
        end
      end
    end
  end

  describe '#ensure_project_on_push!' do
    before do
      allow(access).to receive(:changes).and_return(changes)
    end

    shared_examples 'no project is created' do
      let(:raise_specific_error) { raise_not_found }
      let(:action) { push_access_check }

      it 'does not create a new project' do
        expect { action }
          .to raise_specific_error
          .and not_change { Project.count }
      end
    end

    context 'when push' do
      let(:cmd) { 'git-receive-pack' }

      context 'when project does not exist' do
        let(:project_path) { "nonexistent" }
        let(:container) { nil }

        context 'when changes is _any' do
          let(:changes) { Gitlab::GitAccess::ANY }

          context 'when authentication abilities include push code' do
            let(:authentication_abilities) { [:push_code] }

            context 'when user can create project in namespace' do
              let(:namespace_path) { user.namespace.path }

              it 'creates a new project in the correct namespace' do
                expect { push_access_check }
                  .to change { Project.count }.by(1)
                  .and change { Project.where(namespace: user.namespace, name: project_path).count }.by(1)
              end

              context 'when the namespace organization is in maintenance' do
                let_it_be_with_reload(:maintenance_org) { create(:organization, owners: user) }

                before do
                  user.namespace.update!(organization: maintenance_org)
                  maintenance_org.start_maintenance(maintenance_reason: 'migration')
                  maintenance_org.confirm_maintenance
                end

                it_behaves_like 'no project is created' do
                  let(:raise_specific_error) do
                    raise_error(
                      Gitlab::GitAccess::ForbiddenError,
                      'This organization is temporarily unavailable due to maintenance.'
                    )
                  end
                end
              end
            end

            context 'when namespace is blank' do
              let(:repository_path) { 'project.git' }

              it_behaves_like 'no project is created' do
                let(:raise_specific_error) { raise_namespace_not_found }
              end
            end

            context 'when namespace does not exist' do
              let(:namespace_path) { 'unknown' }

              it_behaves_like 'no project is created'
            end

            context 'when user cannot create project in namespace' do
              let(:user2) { create(:user) }
              let(:namespace_path) { user2.namespace.path }

              it_behaves_like 'no project is created'
            end
          end

          context 'when authentication abilities do not include push code' do
            let(:authentication_abilities) { [] }

            context 'when user can create project in namespace' do
              let(:namespace_path) { user.namespace.path }

              it_behaves_like 'no project is created' do
                let(:raise_specific_error) { raise_forbidden }
              end
            end
          end
        end

        context 'when check contains actual changes' do
          let(:changes) do
            "#{Gitlab::Git::SHA1_BLANK_SHA} 570e7b2abdd848b95f2f578043fc23bd6f6fd24d refs/heads/new_branch"
          end

          it_behaves_like 'no project is created'
        end
      end

      context 'when project exists' do
        let(:changes) { Gitlab::GitAccess::ANY }
        let!(:container) { project }

        it_behaves_like 'no project is created'
      end

      context 'when deploy key is used' do
        let(:key) { create(:deploy_key, user: user) }
        let(:actor) { key }
        let(:project_path) { "nonexistent" }
        let(:container) { nil }
        let(:namespace_path) { user.namespace.path }
        let(:changes) { Gitlab::GitAccess::ANY }

        it_behaves_like 'no project is created'
      end
    end

    context 'when pull' do
      let(:cmd) { 'git-upload-pack' }
      let(:changes) { Gitlab::GitAccess::ANY }

      context 'when project does not exist' do
        let(:project_path) { "new-project" }
        let(:namespace_path) { user.namespace.path }
        let(:container) { nil }

        it_behaves_like 'no project is created' do
          let(:action)  { pull_access_check }
        end
      end
    end

    context 'with deferred repository creation' do
      let(:protocol) { 'http' }
      let(:supports_pending_repository_creation) { true }
      let(:project_path) { "deferred-repo-project" }
      let(:container) { nil }
      let(:namespace_path) { user.namespace.path }
      let(:changes) { Gitlab::GitAccess::ANY }
      let(:authentication_abilities) { [:push_code] }

      shared_examples 'creates the repository eagerly' do
        it 'creates the repository eagerly', :aggregate_failures do
          expect { push_access_check }.to change { Project.count }.by(1)

          created_project = Project.find_by(path: project_path)
          expect(created_project.repository_exists?).to be(true)
          expect(created_project.repository.object_format).to eq(Repository::FORMAT_SHA1)
          expect(access.pending_repository_creation?).to be(false)
        end
      end

      it 'creates a project without a repository and reports it pending', :aggregate_failures do
        expect { push_access_check }.to change { Project.count }.by(1)

        expect(Project.find_by(path: project_path).repository_exists?).to be(false)
        expect(access.pending_repository_creation?).to be(true)
      end

      context 'when the flag is enabled only for the root namespace' do
        before do
          stub_feature_flags(deferred_repository_creation_for_push: user.namespace)
        end

        it 'defers repository creation' do
          push_access_check

          expect(access.pending_repository_creation?).to be(true)
        end
      end

      context 'when the flag is enabled only for another namespace' do
        before do
          stub_feature_flags(deferred_repository_creation_for_push: create(:group))
        end

        it_behaves_like 'creates the repository eagerly'
      end

      context 'when the caller cannot create the repository' do
        let(:protocol) { 'ssh' }
        let(:supports_pending_repository_creation) { false }

        it_behaves_like 'creates the repository eagerly'
      end

      context 'when feature flag is disabled' do
        before do
          stub_feature_flags(deferred_repository_creation_for_push: false)
        end

        it_behaves_like 'creates the repository eagerly'
      end

      context 'when SHA-256 repositories are not supported' do
        before do
          stub_feature_flags(support_sha256_repositories: false)
        end

        it_behaves_like 'creates the repository eagerly'
      end

      context 'when the project has a repository' do
        let(:container) { project }
        let(:project_path) { project.path }
        let(:namespace_path) { project.namespace.path }
        let(:authentication_abilities) { %i[read_project download_code push_code] }

        before_all do
          project.add_developer(user)
        end

        it 'is not pending and does not raise', :aggregate_failures do
          expect { push_access_check }.not_to raise_error
          expect(access.pending_repository_creation?).to be(false)
        end
      end

      context 'when project exists without repository' do
        let(:project_without_repo) { create(:project, namespace: user.namespace) }

        let(:authentication_abilities) { %i[read_project download_code push_code] }
        let(:container) { project_without_repo }
        let(:project_path) { container.path }
        let(:namespace_path) { container.namespace.path }

        it 'reports pending repository creation, reporting false before the check', :aggregate_failures do
          expect(access.pending_repository_creation?).to be(false)

          push_access_check

          expect(access.pending_repository_creation?).to be(true)
        end

        it 'evaluates the deferral flag once per check' do
          allow(Feature).to receive(:enabled?).and_call_original
          expect(Feature).to receive(:enabled?)
            .with(:deferred_repository_creation_for_push, anything).once.and_call_original

          push_access_check
        end

        context 'when the project is in a subgroup' do
          let_it_be(:group) { create(:group) }
          let_it_be(:subgroup) { create(:group, parent: group) }
          let(:project_without_repo) { create(:project, namespace: subgroup, creator: user) }

          let(:container) { project_without_repo }
          let(:namespace_path) { subgroup.full_path }

          before_all do
            group.add_owner(user)
          end

          before do
            stub_feature_flags(deferred_repository_creation_for_push: group)
          end

          it 'uses the root namespace as the flag actor' do
            push_access_check

            expect(access.pending_repository_creation?).to be(true)
          end
        end

        shared_examples 'creates the missing repository' do
          it 'creates the repository instead of failing', :aggregate_failures do
            expect { push_access_check }.not_to raise_error

            expect(container.reload.repository_exists?).to be(true)
            expect(container.project_repository).to be_present
            expect(access.pending_repository_creation?).to be(false)
          end
        end

        context 'when the caller cannot create the repository' do
          let(:protocol) { 'ssh' }
          let(:supports_pending_repository_creation) { false }

          it_behaves_like 'creates the missing repository'

          it 'accepts a repository created concurrently' do
            created = false
            allow(container).to receive(:create_repository) do
              created = true
              false
            end
            allow(container.repository.raw_repository).to receive(:exists?) { created }

            expect { push_access_check }.not_to raise_error
          end

          it 'raises CreationError when the repository still does not exist' do
            allow(container).to receive(:create_repository).and_return(false)

            expect { push_access_check }.to raise_error(Gitlab::GitAccessProject::CreationError)
          end
        end

        context 'when the project used up the personal project limit of the creator' do
          before do
            container
            user.update!(projects_limit: user.personal_projects.count)
          end

          it 'still reports pending repository creation', :aggregate_failures do
            expect(Ability.allowed?(user, :create_projects, container.namespace)).to be(false)

            push_access_check

            expect(access.pending_repository_creation?).to be(true)
          end

          context 'when the caller cannot create the repository' do
            let(:protocol) { 'ssh' }
            let(:supports_pending_repository_creation) { false }

            it_behaves_like 'creates the missing repository'
          end
        end

        context 'when the user cannot push' do
          let(:protocol) { 'ssh' }
          let(:supports_pending_repository_creation) { false }
          let(:container) { create(:project, :public) }

          it 'does not create the repository' do
            expect { push_access_check }.to raise_error(Gitlab::GitAccess::NotFoundError)

            expect(container.reload.repository_exists?).to be(false)
          end
        end

        context 'when the project is in a group' do
          let_it_be_with_refind(:group) do
            create(:group, project_creation_level: Gitlab::Access::DEVELOPER_PROJECT_ACCESS)
          end

          let_it_be(:other_developer) { create(:user) }

          let(:creator) { user }
          let(:container) { create(:project, namespace: group, creator: creator) }
          let(:protocol) { 'ssh' }
          let(:supports_pending_repository_creation) { false }

          before_all do
            group.add_developer(user)
            group.add_developer(other_developer)
          end

          shared_examples 'does not create the missing repository' do
            it 'raises NotFoundError', :aggregate_failures do
              expect { push_access_check }
                .to raise_error(Gitlab::GitAccess::NotFoundError, 'A repository for this project does not exist yet.')

              expect(container.reload.repository_exists?).to be(false)
              expect(access.pending_repository_creation?).to be(false)
            end
          end

          context 'when a Developer who created the project pushes' do
            it_behaves_like 'creates the missing repository'
          end

          context 'when a Developer who did not create the project pushes' do
            let(:creator) { other_developer }

            it_behaves_like 'does not create the missing repository'

            context 'when the caller can create the repository' do
              let(:supports_pending_repository_creation) { true }

              it_behaves_like 'does not create the missing repository'
            end
          end

          context 'when the creator can no longer create projects in the namespace' do
            before do
              group.update!(project_creation_level: Gitlab::Access::MAINTAINER_PROJECT_ACCESS)
            end

            it_behaves_like 'does not create the missing repository'

            context 'when the creator is a Maintainer of the project' do
              before do
                container.add_maintainer(user)
              end

              it_behaves_like 'creates the missing repository'
            end
          end

          context 'when a write deploy key is used' do
            let(:actor) { create(:deploy_key, user: user) }

            before do
              create(:deploy_keys_project, :write_access, project: container, deploy_key: actor)
            end

            it_behaves_like 'does not create the missing repository'
          end

          context 'when a CI job token is used' do
            let(:authentication_abilities) { %i[read_project build_download_code build_push_code] }

            it_behaves_like 'does not create the missing repository'
          end
        end

        context 'when pulling' do
          it 'raises NotFoundError' do
            expect { pull_access_check }.to raise_error(Gitlab::GitAccess::NotFoundError)
          end
        end

        context 'when feature flag is disabled' do
          before do
            stub_feature_flags(deferred_repository_creation_for_push: false)
          end

          it_behaves_like 'creates the missing repository'
        end

        context 'when SHA-256 repositories are not supported' do
          before do
            stub_feature_flags(support_sha256_repositories: false)
          end

          it_behaves_like 'creates the missing repository'
        end

        context 'when the project_repository record exists' do
          let(:container) { create(:project, namespace: user.namespace) }

          before do
            container.create_project_repository!(
              shard_name: container.repository_storage,
              disk_path: container.disk_path
            )
          end

          it 'raises NotFoundError' do
            expect { push_access_check }.to raise_error(Gitlab::GitAccess::NotFoundError)
            expect(access.pending_repository_creation?).to be(false)
          end
        end

        context 'when the repository is created by another flow' do
          where(:attributes) do
            [
              [{ import_status: :scheduled }],
              [{ import_status: :started }],
              [{ import_status: :failed }],
              [{ import_type: 'github', import_url: 'https://example.com/repo.git' }],
              [{ pending_delete: true }]
            ]
          end

          with_them do
            let(:container) { create(:project, namespace: user.namespace, **attributes) }

            it 'raises NotFoundError' do
              expect { push_access_check }.to raise_error(Gitlab::GitAccess::NotFoundError)
              expect(access.pending_repository_creation?).to be(false)
            end
          end
        end

        context 'when the project is a fork whose repository is not created yet' do
          let(:container) do
            fork_project(create(:project, :public), user, namespace: user.namespace).tap do |fork|
              fork.import_state&.destroy!
            end
          end

          it 'raises NotFoundError' do
            expect { push_access_check }.to raise_error(Gitlab::GitAccess::NotFoundError)
            expect(access.pending_repository_creation?).to be(false)
          end
        end
      end
    end
  end

  def raise_not_found
    raise_error(Gitlab::GitAccess::NotFoundError, Gitlab::GitAccess::ERROR_MESSAGES[:project_not_found])
  end

  def raise_forbidden
    raise_error(Gitlab::GitAccess::ForbiddenError)
  end

  def raise_namespace_not_found
    raise_error(Gitlab::GitAccess::NotFoundError, described_class::ERROR_MESSAGES[:namespace_not_found])
  end
end
