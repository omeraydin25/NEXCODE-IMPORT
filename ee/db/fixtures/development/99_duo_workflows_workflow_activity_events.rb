# frozen_string_literal: true

Gitlab::Seeder.quiet do
  if Ai::DuoWorkflows::WorkflowActivityEvent.exists?
    print '.'
    next
  end

  project = Project.not_mass_generated.order(:id).first
  next warn "\nSkipping duo_workflows_workflow_activity_events seeds: no project available" unless project

  user = project.creator

  workflow = FactoryBot.create(
    :duo_workflows_workflow,
    project: project,
    user: user,
    goal: 'Seeded Duo session that closed an issue'
  )

  event = Event.create!(project: project, author: user, action: :closed, target: project.issues.order(:id).first)

  errors = Ai::DuoWorkflows::WorkflowActivityEvent.ensure_link(
    workflow: workflow,
    artifact: event,
    link_type: :created
  )

  raise "Failed to link seeded session to event: #{errors.full_messages.to_sentence}" if errors.any?

  print '.'
end
