# frozen_string_literal: true

module GitlabAppsHelper
  # The layout passes in the resources the controller has already loaded and authorized; params would be
  # neither.
  #
  # @param project [Project, nil]
  # @param pipeline [Ci::Pipeline, nil]
  # @return [Hash{Symbol => Array<Hash>}] the apps of each mount point on the current page, each linked with
  #   the context that mount point offers. Mount points without apps are left out.
  def gitlab_apps_by_mount_point(project: nil, pipeline: nil)
    gitlab_app_mount_point_contexts(project: project, pipeline: pipeline).filter_map do |mount, (app_project, context)|
      apps = ::Gitlab::Apps.for(app_project, mount: mount).map do |app|
        app.to_nav_item.merge(link: project_gitlab_app_path(app_project, app.id, context))
      end

      [mount, apps] if apps.any?
    end.to_h
  end

  private

  # Hardcoded for the PoC: the mount points each page offers, the project their flag check runs against,
  # and the params for the app page, which turns them into the app's context. The app page is a project
  # page, so a group-level mount point would need a group route first.
  def gitlab_app_mount_point_contexts(project:, pipeline:)
    case controller.controller_path
    when 'projects/pipelines'
      return {} unless project && pipeline&.persisted?

      { pipeline: [project, { pipeline_id: pipeline.id }] }
    else
      {}
    end
  end
end
