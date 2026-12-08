# frozen_string_literal: true

class Import::BitbucketController < Import::BaseController
  extend ::Gitlab::Utils::Override

  include ActionView::Helpers::SanitizeHelper

  before_action :verify_bitbucket_import_enabled
  before_action :bitbucket_auth, except: :callback

  rescue_from OAuth2::Error, with: :bitbucket_unauthorized
  rescue_from Bitbucket::Error::Unauthorized, with: :bitbucket_unauthorized

  PAGE_LENGTH = 25
  WORKSPACE_SLUG_MAX_LENGTH = 62

  def callback
    auth_state = session[:bitbucket_auth_state]
    session[:bitbucket_auth_state] = nil

    if auth_state.blank? || !ActiveSupport::SecurityUtils.secure_compare(auth_state, callback_params[:state])
      go_to_bitbucket_for_permissions
    else
      response = oauth_client.auth_code.get_token(
        callback_params[:code],
        redirect_uri: users_import_bitbucket_callback_url(namespace_id: namespace_id_param)
      )

      store_session_credentials_from(response)

      redirect_to status_import_bitbucket_url(namespace_id: namespace_id_param)
    end
  end

  def status
    respond_to do |format|
      format.json do
        render json: {
          imported_projects: serialized_imported_projects,
          provider_repos: serialized_provider_repos,
          incompatible_repos: serialized_incompatible_repos,
          page_info: page_info,
          workspace_paging_info: bitbucket_repos.try(:workspace_paging_info)
        }
      end

      format.html do
        namespace_id = namespace_id_param
        if namespace_id.present?
          @namespace = Namespace.find_by_id(namespace_id)

          render_404 unless Ability.allowed?(current_user, :import_projects, @namespace)
        end
      end
    end
  end

  def create
    repo_id = bitbucket_import_params[:repo_id].to_s
    name = repo_id.gsub('___', '/')
    repo = client.repo(name)
    project_name = bitbucket_import_params[:new_name].presence || repo.name

    repo_owner = repo.owner
    repo_owner = current_user.username if repo_owner == client.user.username
    namespace_path = bitbucket_import_params[:new_namespace].presence || repo_owner
    target_namespace = find_or_create_namespace(namespace_path, current_user)

    Gitlab::Tracking.event(
      self.class.name,
      'create',
      label: 'import_access_level',
      user: current_user,
      extra: { user_role: user_role(current_user, target_namespace), import_type: 'bitbucket' }
    )

    if Ability.allowed?(current_user, :import_projects, target_namespace)
      ::Gitlab::Import::RequestChannel.stash(::Gitlab::Import::RequestChannel::UI)
      project = Gitlab::BitbucketImport::ProjectCreator.new(
        repo,
        project_name,
        target_namespace,
        current_user,
        credentials_from_client
      ).execute

      if project.persisted?
        render json: ProjectSerializer.new.represent(project, serializer: :import)
      else
        render json: { errors: project_save_error(project) }, status: :unprocessable_entity
      end
    else
      render json: { errors: s_('BitbucketImport|You are not allowed to import projects in this namespace.') },
        status: :unprocessable_entity
    end
  end

  protected

  override :importable_repos
  def importable_repos
    partitioned_repos.first
  end

  override :incompatible_repos
  def incompatible_repos
    partitioned_repos.last
  end

  def partitioned_repos
    @partitioned_repos ||= bitbucket_repos.partition(&:valid?)
  end

  def provider_url
    nil
  end

  override :provider_name
  def provider_name
    :bitbucket
  end

  private

  def callback_params
    params.permit(:state, :code)
  end

  def bitbucket_import_params
    params.permit(:repo_id, :new_name, :new_namespace)
  end

  def page_info
    bitbucket_repos.page_info
  end

  def user_role(_user, namespace)
    if current_user.id == namespace&.owner_id
      Gitlab::Access.options_with_owner.key(Gitlab::Access::OWNER)
    else
      access_level = current_user&.group_members&.find_by(source_id: namespace&.id)&.access_level

      case access_level
      when nil
        'Not a member'
      else
        Gitlab::Access.human_access(access_level)
      end
    end
  end

  def oauth_client
    @oauth_client ||= OAuth2::Client.new(provider.app_id, provider.app_secret, options)
  end

  def provider
    Gitlab::Auth::OAuth::Provider.config_for('bitbucket')
  end

  def client
    @client ||= Bitbucket::Client.new(
      credentials.merge(client_options),
      http_client: Import::Clients::HTTP
    )
  end

  def bitbucket_repos
    @bitbucket_repos ||= client.multi_workspace_repos(
      filter: sanitized_filter_param,
      limit: PAGE_LENGTH,
      workspace_paging_info: workspace_paging_info_param
    )
  end

  def encoded_workspace_paging_info_param
    params.permit(:workspace_paging_info)[:workspace_paging_info]
  end

  def workspace_paging_info_param
    encoded = encoded_workspace_paging_info_param
    return [] unless encoded.present?

    decoded = Base64.decode64(encoded)
    workspace_paging_info = Gitlab::Json.safe_parse(decoded)

    return [] unless workspace_paging_info.is_a?(Array)

    workspace_paging_info
      .map(&:deep_symbolize_keys)
      .select { |config| valid_workspace_slug?(config[:workspace]) }
  rescue StandardError => e
    log_exception(e)

    []
  end

  def valid_workspace_slug?(slug)
    # As per bitbucket cloud workspace slug requirements:
    # - Must be 1-62 characters
    # - Can only contain lowercase letters, numbers, dashes, and underscores
    valid = slug.present? &&
      slug.is_a?(String) &&
      slug.length.between?(1, WORKSPACE_SLUG_MAX_LENGTH) &&
      ::Gitlab::UntrustedRegexp.new('\A[a-z0-9_-]+\z').match?(slug)

    unless valid
      Gitlab::AppLogger.warn(
        message: 'Invalid Bitbucket Cloud workspace slug',
        bitbucket_cloud_workspace_slug: slug,
        Labkit::Fields::GL_USER_ID => current_user.id
      )
    end

    valid
  end

  def options
    OmniAuth::Strategies::Bitbucket.default_options[:client_options].to_h.deep_symbolize_keys
  end

  # DI options for Bitbucket::Client - not persisted with credentials.
  def client_options
    {
      logger: Gitlab::BitbucketImport::Logger,
      app_id: provider.app_id,
      app_secret: provider.app_secret
    }
  end

  def verify_bitbucket_import_enabled
    render_404 unless bitbucket_import_enabled?
  end

  def bitbucket_auth
    return if bitbucket_session_authorized?

    clear_session_credentials
    request_bitbucket_authorization
  end

  # realtime_changes lives on the parent and only polls import progress, so
  # an expired-but-present token must not start the authorize flow.
  def bitbucket_session_authorized?
    return session[:bitbucket_token].present? if action_name == 'realtime_changes'

    session[:bitbucket_token].present? && !session_credentials_expired?
  end

  def session_credentials_expired?
    expires_at = session[:bitbucket_expires_at]
    expires_at.present? && expires_at.to_i <= Time.current.to_i
  end

  # JSON requests (status, create) cannot follow a redirect to Bitbucket. The
  # import UI already looks for `error.redirect` and reloads that URL, which
  # then starts the HTML authorize flow.
  def request_bitbucket_authorization
    respond_to do |format|
      format.json do
        render json: { error: { redirect: status_import_bitbucket_url(namespace_id: namespace_id_param) } },
          status: :not_found
      end
      format.html { go_to_bitbucket_for_permissions }
    end
  end

  def go_to_bitbucket_for_permissions
    state = SecureRandom.base64(64)
    session[:bitbucket_auth_state] = state
    redirect_to oauth_client.auth_code.authorize_url(
      redirect_uri: users_import_bitbucket_callback_url(namespace_id: namespace_id_param),
      state: state
    )
  end

  def bitbucket_unauthorized(exception)
    log_exception(exception)
    clear_session_credentials

    request_bitbucket_authorization
  end

  def store_session_credentials_from(source)
    session[:bitbucket_token]         = source.token
    session[:bitbucket_expires_at]    = source.expires_at
    session[:bitbucket_expires_in]    = source.expires_in
    session[:bitbucket_refresh_token] = source.refresh_token
  end

  def clear_session_credentials
    session.delete(:bitbucket_token)
    session.delete(:bitbucket_expires_at)
    session.delete(:bitbucket_expires_in)
    session.delete(:bitbucket_refresh_token)
  end

  def credentials
    {
      token: session[:bitbucket_token],
      expires_at: session[:bitbucket_expires_at],
      expires_in: session[:bitbucket_expires_in],
      refresh_token: session[:bitbucket_refresh_token]
    }
  end

  # The gem may refresh in memory during this request and rotate the refresh
  # token. Import data should store the credentials the client ended with.
  def credentials_from_client
    {
      token: client.connection.token,
      expires_at: client.connection.expires_at,
      expires_in: client.connection.expires_in,
      refresh_token: client.connection.refresh_token
    }
  end
end
