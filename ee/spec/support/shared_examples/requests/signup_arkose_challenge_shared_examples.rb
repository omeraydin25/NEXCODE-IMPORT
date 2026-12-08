# frozen_string_literal: true

RSpec.shared_examples 'creates a user with ArkoseLabs risk band on signup request' do
  let(:arkose_labs_params) { { arkose_labs_token: 'arkose-labs-token' } }
  let(:params) { { user: user_attrs }.merge(arkose_labs_params) }

  before do
    stub_arkose_token_verification(token_verification_response: :success)
  end

  subject(:create_user) { post registration_path, params: params }

  shared_examples 'creates the user' do
    it 'creates the user' do
      create_user

      created_user = User.find_by_email(user_attrs[:email])
      expect(created_user).not_to be_nil
    end
  end

  shared_examples 'renders new action with an alert flash' do
    it 'renders new action with an alert flash', :aggregate_failures do
      create_user

      expect(flash[:alert]).to eq(
        s_('Session|There was a error loading the user verification challenge. Refresh to try again.')
      )
      expect(response).to render_template(:new)
    end
  end

  shared_examples 'skips verification and data recording' do
    it 'skips verification and data recording', :aggregate_failures do
      expect(Arkose::RecordUserDataService).not_to receive(:new)

      create_user

      expect(WebMock).not_to have_requested(:post, 'https://verify-api.arkoselabs.com/api/v4/verify/')
    end
  end

  shared_examples 'assumes low risk for the user' do |reason|
    it 'assumes low risk for the user' do
      create_user

      expect(User.find_by_email(user_attrs[:email]).custom_attributes)
        .to contain_exactly(
          have_attributes(key: IdentityVerification::UserRiskProfile::ASSUMED_LOW_RISK_ATTR_KEY, value: reason)
        )
    end
  end

  context 'when arkose verification succeeds' do
    it_behaves_like 'creates the user'

    it "records the user's data from Arkose Labs and logs the event", :aggregate_failures do
      allow(Gitlab::AppLogger).to receive(:info)

      expect { create_user }.to change { UserCustomAttribute.count }.from(0)

      expect(Gitlab::AppLogger).to have_received(:info).with(
        hash_including(message: 'Arkose challenge solved')
      )

      expect(Gitlab::AppLogger).to have_received(:info).with(
        hash_including(message: 'Arkose risk band assigned to user')
      )
    end
  end

  context 'when the submitted email is not normalized' do
    let(:params) { { user: user_attrs.merge(email: " #{user_attrs[:email].upcase} ") }.merge(arkose_labs_params) }

    it 'sends the normalized email address to Arkose Labs' do
      expect(Arkose::TokenVerificationService).to receive(:new)
        .with(
          session_token: 'arkose-labs-token', user: nil, email: user_attrs[:email].downcase,
          username: user_attrs[:username], user_agent: anything
        )
        .and_call_original

      create_user
    end
  end

  context 'when user is not persisted' do
    before do
      create(:user, email: user_attrs[:email])
    end

    it "does not record the user's data from Arkose Labs" do
      expect(Arkose::RecordUserDataService).not_to receive(:new)

      # try to create a user with duplicate email
      create_user
    end
  end

  context 'when feature is disabled' do
    before do
      stub_application_setting(arkose_labs_enabled: false)
      allow(::AntiAbuse::IdentityVerification::Settings).to receive(:arkose_challenge_required?).and_return(false)
    end

    it_behaves_like 'creates the user'

    it_behaves_like 'skips verification and data recording'

    it 'does not assume a risk level for the user' do
      create_user

      expect(User.find_by_email(user_attrs[:email]).custom_attributes).to be_empty
    end

    context 'when reCAPTCHA is enabled' do
      before do
        stub_application_setting(recaptcha_enabled: true)
      end

      it_behaves_like 'creates the user'

      context 'when reCAPTCHA verification fails' do
        before do
          allow_next_instance_of(described_class) do |controller|
            allow(controller).to receive(:verify_recaptcha).and_return(false)
          end
        end

        it 'does not create the user' do
          create_user

          expect(User.find_by(email: user_attrs[:email])).to be_nil
          expect(flash[:alert]).to eq(_('There was an error with the reCAPTCHA. Please solve the reCAPTCHA again.'))
        end
      end
    end
  end

  context 'when Arkose is enabled but unavailable' do
    before do
      allow(::AntiAbuse::IdentityVerification::Settings).to receive_messages(
        arkose_challenge_required?: false,
        arkose_fallback_required?: true
      )
    end

    it_behaves_like 'creates the user'

    it 'skips token verification' do
      create_user

      expect(WebMock).not_to have_requested(:post, 'https://verify-api.arkoselabs.com/api/v4/verify/')
    end

    it_behaves_like 'assumes low risk for the user', 'Arkose is unavailable'
  end

  context 'when Arkose denies token verification' do
    context 'when arkose is operational' do
      before do
        stub_arkose_token_verification(token_verification_response: :failed, service_down: false)
      end

      it_behaves_like 'renders new action with an alert flash'

      it 'does not create the user' do
        create_user

        expect(User.find_by_email(user_attrs[:email])).to be_nil
      end

      it 'logs the event' do
        allow(Gitlab::AppLogger).to receive(:info)
        expect(Gitlab::AppLogger).to receive(:info).with(
          hash_including(
            message: 'Arkose was unable to verify the token'
          )
        )

        create_user
      end
    end

    context 'when arkose is experiencing an outage' do
      before do
        stub_arkose_token_verification(token_verification_response: :failed, service_down: true)
      end

      it_behaves_like 'creates the user'
      it_behaves_like 'assumes low risk for the user', 'Arkose is down'
    end
  end

  context 'when the Arkose response is unexpected' do
    before do
      stub_arkose_token_verification(token_verification_response: :error)
    end

    it_behaves_like 'creates the user'
    it_behaves_like 'assumes low risk for the user', 'Unrecoverable Arkose error'
  end

  context 'when the challenge is not solved' do
    context 'when arkose is operational' do
      before do
        stub_arkose_token_verification(token_verification_response: :unsolved, service_down: false)
      end

      it_behaves_like 'renders new action with an alert flash'

      it 'skips data recording' do
        expect(Arkose::RecordUserDataService).not_to receive(:new)

        create_user
      end

      it 'logs the event' do
        allow(Gitlab::AppLogger).to receive(:info)
        expect(Gitlab::AppLogger).to receive(:info).with(
          hash_including(
            message: 'Arkose challenge not solved'
          )
        )

        create_user
      end
    end

    context 'when arkose is experiencing an outage' do
      before do
        stub_arkose_token_verification(token_verification_response: :unsolved, service_down: true)
      end

      it_behaves_like 'creates the user'
      it_behaves_like 'assumes low risk for the user', 'Arkose is down'

      it 'logs the event' do
        allow(Gitlab::AppLogger).to receive(:info)
        expect(Gitlab::AppLogger).to receive(:info).with(
          hash_including(
            message: 'Arkose challenge skipped',
            reason: 'Arkose is experiencing an outage',
            username: user_attrs[:username]
          )
        )

        create_user
      end
    end
  end
end
