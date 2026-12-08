# frozen_string_literal: true

RSpec.shared_examples "sets provider_2FA session variable according to bypass_two_factor return value" do
  context 'when method returns true' do
    it "sets value as true" do
      allow_next_instance_of(Gitlab::Auth::OAuth::User) do |instance|
        allow(instance).to receive(:bypass_two_factor?).and_return(true)
      end

      post provider

      expect(session[:provider_2FA]).to be(true)
    end
  end

  context 'when method returns false' do
    it "sets value to nil" do
      allow_next_instance_of(Gitlab::Auth::OAuth::User) do |instance|
        allow(instance).to receive(:bypass_two_factor?).and_return(false)
      end

      post provider

      expect(session[:provider_2FA]).to be_nil
    end
  end
end

RSpec.shared_examples 'omniauth sign in that remembers user' do
  before do
    stub_omniauth_setting(allow_bypass_two_factor: allow_bypass_two_factor)
    (request.env['omniauth.params'] ||= {}).deep_merge!('remember_me' => omniauth_params_remember_me)
  end

  if params[:call_remember_me]
    it 'calls devise method remember_me' do
      expect(controller).to receive(:remember_me).with(user).and_call_original

      post_action
    end
  else
    it 'does not calls devise method remember_me' do
      expect(controller).not_to receive(:remember_me)

      post_action
    end
  end
end

RSpec.shared_examples 'omniauth sign in that remembers user with two factor enabled' do
  using RSpec::Parameterized::TableSyntax

  subject(:post_action) { post provider }

  where(:allow_bypass_two_factor, :omniauth_params_remember_me, :call_remember_me) do
    true  | '1' | true
    true  | '0' | false
    true  | nil | false
    false  | '1' | false
    false  | '0' | false
    false  | nil | false
  end

  with_them do
    it_behaves_like 'omniauth sign in that remembers user'
  end
end

RSpec.shared_examples 'omniauth sign in that remembers user with two factor disabled' do
  context "when user selects remember me for omniauth sign in flow" do
    using RSpec::Parameterized::TableSyntax

    subject(:post_action) { post provider }

    where(:allow_bypass_two_factor, :omniauth_params_remember_me, :call_remember_me) do
      true  | '1' | true
      true  | '0' | false
      true  | nil | false
      false  | '1' | true
      false  | '0' | false
      false  | nil | false
    end

    with_them do
      it_behaves_like 'omniauth sign in that remembers user'
    end
  end
end

RSpec.shared_examples 'when user has dismissed broadcast messages' do
  let_it_be(:message_banner) { create(:broadcast_message, broadcast_type: :banner) }
  let_it_be(:message_notification) { create(:broadcast_message, broadcast_type: :notification) }
  let_it_be(:other_message) { create(:broadcast_message, broadcast_type: :banner) }

  before do
    create(:broadcast_message_dismissal, broadcast_message: message_banner, user: user)
    create(:broadcast_message_dismissal, broadcast_message: message_notification, user: user)
    create(:broadcast_message_dismissal, broadcast_message: other_message)

    sign_in user
  end

  it 'creates dismissed cookies based on db records' do
    expect(cookies["hide_broadcast_message_#{message_banner.id}"]).to be_nil
    expect(cookies["hide_broadcast_message_#{message_notification.id}"]).to be_nil
    expect(cookies["hide_broadcast_message_#{other_message.id}"]).to be_nil

    post_action

    expect(cookies["hide_broadcast_message_#{message_banner.id}"].to_s).to eq('true')
    expect(cookies["hide_broadcast_message_#{message_notification.id}"].to_s).to eq('true')
    expect(cookies["hide_broadcast_message_#{other_message.id}"]).to be_nil
  end
end
