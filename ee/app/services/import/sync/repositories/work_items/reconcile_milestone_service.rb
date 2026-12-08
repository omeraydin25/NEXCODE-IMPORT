# frozen_string_literal: true

module Import
  module Sync
    module Repositories
      module WorkItems
        # Creates or updates one GitHub milestone in GitLab. Milestones are found by GitHub's milestone
        # number, stored as the GitLab milestone's iid, the same identity MilestoneFinder already uses.
        # Only project milestones are ever touched; group milestones are out of reach of GitHub sync.
        #
        # A close/reopen goes through the state machine's close/activate events rather than a raw column
        # write, so the transition stays valid if the machine ever grows guards or callbacks. As with every
        # other synced object, no milestone_hooks webhook or activity-feed Event fires for it: GitLab's
        # hooks and events for a close/reopen are emitted by Milestones::CloseService/ReopenService, which
        # require a current_user to attribute the change to, and sync writes are not attributed to a user.
        #
        # Unlike ReconcileObjectService's issues/merge requests, a created Milestone is never marked
        # importing = true: on Milestone, importing only gates has_internal_id's track_if, so setting it
        # would skip advancing the project's iid counter past the GitHub number just assigned as iid,
        # letting a later GitLab-created milestone collide with it.
        #
        # Every provider_milestone number passed to execute is marked seen in MilestoneFinder, the
        # durable signal RemoveDeletedMilestonesService relies on to never destroy a milestone GitLab
        # created natively.
        class ReconcileMilestoneService
          def initialize(repository, client:, verify_fence:)
            @repository = repository
            @project = repository.project
            @client = client
            @verify_fence = verify_fence
          end

          def execute(provider_milestone)
            milestone_finder.mark_seen_from_provider!(provider_milestone[:number])
            milestone = project.milestones.find_by_iid(provider_milestone[:number])

            if milestone
              update_milestone(milestone, provider_milestone)
            else
              create_milestone(provider_milestone)
            end
          end

          private

          attr_reader :repository, :project, :client, :verify_fence

          def create_milestone(provider_milestone)
            verify_fence.call
            milestone = ::Milestone.new(importer.build_attributes(provider_milestone))
            return log_invalid_milestone(milestone, provider_milestone) unless milestone.save

            milestone_finder.build_cache
            milestone
          end

          def update_milestone(milestone, provider_milestone)
            desired_state = importer.state_for(provider_milestone)
            attributes = changed_attributes(milestone, provider_milestone)
            transition_event = state_transition_event(milestone, desired_state)
            return milestone if attributes.empty? && transition_event.nil?

            verify_fence.call
            milestone.assign_attributes(attributes)
            # The event method's own save persists both the transition and the attributes assigned
            # above; a plain attribute change with no transition needs its own save.
            saved = if transition_event
                      milestone.public_send(transition_event) # rubocop:disable GitlabSecurity/PublicSend -- fixed, known event names only
                    else
                      milestone.save
                    end

            return log_invalid_milestone(milestone, provider_milestone) unless saved

            milestone
          end

          # @note A GitHub milestone whose title collides with another project or group milestone (unique
          #   across a project and its ancestor groups) cannot be saved; MilestonesImporter's initial
          #   import already skips such milestones the same way, via LabelsAndMilestoneReconciler.
          def log_invalid_milestone(milestone, provider_milestone)
            ::Gitlab::GithubImport::Logger.warn(
              message: 'skipping invalid GitHub milestone',
              import_sync_repository_id: repository.id,
              Labkit::Fields::GL_PROJECT_ID => project.id,
              provider_object_xid: provider_milestone[:number],
              errors: milestone.errors.full_messages
            )

            nil
          end

          def changed_attributes(milestone, provider_milestone)
            desired = {
              title: provider_milestone[:title],
              description: importer.description_for(provider_milestone),
              due_date: provider_milestone[:due_on]&.to_date
            }

            desired.select { |attribute, value| milestone.public_send(attribute) != value } # rubocop:disable GitlabSecurity/PublicSend -- fixed, known attribute names only
          end

          # @param milestone [Milestone]
          # @param desired_state [Symbol] :active or :closed, from MilestonesImporter#state_for
          # @note milestone.state reads back as a String, so the comparison normalizes both sides to one.
          # @return [Symbol, nil] the state machine event that moves the milestone to desired_state, or
          #   nil when it is already there
          def state_transition_event(milestone, desired_state)
            return if milestone.state.to_s == desired_state.to_s

            desired_state == :closed ? :close : :activate
          end

          def importer
            @importer ||= ::Gitlab::GithubImport::Importer::MilestonesImporter.new(project, client)
          end

          def milestone_finder
            @milestone_finder ||= ::Gitlab::GithubImport::MilestoneFinder.new(project)
          end
        end
      end
    end
  end
end
