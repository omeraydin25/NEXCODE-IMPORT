# frozen_string_literal: true

require 'spec_helper'

# Package requests use the caller's organization: the user's for a personal access token or job token,
# the token's project for a deploy token, and the default organization for anonymous requests.
RSpec.describe 'Current.organization resolution in package APIs', feature_category: :package_registry do
  include HttpBasicAuthHelpers
  include PackagesManagerApiSpecHelpers

  using RSpec::Parameterized::TableSyntax

  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- needed for fallback
  let_it_be(:user_organization) { create(:organization) }
  let_it_be(:project_organization) { create(:organization) }

  let_it_be(:user) do
    create(:user, organizations: [user_organization]).tap do |u|
      u.update!(organization: user_organization)
    end
  end

  let_it_be(:project) do
    create(:project, :public, organization: project_organization).tap do |p|
      p.add_developer(user)
    end
  end

  let_it_be(:personal_access_token) { create(:personal_access_token, user: user) }
  let_it_be(:job) { create(:ci_build, :running, project: project, user: user) }
  let_it_be(:deploy_token) do
    create(:deploy_token, read_package_registry: true, write_package_registry: true, projects: [project])
  end

  let(:headers) { auth_headers(auth) }

  shared_examples 'a package request resolving the current organization' do
    it 'logs the expected organization' do
      expect(::API::API::LOG_FORMATTER).to receive(:call) do |_severity, _datetime, _progname, data|
        expect(data.stringify_keys).to include('meta.organization_id' => expected_organization.id)
      end

      get api(url), headers: headers

      expect(response).to have_gitlab_http_status(:success)
    end
  end

  describe 'npm' do
    let_it_be(:package) { create(:npm_package, project: project) }

    let(:url) { "/projects/#{project.id}/packages/npm/#{package.name}" }

    where(:auth, :expected_organization) do
      :bearer_personal_access_token | ref(:user_organization)
      :bearer_job_token             | ref(:user_organization)
      :bearer_deploy_token          | ref(:project_organization)
      :anonymous                    | ref(:default_organization)
    end

    with_them do
      it_behaves_like 'a package request resolving the current organization'
    end
  end

  describe 'Maven' do
    let_it_be(:package) { create(:maven_package, project: project) }

    let(:package_file) { package.package_files.find { |file| file.file_name.end_with?('.jar') } }
    let(:url) { "/projects/#{project.id}/packages/maven/#{package.maven_metadatum.path}/#{package_file.file_name}" }

    where(:auth, :expected_organization) do
      :private_token               | ref(:user_organization)
      :job_token_header            | ref(:user_organization)
      :deploy_token_header         | ref(:project_organization)
      :basic_personal_access_token | ref(:user_organization)
      :basic_job_token             | ref(:user_organization)
      :basic_deploy_token          | ref(:project_organization)
      :anonymous                   | ref(:default_organization)
    end

    with_them do
      it_behaves_like 'a package request resolving the current organization'
    end
  end

  describe 'NuGet' do
    let(:url) { "/projects/#{project.id}/packages/nuget/index.json" }

    where(:auth, :expected_organization) do
      :basic_personal_access_token | ref(:user_organization)
      :basic_job_token             | ref(:user_organization)
      :basic_deploy_token          | ref(:project_organization)
      :anonymous                   | ref(:default_organization)
    end

    with_them do
      it_behaves_like 'a package request resolving the current organization'
    end
  end

  describe 'PyPI' do
    let(:url) { "/projects/#{project.id}/packages/pypi/simple" }

    where(:auth, :expected_organization) do
      :basic_personal_access_token | ref(:user_organization)
      :basic_job_token             | ref(:user_organization)
      :basic_deploy_token          | ref(:project_organization)
      :anonymous                   | ref(:default_organization)
    end

    with_them do
      it_behaves_like 'a package request resolving the current organization'
    end
  end

  describe 'Conan' do
    let(:jwt_secret) do
      OpenSSL::HMAC.hexdigest(
        OpenSSL::Digest.new('SHA256'),
        ::Packages::Conan::JwtSigningKey.current_secret_key,
        Gitlab::ConanToken::HMAC_KEY
      )
    end

    context 'when authenticating with basic auth' do
      let(:url) { "/projects/#{project.id}/packages/conan/v1/users/authenticate" }

      where(:auth, :expected_organization) do
        :basic_personal_access_token | ref(:user_organization)
        :basic_job_token             | ref(:user_organization)
        :basic_deploy_token          | ref(:project_organization)
      end

      with_them do
        it_behaves_like 'a package request resolving the current organization'
      end
    end

    context 'when authenticating with the Conan JWT' do
      let(:url) { "/projects/#{project.id}/packages/conan/v1/users/check_credentials" }

      where(:auth, :expected_organization) do
        :jwt_personal_access_token | ref(:user_organization)
        :jwt_job_token             | ref(:user_organization)
        :jwt_deploy_token          | ref(:project_organization)
      end

      with_them do
        it_behaves_like 'a package request resolving the current organization'
      end
    end

    context 'without authentication' do
      let(:url) { "/projects/#{project.id}/packages/conan/v1/ping" }
      let(:auth) { :anonymous }
      let(:expected_organization) { default_organization }

      it_behaves_like 'a package request resolving the current organization'
    end
  end

  def auth_headers(auth)
    case auth
    when :bearer_personal_access_token then build_token_auth_header(personal_access_token.token)
    when :bearer_job_token then build_token_auth_header(job.token)
    when :bearer_deploy_token then build_token_auth_header(deploy_token.token)
    when :private_token then { 'Private-Token' => personal_access_token.token }
    when :job_token_header then job_token_auth_header(job)
    when :deploy_token_header then { 'Deploy-Token' => deploy_token.token }
    when :basic_personal_access_token then basic_auth_header(user.username, personal_access_token.token)
    when :basic_job_token then job_basic_auth_header(job)
    when :basic_deploy_token then deploy_token_basic_auth_header(deploy_token)
    when :jwt_personal_access_token then build_token_auth_header(build_jwt(personal_access_token).encoded)
    when :jwt_job_token then build_token_auth_header(build_jwt_from_job(job).encoded)
    when :jwt_deploy_token then build_token_auth_header(build_jwt_from_deploy_token(deploy_token).encoded)
    else {}
    end
  end
end
