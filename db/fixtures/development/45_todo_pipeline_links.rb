# frozen_string_literal: true

# Seeds build_failed to-do items linked to the pipeline that raised them, so
# migrations touching todo_pipeline_links are exercised by db:migrate:multi-version-upgrade.
class Gitlab::Seeder::TodoPipelineLinks
  LINK_COUNT = 2

  attr_reader :merge_request

  # Pipelines and merge requests live in different databases, so pick the
  # merge request from the projects that already have a seeded pipeline.
  def initialize
    project_ids = Ci::Pipeline.ci_sources.distinct.pluck(:project_id)
    @merge_request = MergeRequest.order(:id).find_by(target_project_id: project_ids)
  end

  def seed!
    return warn_missing_dependencies unless merge_request && pipeline

    (LINK_COUNT - seeded_count).clamp(0, LINK_COUNT).times do
      seed_link
      print '.'
    end
  end

  private

  def pipeline
    @pipeline ||= merge_request.target_project.ci_pipelines.first
  end

  def warn_missing_dependencies
    warn "\nSkipping to-do pipeline link seeds: no merge request with a pipeline available"
  end

  # Re-runs reuse the rows already seeded for this merge request.
  def seeded_count
    Todos::PipelineLink.joins(:todo)
      .where(todos: { target_id: merge_request.id, target_type: 'MergeRequest', action: Todo::BUILD_FAILED })
      .count
  end

  def seed_link
    todo = Todo.create!(
      user: merge_request.author,
      author: merge_request.author,
      project: merge_request.target_project,
      target: merge_request,
      action: Todo::BUILD_FAILED,
      state: 'done'
    )

    Todos::PipelineLink.create!(todo: todo, project_id: todo.project_id, pipeline_id: pipeline.id)
  end
end

Gitlab::Seeder.quiet do
  puts "\nGenerating to-do pipeline links"

  Gitlab::Seeder::TodoPipelineLinks.new.seed!
rescue StandardError => e
  warn "\nError seeding to-do pipeline links: #{e}"
end
