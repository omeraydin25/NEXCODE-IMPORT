# frozen_string_literal: true

# Usage:
#
# For a few existing builds, records either a cancellation or an erase as a
# Ci::JobIntervention. Safe to re-run: builds that already have one are skipped.
#
# FILTER=42_ci_job_interventions bundle exec rake db:seed_fu
#
# Seed more of them, useful when generating query plans:
#
# FILTER=42_ci_job_interventions COUNT=1000 bundle exec rake db:seed_fu

Gitlab::Seeder.quiet do
  count = [ENV.fetch('COUNT', 10).to_i, 1].max

  builds_without_intervention =
    Ci::Build.left_joins(:intervention)
      .where(p_ci_job_interventions: { job_id: nil })
      .limit(count)

  if builds_without_intervention.empty?
    puts "\nNo Ci::Build records without an intervention, run the 14_pipelines seed first.\n"
  else
    builds_without_intervention.each_with_index do |build, index|
      print '.' if (index % 100).zero?

      if index.even?
        Ci::JobIntervention.record_cancellation(build: build, user: build.user)
      else
        Ci::JobIntervention.record_erase(build: build, user: build.user, erased_at: Time.current)
      end
    end
  end
end
