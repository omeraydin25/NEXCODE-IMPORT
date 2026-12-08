# frozen_string_literal: true

# Gives db:migrate:multi-version-upgrade a row to exercise.
Gitlab::Seeder.quiet do
  ::Geo::LogicalReplicationHeartbeat.beat!

  print '.'
end
