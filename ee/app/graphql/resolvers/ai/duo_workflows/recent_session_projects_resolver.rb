# frozen_string_literal: true

module Resolvers
  module Ai
    module DuoWorkflows
      class RecentSessionProjectsResolver < BaseResolver
        type [::Types::ProjectType], null: true

        def resolve
          projects = ::Ai::DuoWorkflows::RecentSessionProjectsFinder.new(current_user: current_user).execute.to_a
          # ProjectType authorizes each project it returns. Loading what that check reads for the whole
          # list costs more than the per-project reads of one or two projects, so it starts at three.
          ::Preloaders::ProjectPolicyPreloader.new(projects, current_user).execute if projects.size > 2
          projects
        end
      end
    end
  end
end
