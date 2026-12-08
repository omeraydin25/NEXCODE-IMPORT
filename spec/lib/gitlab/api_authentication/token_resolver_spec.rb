# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::APIAuthentication::TokenResolver, feature_category: :system_access do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :public) }
  let_it_be(:personal_access_token) { create(:personal_access_token, user: user) }
  let_it_be(:ci_job) { create(:ci_build, project: project, user: user, status: :running) }
  # Issued while the job ran: a stopped job no longer exposes its token.
  let_it_be(:ci_job_done_token) do
    job = create(:ci_build, project: project, user: user, status: :running)
    job.token.tap { job.update!(status: :success) }
  end

  let_it_be(:deploy_token) { create(:deploy_token, read_package_registry: true, write_package_registry: true) }
  let_it_be(:oauth_application) { create(:oauth_application, owner: user) }
  let_it_be(:oauth_token) do
    create(:oauth_access_token, application_id: oauth_application.id, resource_owner_id: user.id, scopes: [:api])
  end

  describe '.new' do
    context 'with a valid type' do
      it 'creates a new instance' do
        expect(described_class.new(:personal_access_token)).to be_a(described_class)
      end
    end

    context 'with an invalid type' do
      it 'raises a validation error' do
        expect { described_class.new(:not_a_real_locator) }.to raise_error(ActiveModel::ValidationError)
      end
    end
  end

  describe '#resolve' do
    let(:resolver) { described_class.new(type) }

    subject(:resolve) { resolver.resolve(raw) }

    shared_examples 'an authorized request' do
      it 'returns the correct token' do
        expect(resolve).to eq(token)
      end
    end

    shared_examples 'an unauthorized request' do
      it 'raises an error' do
        expect { resolve }.to raise_error(Gitlab::Auth::UnauthorizedError)
      end
    end

    shared_examples 'an anoymous request' do
      it 'returns nil' do
        expect(resolve).to be_nil
      end
    end

    context 'with :personal_access_token_with_username' do
      let(:type) { :personal_access_token_with_username }
      let(:token) { personal_access_token }

      context 'with valid credentials' do
        let(:raw) { username_and_password(user.username, token.token) }

        it_behaves_like 'an authorized request'
      end

      context 'with a username in a different case' do
        let(:raw) { username_and_password(user.username.upcase, token.token) }

        it_behaves_like 'an authorized request'
      end

      context 'with an invalid username' do
        let(:raw) { username_and_password("not-my-#{user.username}", token.token) }

        it_behaves_like 'an unauthorized request'
      end

      context 'with no username' do
        let(:raw) { username_and_password(nil, token.token) }

        it_behaves_like 'an unauthorized request'
      end
    end

    context 'with :job_token_with_username' do
      let(:type) { :job_token_with_username }
      let(:token) { ci_job }

      context 'with valid credentials' do
        let(:raw) { username_and_password(Gitlab::Auth::CI_JOB_USER, token.token) }

        it_behaves_like 'an authorized request'
      end

      context 'when the job is not running' do
        let(:raw) { username_and_password(Gitlab::Auth::CI_JOB_USER, ci_job_done_token) }

        it_behaves_like 'an unauthorized request'
      end

      context 'with the wrong username' do
        let(:raw) { username_and_password("not-#{Gitlab::Auth::CI_JOB_USER}", nil) }

        it_behaves_like 'an anoymous request'
      end

      context 'with an invalid job token' do
        let(:raw) { username_and_password(Gitlab::Auth::CI_JOB_USER, "not a valid CI job token") }

        it_behaves_like 'an unauthorized request'
      end
    end

    context 'with :deploy_token_with_username' do
      let(:type) { :deploy_token_with_username }
      let(:token) { deploy_token }

      context 'with a valid deploy token' do
        let(:raw) { username_and_password(token.username, token.token) }

        it_behaves_like 'an authorized request'
      end

      context 'with an invalid username' do
        let(:raw) { username_and_password("not-my-#{token.username}", token.token) }

        it_behaves_like 'an unauthorized request'
      end

      context 'when the the deploy token is restricted with external_authorization' do
        before do
          allow(Gitlab::ExternalAuthorization).to receive(:allow_deploy_tokens_and_deploy_keys?).and_return(false)
        end

        context 'with a valid deploy token' do
          let(:raw) { username_and_password(token.username, token.token) }

          it_behaves_like 'an unauthorized request'
        end
      end
    end

    context 'with :personal_access_token' do
      let(:type) { :personal_access_token }
      let(:token) { personal_access_token }

      context 'with valid credentials' do
        let(:raw) { username_and_password(nil, token.token) }

        it_behaves_like 'an authorized request'
      end
    end

    context 'with :job_token' do
      let(:type) { :job_token }
      let(:token) { ci_job }

      context 'with valid credentials' do
        let(:raw) { username_and_password(nil, token.token) }

        it_behaves_like 'an authorized request'
      end

      context 'when the job is not running' do
        let(:raw) { username_and_password(nil, ci_job_done_token) }

        it_behaves_like 'an unauthorized request'
      end

      context 'with an invalid job token' do
        let(:raw) { username_and_password(nil, "not a valid CI job token") }

        it_behaves_like 'an unauthorized request'
      end
    end

    context 'with :deploy_token' do
      let(:type) { :deploy_token }
      let(:token) { deploy_token }

      context 'with a valid deploy token' do
        let(:raw) { username_and_password(nil, token.token) }

        it_behaves_like 'an authorized request'
      end
    end

    context 'with :personal_access_token_from_jwt' do
      let(:type) { :personal_access_token_from_jwt }
      let(:token) { personal_access_token }

      context 'with valid credentials' do
        let(:raw) { username_and_password_from_jwt(token.id) }

        it_behaves_like 'an authorized request'
      end
    end

    context 'with :deploy_token_from_jwt' do
      let(:type) { :deploy_token_from_jwt }
      let(:token) { deploy_token }

      context 'with valid credentials' do
        let(:raw) { username_and_password_from_jwt(token.token) }

        it_behaves_like 'an authorized request'
      end
    end

    context 'with :job_token_from_jwt' do
      let(:type) { :job_token_from_jwt }
      let(:token) { ci_job }

      context 'with valid credentials' do
        let(:raw) { username_and_password_from_jwt(token.token) }

        it_behaves_like 'an authorized request'
      end

      context 'when the job is not running' do
        let(:raw) { username_and_password_from_jwt(ci_job_done_token) }

        it_behaves_like 'an unauthorized request'
      end

      context 'with an invalid job token' do
        let(:raw) { username_and_password_from_jwt('not a valid CI job token') }

        it_behaves_like 'an unauthorized request'
      end
    end

    context 'with :oauth_token' do
      let(:type) { :oauth_token }
      let(:token) { oauth_token }

      context 'with valid credentials' do
        let(:raw) { username_and_password(nil, oauth_token.plaintext_token) }

        it_behaves_like 'an authorized request'

        it 'refreshes token expiry and links the composite identity' do
          expect_next_found_instance_of(OauthAccessToken) do |token|
            expect(token).to receive(:revoke_previous_refresh_token!)
            expect(::Gitlab::Auth::Identity).to receive(:link_from_oauth_token).with(token)
          end

          resolve
        end
      end

      context 'with invalid credentials' do
        let(:raw) { username_and_password(nil, 'invalid') }

        it_behaves_like 'an unauthorized request'
      end

      context 'with an IAM-issued token' do
        include_context 'with IAM authentication setup'

        let(:iam_token) do
          create_iam_access_token(user: user, issuer: iam_issuer, private_key: private_key, kid: kid, scopes: %w[api])
        end

        let(:raw) { username_and_password(nil, iam_token) }

        it 'returns the IAM token for the user' do
          expect(resolve).to be_a(::Authn::Tokens::IamOauthToken)
          expect(resolve.user).to eq(user)
        end

        it 'links the composite identity without a Doorkeeper lookup' do
          expect(OauthAccessToken).not_to receive(:by_token)
          expect(::Gitlab::Auth::Identity).to receive(:link_from_oauth_token)
            .with(an_instance_of(::Authn::Tokens::IamOauthToken))

          resolve
        end

        context 'when the token is signed by an unknown key' do
          let(:iam_token) do
            create_iam_access_token(user: user, issuer: iam_issuer, private_key: OpenSSL::PKey::RSA.new(2048),
              kid: kid, scopes: %w[api])
          end

          it_behaves_like 'an unauthorized request'
        end
      end

      context 'with a composite identity token', :request_store do
        include_context 'with IAM authentication setup'

        let_it_be(:service_account) { create(:user, :service_account, composite_identity_enforced: true) }
        let_it_be(:human) { create(:user) }
        let_it_be(:other_service_account) { create(:user, :service_account, composite_identity_enforced: true) }

        let(:scopes) { ['api', "user:#{scoped_user.id}"] }
        let(:doorkeeper_token) do
          create(:oauth_access_token, application_id: oauth_application.id, resource_owner_id: service_account.id,
            scopes: scopes.join(' '))
        end

        let(:iam_token) do
          create_iam_access_token(user: service_account, issuer: iam_issuer, private_key: private_key, kid: kid,
            scopes: scopes)
        end

        context 'when the scoped user is a human' do
          let(:scoped_user) { human }

          it 'resolves a Doorkeeper token' do
            expect(described_class.new(type).resolve(username_and_password(nil, doorkeeper_token.plaintext_token)))
              .to eq(doorkeeper_token)
          end

          it 'resolves an IAM token' do
            expect(described_class.new(type).resolve(username_and_password(nil, iam_token)))
              .to be_a(::Authn::Tokens::IamOauthToken)
          end
        end

        context 'when the scoped user also enforces composite identity' do
          let(:scoped_user) { other_service_account }

          context 'with a Doorkeeper token' do
            let(:raw) { username_and_password(nil, doorkeeper_token.plaintext_token) }

            it_behaves_like 'an unauthorized request'
          end

          context 'with an IAM token' do
            let(:raw) { username_and_password(nil, iam_token) }

            it_behaves_like 'an unauthorized request'
          end
        end
      end
    end
  end

  def username_and_password(username, password)
    ::Gitlab::APIAuthentication::TokenLocator::UsernameAndPassword.new(username, password)
  end

  def username_and_password_from_jwt(token)
    username_and_password(nil, ::Gitlab::JWTToken.new.tap { |jwt| jwt['token'] = token }.encoded)
  end
end
