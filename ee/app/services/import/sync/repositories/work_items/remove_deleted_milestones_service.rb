# frozen_string_literal: true

module Import
  module Sync
    module Repositories
      module WorkItems
        # Removes a project milestone deleted on GitHub. Mirrors GitHub's own documented behavior: the
        # milestone disappears, and the issues/merge requests that pointed to it keep existing with the
        # association cleared (the issues/merge_requests foreign keys are ON DELETE SET NULL). Group
        # milestones are never touched; GitHub sync only ever creates project milestones, and this
        # service only ever looks at project.milestones.
        #
        # A plain destroy, not Milestones::DestroyService, is used: that service's extra steps (firing
        # milestone_hooks webhooks, publishing WorkItems::BulkUpdatedEvent, logging a "destroyed"
        # activity event) all require a current_user to attribute the change to, and sync writes are not
        # attributed to a user, consistent with the rest of GitHub sync never firing native GitLab
        # webhooks or activity events for its own writes. Two cascades still apply because they are
        # defined on Milestone itself, not in the service: the milestone's own activity-feed Events
        # (has_many :events, as: :target, dependent: :delete_all) and any board List scoped to this
        # milestone (milestone_id foreign key is ON DELETE CASCADE) are removed along with it.
        #
        # Unlike releases (matched only through Import::Sync::ExternalObject mappings), milestones are
        # matched by iid alone, so a milestone's own row can never say whether GitHub created it. A
        # milestone is only ever destroyed once MilestoneFinder#seen_from_provider? confirms some earlier
        # pass actually saw its number on GitHub; one made natively in GitLab, which no pass has ever
        # listed, is left alone even if GitHub's client.milestone lookup 404s for its number.
        class RemoveDeletedMilestonesService
          def initialize(repository, client:, lease_context:)
            @repository = repository
            @project = repository.project
            @client = client
            @lease_context = lease_context
          end

          def execute
            return unless project.milestones.exists?

            listed_iids = listed_milestone_iids

            project.milestones.find_each do |milestone|
              next if listed_iids.include?(milestone.iid)
              next unless milestone_finder.seen_from_provider?(milestone.iid)

              lease_context.renew!
              next unless deleted_on_provider?(milestone.iid)

              remove_milestone(milestone)
            end
          end

          private

          attr_reader :repository, :project, :client, :lease_context

          def listed_milestone_iids
            iids = Set.new

            client.each_page(:milestones, nil, repository.provider_full_name, state: 'all') do |page|
              lease_context.renew!

              page.objects.each do |milestone|
                iid = milestone.to_h[:number]
                iids << iid
                milestone_finder.mark_seen_from_provider!(iid)
              end
            end

            iids
          end

          def deleted_on_provider?(milestone_iid)
            client.milestone(repository.provider_full_name, milestone_iid)
            false
          rescue Octokit::NotFound
            true
          end

          def remove_milestone(milestone)
            lease_context.verify!
            return unless ::Milestone.exists?(milestone.id) # rubocop:disable CodeReuse/ActiveRecord -- single id existence check

            milestone.destroy!
            # Otherwise MilestoneFinder#id_for keeps resolving this iid to the destroyed milestone's id
            # for up to its cache TTL.
            ::Gitlab::Cache::Import::Caching.del(milestone_finder.cache_key_for(milestone.iid))

            ::Gitlab::GithubImport::Logger.info(
              message: 'removed GitHub milestone deleted on GitHub',
              import_sync_repository_id: repository.id,
              Labkit::Fields::GL_PROJECT_ID => repository.project_id,
              milestone_id: milestone.id,
              provider_object_xid: milestone.iid
            )
          end

          def milestone_finder
            @milestone_finder ||= ::Gitlab::GithubImport::MilestoneFinder.new(project)
          end
        end
      end
    end
  end
end
