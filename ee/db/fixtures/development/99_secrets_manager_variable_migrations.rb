# frozen_string_literal: true

# Seeds a CI/CD variable migration run with items in several states, so that the tables are not
# empty in development environments. This mirrors what a run leaves behind after it finishes.
Gitlab::Seeder.quiet do
  project = Project.first
  next warn "\nSkipping variable migration seeds: no project available" unless project

  run = SecretsManagement::CiVariablesMigration::Run.find_or_create_by!(namespace: project.project_namespace) do |r|
    r.user = project.creator
    r.state = :finished
  end
  next unless run.items.empty?

  [
    { state: :created, secret_branch: 'main' },
    { state: :failed, failure_reason: :create_failed, secret_branch: '*' },
    { state: :failed, failure_reason: :interrupted, secret_branch: '*' }
  ].each_with_index do |attributes, index|
    run.items.create!(
      variable_id: index + 1,
      variable_key: "SEED_VARIABLE_#{index}",
      variable_environment_scope: '*',
      secret_name: "SEED_VARIABLE_#{index}",
      **attributes
    )
  end

  print '.'
end
