# frozen_string_literal: true

# Seeds the instance's connected usage bound so migrations touching the table are exercised by
# db:migrate:multi-version-upgrade (tables without seed data are never covered).
Gitlab::Seeder.quiet do
  unless ArtifactRegistry::ConnectedUsageBound.last_run_started_at
    ArtifactRegistry::ConnectedUsageBound.store!(1.hour.ago)
  end

  print '.'
end
