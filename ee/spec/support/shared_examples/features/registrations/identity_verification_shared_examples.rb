# frozen_string_literal: true

RSpec.shared_examples 'does not allow unauthorized access to verification endpoints' do |protected_endpoints|
  # Normally, users cannot trigger requests to endpoints of verification
  # methods in later steps by only using the UI (e.g. if the current step is
  # email verification, phone and credit card steps cannot be interacted
  # with). However, there is nothing stopping users from manually or
  # programatically sending requests to these endpoints.
  #
  # This spec ensures that only the endpoints of the verification method in
  # the current step are accessible to the user regardless of the way the
  # request is sent.
  #
  # Note: SAML flow is skipped as the signin process is more involved which
  # makes the test unnecessarily complex.

  def send_request(session, method, path, headers:)
    session.public_send(method, path, headers: headers, xhr: true, as: :json)
  end

  it 'returns 400 for unauthorized verification endpoints',
    quarantine: 'https://gitlab.com/gitlab-org/gitlab/-/issues/449030' do
    session = ActionDispatch::Integration::Session.new(Rails.application)

    # sign in
    session.post user_session_path, params: { user: { login: new_user.username, password: new_user.password } }

    # visit identity verification page
    session.get signup_identity_verification_path

    # extract CSRF token
    body = session.response.body
    html = Nokogiri::HTML.parse(body)
    csrf_token = html.at("meta[name=csrf-token]")['content']

    headers = { 'X-CSRF-Token' => csrf_token }

    phone_send_code_path = send_phone_verification_code_signup_identity_verification_path
    phone_verify_code_path = verify_phone_verification_code_signup_identity_verification_path
    credit_card_verify_captcha_path = verify_credit_card_captcha_signup_identity_verification_path

    verification_endpoint_requests = {
      phone: [
        -> { send_request(session, :post, phone_send_code_path, headers: headers) },
        -> { send_request(session, :post, phone_verify_code_path, headers: headers) }
      ],
      credit_card: [
        -> { send_request(session, :post, credit_card_verify_captcha_path, headers: headers) }
      ]
    }

    protected_endpoints.each do |e|
      verification_endpoint_requests[e].each do |request_lambda|
        expect(request_lambda.call).to eq 400
      end
    end
  end
end

RSpec.shared_examples 'registering a user with identity verification when risk is unavailable' do |flow: :standard|
  include_examples 'registering a low risk user with identity verification', flow: flow, risk: :unavailable
end

RSpec.shared_examples 'registering a low risk user with identity verification' do |flow: :standard, risk: :low|
  before do
    sign_up(flow: flow, arkose: { risk: risk })
  end

  it 'verifies the user' do
    expect_to_see_identity_verification_page

    verify_email

    expect_verification_completed

    expect_to_see_dashboard_page
  end

  describe 'access to verification endpoints', unless: flow == :saml do
    it_behaves_like 'does not allow unauthorized access to verification endpoints', [:phone, :credit_card]
  end
end

RSpec.shared_examples 'registering a medium risk user with identity verification' do
  |flow: :standard, skip_email_validation: false|
  before do
    sign_up(flow: flow, arkose: { risk: :medium, challenge_shown: true })
  end

  it 'verifies the user' do
    expect_to_see_identity_verification_page

    verify_email unless skip_email_validation

    verify_phone_number(solve_arkose_challenge: true)

    expect_verification_completed

    expect_to_see_dashboard_page
  end

  context 'when the user requests a phone verification exemption' do
    it 'verifies the user' do
      expect_to_see_identity_verification_page

      verify_email unless skip_email_validation

      request_phone_exemption

      solve_arkose_verify_challenge

      verify_credit_card

      # verify_credit_card creates a credit_card verification record &
      # refreshes the page. This causes an automatic redirect to the welcome
      # page, skipping the verification successful badge, and preventing us
      # from calling expect_verification_completed

      expect_to_see_dashboard_page
    end
  end

  describe 'access to verification endpoints', unless: flow == :saml do
    it_behaves_like 'does not allow unauthorized access to verification endpoints', [:credit_card]

    context 'when all prerequisite verification methods have not been completed' do
      unless skip_email_validation
        it_behaves_like 'does not allow unauthorized access to verification endpoints', [:phone]
      end
    end
  end
end

RSpec.shared_examples 'registering a high risk user with identity verification' do
  |flow: :standard, skip_email_validation: false|
  before do
    sign_up(flow: flow, arkose: { risk: :high })
  end

  it 'verifies the user' do
    expect_to_see_identity_verification_page

    verify_email unless skip_email_validation

    verify_phone_number(solve_arkose_challenge: true)

    verify_credit_card

    expect_to_see_dashboard_page
  end

  context 'and the user has a phone verification exemption' do
    it 'verifies the user',
      quarantine: 'https://gitlab.com/gitlab-org/gitlab/-/issues/449030' do
      user.add_phone_number_verification_exemption

      expect_to_see_identity_verification_page

      verify_email unless skip_email_validation

      solve_arkose_verify_challenge

      verify_credit_card

      # verify_credit_card creates a credit_card verification record &
      # refreshes the page. This causes an automatic redirect to the welcome
      # page, skipping the verification successful badge, and preventing us
      # from calling expect_verification_completed

      expect_to_see_dashboard_page
    end
  end

  describe 'access to verification endpoints', unless: flow == :saml do
    context 'when all prerequisite verification methods have been completed' do
      before do
        verify_email unless skip_email_validation

        verify_phone_number(solve_arkose_challenge: true)
      end

      it_behaves_like 'does not allow unauthorized access to verification endpoints', [:phone]
    end

    context 'when some prerequisite verification methods have not been completed' do
      before do
        verify_email unless skip_email_validation
      end

      it_behaves_like 'does not allow unauthorized access to verification endpoints', [:credit_card]
    end

    context 'when all prerequisite verification methods have not been completed' do
      it_behaves_like 'does not allow unauthorized access to verification endpoints', [:credit_card]
    end
  end
end

RSpec.shared_examples 'allows the user to complete registration' do |flow:|
  if flow == :invite
    specify do
      expect(page).to have_current_path(group_path(invitation.group))
      expect(page).to have_content(
        "You have been granted access to the #{invitation.group.name} group with the following role: Developer."
      )
    end
  else
    specify 'completes identity verification and reaches dashboard',
      quarantine: 'https://gitlab.com/gitlab-org/gitlab/-/issues/449030' do
      expect_to_see_identity_verification_page

      verify_email

      expect_verification_completed

      expect_to_see_dashboard_page
    end
  end
end

RSpec.shared_examples 'allows the user to complete registration when Arkose is unavailable' do |flow: :standard|
  context 'when Arkose is disabled via application setting' do
    before do
      stub_application_setting(arkose_labs_enabled: false)
      sign_up(flow: flow, arkose: { disable: true })
    end

    it_behaves_like 'allows the user to complete registration', flow: flow
  end

  context 'when Arkose is down' do
    before do
      sign_up(flow: flow, arkose: { token_verification_response: :failed, service_down: true })
    end

    it_behaves_like 'allows the user to complete registration', flow: flow
  end

  context 'when unable to connect to Arkose' do
    before do
      allow(Gitlab::HTTP).to receive(:perform_request).and_raise(Errno::ECONNREFUSED.new('bad connection'))
      sign_up(flow: flow, arkose: {})
    end

    it_behaves_like 'allows the user to complete registration', flow: flow
  end

  context 'when Arkose returns an unknown client error' do
    before do
      sign_up(flow: flow, arkose: { token_verification_response: :error })
    end

    it_behaves_like 'allows the user to complete registration', flow: flow
  end
end
