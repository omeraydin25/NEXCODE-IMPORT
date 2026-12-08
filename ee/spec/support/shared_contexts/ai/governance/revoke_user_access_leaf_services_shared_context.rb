# frozen_string_literal: true

# The credential and Duo services ship in their own merge requests:
# https://gitlab.com/gitlab-org/gitlab/-/work_items/642305, 642306, 642307 and 642620.
RSpec.shared_context 'with stubbed revoke user access leaf services' do
  let(:oauth_response) { leaf_response(2) }
  let(:personal_access_token_response) { leaf_response(1) }
  let(:ssh_key_response) { leaf_response(1) }
  let(:duo_session_response) { leaf_response(1) }

  # Plain doubles: the classes are not defined yet, so instance_double cannot verify them.
  let(:oauth_service) { double(execute: oauth_response) }
  let(:personal_access_token_service) { double(execute: personal_access_token_response) }
  let(:ssh_key_service) { double(execute: ssh_key_response) }
  let(:duo_session_service) { double(execute: duo_session_response) }

  def leaf_response(revoked, failed = 0, success: true)
    payload = { revoked_count: revoked, failed_count: failed }

    success ? ServiceResponse.success(payload: payload) : ServiceResponse.error(message: 'failed', payload: payload)
  end

  before do
    stub_const('Authn::OauthAccessTokens::RevokeAllForUserService', Class.new)
    stub_const('Authn::PersonalAccessTokens::RevokeAllForUserService', Class.new)
    stub_const('Keys::RevokeAllAuthForUserService', Class.new)
    stub_const('Ai::Governance::StopUserDuoSessionsService', Class.new)

    allow(Authn::OauthAccessTokens::RevokeAllForUserService).to receive(:new).and_return(oauth_service)
    allow(Authn::PersonalAccessTokens::RevokeAllForUserService).to receive(:new)
      .and_return(personal_access_token_service)
    allow(Keys::RevokeAllAuthForUserService).to receive(:new).and_return(ssh_key_service)
    allow(Ai::Governance::StopUserDuoSessionsService).to receive(:new).and_return(duo_session_service)
  end
end
