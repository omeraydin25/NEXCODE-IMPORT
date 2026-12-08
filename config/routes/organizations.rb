# frozen_string_literal: true

# Skip creating organization scoped versions of these
# See https://gitlab.com/gitlab-org/gitlab/-/blob/d2272513eabc62b1342e4d9f0d775f7c1764eae0/config/routes.rb#L412
unless @organization_scoped_routes
  resources(
    :organizations,
    path: 'o',
    param: :organization_path,
    constraints: {
      organization_path: Gitlab::PathRegex.organization_route_regex
    },
    only: [:new],
    module: :organizations
  ) do
    collection do
      get '/', action: :index, format: false

      scope(path: '-') do
        post :preview_markdown
      end
    end

    member do
      scope(path: '-') do
        get :overview, action: :show, as: ''
        get :activity
        get :groups_and_projects
        get :users
      end
    end
  end
end
