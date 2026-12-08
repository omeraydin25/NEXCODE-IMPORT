# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Middleware::Go, feature_category: :source_code_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from go_spec.rb by topic
  let(:app) { double(:app) }
  let(:middleware) { described_class.new(app) }
  let(:instance_host) { 'localhost' }
  let(:instance_url) { "http://#{instance_host}" }
  let(:env) do
    {
      'rack.input' => '',
      'REQUEST_METHOD' => 'GET'
    }
  end

  before do
    stub_config_setting(url: instance_url)
    stub_config_setting(host: instance_host)
  end

  describe '#call' do
    describe 'when go-get=1' do
      before do
        env['QUERY_STRING'] = 'go-get=1'
        env['PATH_INFO'] = "/#{path}"
      end

      context 'with HTTP disabled' do
        before do
          stub_application_setting(enabled_git_access_protocol: 'ssh')
        end

        include_examples 'go-get=1', enabled_protocol: :ssh
      end
    end
  end
end
