# frozen_string_literal: true

# Only CI jobs of a Duo session upload capsules, and nothing seeds those jobs, so this
# fixture creates the session itself.
Gitlab::Seeder.quiet do
  if Ai::DuoWorkflows::SessionCapsule.exists?
    print '.'
    next
  end

  project = Project.not_mass_generated.first
  next warn "\nSkipping duo_workflows_session_capsules seeds: no project available" unless project

  workflow = FactoryBot.create(
    :duo_workflows_workflow,
    project: project,
    user: project.creator,
    goal: 'Seeded Duo session with session capsules'
  )

  fixture_path = Rails.root.join('ee/spec/fixtures/ai/duo_workflows/session_capsule.tar')

  # One capsule with a checkpoint thread and one without, so thread_ts holds a null.
  [SecureRandom.uuid, nil].each do |thread_ts|
    # Local storage moves the uploaded file, so hand it a copy of the fixture.
    tempfile = Tempfile.new('session_capsule')
    tempfile.close
    FileUtils.copy(fixture_path, tempfile.path)

    Ai::DuoWorkflows::SessionCapsule.create!(
      workflow: workflow,
      thread_ts: thread_ts,
      size: File.size(fixture_path),
      file: UploadedFile.new(tempfile.path, filename: 'capsule.tar')
    )

    print '.'
  end
end
