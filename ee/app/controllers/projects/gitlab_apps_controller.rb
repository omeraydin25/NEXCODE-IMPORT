# frozen_string_literal: true

module Projects
  # Renders a GitLab App in an iframe inside the GitLab layout, so the GitLab navigation stays around it.
  class GitlabAppsController < Projects::ApplicationController
    feature_category :team_planning

    before_action :ensure_gitlab_app_available!
    before_action :find_pipeline!

    # Declared after ensure_gitlab_app_available!, which halts the chain for an unknown app, so gitlab_app is present.
    content_security_policy do |p|
      next if p.directives.blank?

      default_frame_src = p.directives['frame-src'] || p.directives['default-src']
      p.frame_src(*(Array.wrap(default_frame_src) | [app_origin]))
    end

    def show
      @gitlab_app = gitlab_app
      @app_src = ::Gitlab::Utils.add_url_parameters(gitlab_app.url, app_context)
    end

    private

    def gitlab_app
      ::Gitlab::Apps.find(project, app_params[:id])
    end
    strong_memoize_attr :gitlab_app

    def app_params
      params.permit(:id, :pipeline_id)
    end

    def ensure_gitlab_app_available!
      render_404 unless gitlab_app
    end

    # @note The app context comes from resources loaded and authorized here, never from params passed straight through.
    def find_pipeline!
      return unless app_params[:pipeline_id]

      @pipeline = project.all_pipelines.find_by_id(app_params[:pipeline_id]) # rubocop:disable Database/AvoidUnpartitionedCiRelations -- only a pipeline id is available, no partition id
      render_404 unless @pipeline && can?(current_user, :read_pipeline, @pipeline)
    end

    def app_context
      { gl_project_path: project.full_path, gl_pipeline_id: @pipeline&.id }.compact
    end

    def app_origin
      URI.join(gitlab_app.url, '/').to_s.delete_suffix('/')
    end
  end
end
