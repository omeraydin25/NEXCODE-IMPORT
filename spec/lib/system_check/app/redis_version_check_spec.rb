# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe SystemCheck::App::RedisVersionCheck, :silence_stdout, feature_category: :redis do
  subject(:checker) { described_class.new }

  def redis_class(store_name, params, connection: redis_connection, active: true)
    double(store_name: store_name, params: params, active?: active).tap do |klass|
      allow(klass).to receive(:with).and_yield(connection)
    end
  end

  let(:redis_connection) { double(info: { 'redis_version' => '7.2.4' }) }
  let(:shared_params) { { host: 'redis.example.com', port: 6379, db: 0, password: 'secret' } }

  before do
    allow($stdout).to receive(:puts)
    allow(checker).to receive(:print)
    allow(checker).to receive(:show_error)
    allow(redis_connection).to receive(:call).with('ACL', 'WHOAMI').and_return('default')
    stub_const('Gitlab::Redis::ALL_CLASSES', redis_classes)
  end

  describe '#multi_check' do
    context 'when instances share the same connection settings' do
      let(:cache) { redis_class('Cache', shared_params) }
      let(:shared_state) { redis_class('SharedState', shared_params.merge(connect_timeout: 3)) }
      let(:redis_classes) { [cache, shared_state] }

      it 'checks them once' do
        expect(checker).to receive(:print).with('All instances ... ')
        expect($stdout).to receive(:puts).with(Rainbow('OK (Redis 7.2.4, as default)').green)
        expect(cache).to receive(:with).once
        expect(shared_state).not_to receive(:with)

        checker.multi_check
      end
    end

    context 'when some instances share a connection and others do not' do
      let(:cache) { redis_class('Cache', shared_params) }
      let(:shared_state) { redis_class('SharedState', shared_params) }
      let(:queues) { redis_class('Queues', shared_params.merge(host: 'queues.example.com')) }
      let(:redis_classes) { [cache, shared_state, queues] }

      it 'lists the instances that share each connection' do
        expect(checker).to receive(:print).with('Cache, SharedState ... ')
        expect(checker).to receive(:print).with('Queues ... ')

        checker.multi_check
      end
    end

    context 'when instances use different databases on the same server' do
      let(:cache) { redis_class('Cache', shared_params.merge(db: 1)) }
      let(:sessions) { redis_class('Sessions', shared_params.merge(db: 2)) }
      let(:redis_classes) { [cache, sessions] }

      it 'checks the server once' do
        expect(checker).to receive(:print).with('All instances ... ')
        expect(sessions).not_to receive(:with)

        checker.multi_check
      end
    end

    context 'when instances use different credentials' do
      let(:token_connection) { double(info: { 'redis_version' => '7.2.4' }) }
      let(:descriptor) { { provider: 'azure', username: 'object-id' } }
      let(:cache) { redis_class('Cache', shared_params) }
      let(:queues) do
        redis_class('Queues', shared_params.merge(password: Object.new, custom: { credentials_provider: descriptor }),
          connection: token_connection)
      end

      let(:redis_classes) { [cache, queues] }

      before do
        allow(token_connection).to receive(:call).with('ACL', 'WHOAMI').and_return('object-id')
      end

      it 'checks each one' do
        expect(checker).to receive(:print).with('Cache ... ')
        expect($stdout).to receive(:puts).with(Rainbow('OK (Redis 7.2.4, as default)').green)
        expect(checker).to receive(:print).with('Queues ... ')
        expect($stdout).to receive(:puts).with(Rainbow('OK (Redis 7.2.4, as object-id)').green)

        checker.multi_check
      end
    end

    context 'when instances use the same credentials provider' do
      let(:params) { { host: 'redis.example.com', port: 10000, ssl: true, username: 'object-id' } }
      let(:descriptor) { { provider: 'azure', username: 'object-id' } }
      let(:cache) do
        redis_class('Cache', params.merge(password: Object.new, custom: { credentials_provider: descriptor }))
      end

      let(:queues) do
        redis_class('Queues', params.merge(password: Object.new, custom: { credentials_provider: descriptor.dup }))
      end

      let(:redis_classes) { [cache, queues] }

      it 'checks them once even though each has its own callable password' do
        expect(checker).to receive(:print).with('All instances ... ')
        expect(queues).not_to receive(:with)

        checker.multi_check
      end
    end

    context 'when instances differ only in Sentinel credentials' do
      let(:sentinel_params) { shared_params.merge(name: 'mymaster', sentinels: [{ host: 'sentinel', port: 26379 }]) }
      let(:cache) { redis_class('Cache', sentinel_params.merge(sentinel_password: 'one')) }
      let(:queues) { redis_class('Queues', sentinel_params.merge(sentinel_password: 'two')) }
      let(:redis_classes) { [cache, queues] }

      it 'checks each one' do
        expect($stdout).to receive(:puts).with(Rainbow('OK (Redis 7.2.4, as default)').green).twice
        expect(cache).to receive(:with).once
        expect(queues).to receive(:with).once

        checker.multi_check
      end
    end

    context 'when instances load the same client certificate and key' do
      let(:key) { OpenSSL::PKey::RSA.new(2048) }
      let(:certificate) do
        OpenSSL::X509::Certificate.new.tap do |cert|
          cert.version = 2
          cert.serial = 1
          cert.subject = cert.issuer = OpenSSL::X509::Name.parse('/CN=redis-client')
          cert.public_key = key.public_key
          cert.not_before = Time.current
          cert.not_after = Time.current + 3600
          cert.sign(key, OpenSSL::Digest.new('SHA256'))
        end
      end

      let(:cache) { redis_class('Cache', shared_params.merge(ssl: true, ssl_params: ssl_params)) }
      let(:queues) { redis_class('Queues', shared_params.merge(ssl: true, ssl_params: ssl_params)) }
      let(:redis_classes) { [cache, queues] }

      # @note Each instance reads the files separately, so the objects differ.
      def ssl_params
        {
          cert: OpenSSL::X509::Certificate.new(certificate.to_der),
          key: OpenSSL::PKey.read(key.to_der),
          ca_file: '/etc/gitlab/ssl/ca.pem'
        }
      end

      it 'checks them once' do
        expect(checker).to receive(:print).with('All instances ... ')
        expect(queues).not_to receive(:with)

        checker.multi_check
      end
    end

    context 'when an instance fails to authenticate' do
      let(:failing_connection) { double }
      let(:cache) { redis_class('Cache', shared_params) }
      let(:queues) do
        redis_class('Queues', shared_params.merge(host: 'queues.example.com'), connection: failing_connection)
      end

      let(:redis_classes) { [cache, queues] }

      before do
        allow(failing_connection).to receive(:info).and_raise(StandardError, 'WRONGPASS invalid username-password pair')
      end

      it 'prints FAIL with the error and how to fix it' do
        expect($stdout).to receive(:puts).with(Rainbow('OK (Redis 7.2.4, as default)').green)
        expect($stdout).to receive(:puts).with(Rainbow('FAIL: WRONGPASS invalid username-password pair').red)
        expect(checker).to receive(:show_error).once

        checker.multi_check
      end
    end

    context 'when ACL WHOAMI is unavailable' do
      let(:redis_classes) { [redis_class('Cache', shared_params)] }

      before do
        allow(redis_connection).to receive(:call).with('ACL', 'WHOAMI').and_raise(StandardError, 'unknown command')
      end

      it 'still reports the connection as OK' do
        expect($stdout).to receive(:puts).with(Rainbow('OK (Redis 7.2.4)').green)
        expect(checker).not_to receive(:show_error)

        checker.multi_check
      end
    end

    context 'when checking the server version' do
      using RSpec::Parameterized::TableSyntax

      let(:redis_classes) { [redis_class('Cache', shared_params)] }

      where(:info, :result) do
        { 'redis_version' => nil } |
          "FAIL: Could not retrieve the Redis version. Please check if your settings are correct"
        { 'redis_version' => '5.9.0' } |
          "FAIL: Your Redis version 5.9.0 is not supported anymore. " \
            "Update your Redis server to a version >= #{described_class::RECOMMENDED_REDIS_VERSION}"
        { 'redis_version' => '6.2.14' } |
          "FAIL: Your Redis version 6.2.14 has reached end-of-life (EOL). " \
            "Update your Redis server to a version >= #{described_class::RECOMMENDED_REDIS_VERSION}"
        { 'redis_version' => '7.0.15' } |
          "FAIL: Your Redis version 7.0.15 has reached end-of-life (EOL). " \
            "Update your Redis server to a version >= #{described_class::RECOMMENDED_REDIS_VERSION}"
        { 'redis_version' => '7.2.0' } | "OK (Redis 7.2.0, as default)"
      end

      with_them do
        before do
          allow(redis_connection).to receive(:info).and_return(info)
        end

        it 'reports the result for the version' do
          color = result.start_with?('OK') ? :green : :red
          expect($stdout).to receive(:puts).with(Rainbow(result).public_send(color))

          checker.multi_check
        end
      end
    end

    context 'when the instance is a Redis Cluster' do
      let(:redis_classes) { [redis_class('Cache', shared_params)] }

      before do
        allow(redis_connection).to receive(:info)
          .and_return(["# Server\r\nredis_version:7.2.4\r\n", "# Server\r\nredis_version:7.0.15\r\n"])
      end

      it 'reports the lowest version across the nodes' do
        expect($stdout).to receive(:puts).with(
          Rainbow("FAIL: Your Redis version 7.0.15 has reached end-of-life (EOL). " \
            "Update your Redis server to a version >= #{described_class::RECOMMENDED_REDIS_VERSION}").red
        )

        checker.multi_check
      end
    end

    context 'when an instance is inactive' do
      let(:inactive) { redis_class('Chat', shared_params.merge(host: 'chat.example.com'), active: false) }
      let(:redis_classes) { [redis_class('Cache', shared_params), inactive] }

      it 'skips it' do
        expect(checker).not_to receive(:print).with('Chat ... ')
        expect(inactive).not_to receive(:with)

        checker.multi_check
      end
    end
  end
end
