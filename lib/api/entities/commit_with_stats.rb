# frozen_string_literal: true

module API
  module Entities
    class CommitWithStats < Commit
      expose :stats,
        using: ::API::Entities::CommitStats,
        documentation: { type: '::API::Entities::CommitStats' } do |commit|
        short_stats = commit.short_stats

        if short_stats
          {
            additions: short_stats.additions,
            deletions: short_stats.deletions,
            total: short_stats.additions + short_stats.deletions
          }
        else
          commit.stats
        end
      end
    end
  end
end
