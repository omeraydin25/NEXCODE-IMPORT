# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Middleware::HandleIpSpoofAttackError, feature_category: :user_management do
  let(:app) { instance_double(Proc, call: [200, {}, ['OK']]) }
  let(:stack) { ActionDispatch::RemoteIp.new(described_class.new(app)) }

  def env_for(headers)
    Rack::MockRequest.env_for('/', headers)
  end

  it 'passes the request to the app when the IP headers agree' do
    response = stack.call(env_for('HTTP_CLIENT_IP' => '1.2.3.4', 'HTTP_X_FORWARDED_FOR' => '1.2.3.4'))

    expect(response).to eq([200, {}, ['OK']])
  end

  context 'when Client-Ip and X-Forwarded-For conflict' do
    let(:env) { env_for('HTTP_CLIENT_IP' => '1.2.3.4', 'HTTP_X_FORWARDED_FOR' => '5.6.7.8') }

    it 'returns 400 without calling the app', :aggregate_failures do
      expect(Gitlab::ErrorTracking).to receive(:log_exception)
        .with(instance_of(ActionDispatch::RemoteIp::IpSpoofAttackError))
      expect(app).not_to receive(:call)

      expect(stack.call(env)).to eq([400, { 'Content-Type' => 'text/plain' }, ['Bad Request']])
    end

    context 'when the return_bad_request_for_ip_spoofing flag is disabled' do
      before do
        stub_feature_flags(return_bad_request_for_ip_spoofing: false)
      end

      it 'passes the request to the app without reading the IP', :aggregate_failures do
        expect(Gitlab::ErrorTracking).not_to receive(:log_exception)

        expect(stack.call(env)).to eq([200, {}, ['OK']])
      end
    end
  end

  it 'passes through other exceptions raised by the app' do
    allow(app).to receive(:call).and_raise(StandardError, 'error')

    expect { stack.call(env_for({})) }.to raise_error(StandardError, 'error')
  end

  it 'runs directly after RemoteIp and outside ShowExceptions', :aggregate_failures do
    middlewares = Rails.application.middleware.middlewares

    expect(middlewares.index(described_class)).to eq(middlewares.index(ActionDispatch::RemoteIp) + 1)
    expect(middlewares.index(described_class)).to be < middlewares.index(ActionDispatch::ShowExceptions)
  end
end
