# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Instrumentation::RedisVersionValidator, :clean_gitlab_redis_shared_state, feature_category: :redis do
  using RSpec::Parameterized::TableSyntax

  describe '.newer_commands' do
    where(:command, :expected) do
      %w[get key]                         | []
      [:expire, 'key', 60]                | []
      %w[expire key 60 NX]                | ['EXPIRE NX (7.0)']
      %w[pexpire key 60 gt]               | ['PEXPIRE GT (7.0)']
      %w[zmscore key a b]                 | ['ZMSCORE (6.2)']
      %w[getdel key]                      | ['GETDEL (6.2)']
      %w[set GET GET]                     | []
      %w[set key value EX 60 NX]          | []
      %w[set key value EX 60 GET]         | ['SET GET (6.2)']
      %w[zadd key NX 1 member]            | []
      %w[zadd key XX CH GT 1 member]      | ['ZADD GT (6.2)']
      %w[zadd key 1 GT]                   | []
      %w[zrange key 0 -1 WITHSCORES]      | []
      %w[zrange REV 0 -1]                 | []
      %w[zrange key 0 -1 REV WITHSCORES]  | ['ZRANGE REV (6.2)']
      %w[rpop key]                        | []
      %w[rpop key 10]                     | ['RPOP with an extra argument (6.2)']
      %w[flushdb]                         | []
      %w[flushdb SYNC]                    | ['FLUSHDB SYNC (6.2)']
      ['eval', "return redis.call('ZADD', KEYS[1], ARGV[1], ARGV[2])", 1, 'key'] | []
      ['eval', "return redis.call('pexpiretime', KEYS[1])", 1, 'key'] | ['PEXPIRETIME (7.0) in Lua']
      ['eval', "redis.call(\"ZRANGE\", KEYS[1], 0, -1, 'REV')", 1, 'key'] | ['ZRANGE REV (6.2) in Lua']
      ['eval', "redis.pcall('expire', KEYS[1], 5, 'NX')", 1, 'key'] | ['EXPIRE NX (7.0) in Lua']
      ['eval', "redis.call('expire', KEYS[1], tonumber(ARGV[1]), 'NX')", 1, 'key'] | ['EXPIRE NX (7.0) in Lua']
      ['eval', "redis.call('expire', KEYS[1], 5) redis.call('set', KEYS[1], 'NX')", 1, 'key'] | []
    end

    with_them do
      it { expect(described_class.newer_commands(command)).to eq(expected) }
    end

    it 'accepts the Gitlab::Redis::Compat scripts' do
      scripts = Gitlab::Redis::Compat.constants.map { |name| Gitlab::Redis::Compat.const_get(name, false) }

      scripts.each do |script|
        expect(described_class.newer_commands(['eval', script, 1, 'key'])).to be_empty
      end
    end
  end

  describe '.validate!' do
    def with_redis(&block)
      Gitlab::Redis::SharedState.with(&block)
    end

    context 'when called from application code' do
      before do
        allow(described_class).to receive(:find_caller_path).and_return('app/models/example.rb')
      end

      it 'raises for a newer option' do
        expect { with_redis { |redis| redis.expire('key', 60, nx: true) } }
          .to raise_error(described_class::UnsupportedCommandError, %r{EXPIRE NX \(7\.0\).*app/models/example\.rb})
      end

      it 'raises for a newer command in a pipeline' do
        expect { with_redis { |redis| redis.pipelined { |p| [p.get('key'), p.zmscore('key', 'a')] } } }
          .to raise_error(described_class::UnsupportedCommandError, /ZMSCORE \(6\.2\)/)
      end

      it 'raises through code that rescues errors' do
        expect { with_redis { |redis| redis.zmscore('key', 'a') rescue nil } } # rubocop:disable Style/RescueModifier -- what app code might do
          .to raise_error(described_class::UnsupportedCommandError)
      end

      it 'does not raise for commands Redis 6.0 supports' do
        expect { with_redis { |redis| redis.multi { |multi| [multi.set('key', 1), multi.expire('key', 60)] } } }
          .not_to raise_error
      end

      it 'does not raise outside of tests' do
        stub_rails_env('production')

        expect { with_redis { |redis| redis.zmscore('key', 'a') } }.not_to raise_error
      end
    end

    it 'does not raise for an allowed caller' do
      allow(described_class).to receive(:find_caller_path).and_return(described_class::ALLOWED_CALLERS.each_key.first)

      expect { with_redis { |redis| redis.zmscore('key', 'a') } }.not_to raise_error
    end

    it 'names the application file that sent the command' do
      Tempfile.create(%w[redis_version_validator_caller .rb], Rails.root.join('tmp')) do |file|
        file.write("->(redis) { redis.zmscore('key', 'a') }")
        file.flush
        caller_path = "tmp/#{File.basename(file.path)}"
        send_command = eval(File.read(file.path), binding, file.path) # rubocop:disable Security/Eval -- the file is ours

        expect { with_redis { |redis| send_command.call(redis) } }
          .to raise_error(described_class::UnsupportedCommandError, /called from #{Regexp.escape(caller_path)}\./)
      end
    end

    it 'raises when no application file sent the command' do
      eval_location = instance_double(Thread::Backtrace::Location, absolute_path: nil, path: '(eval)')
      allow(described_class).to receive(:caller_locations).and_return([eval_location])

      expect { described_class.validate!([%w[zmscore key a]]) }
        .to raise_error(described_class::UnsupportedCommandError, /called from unknown\./)
    end

    it 'does not raise when called from a spec' do
      expect { with_redis { |redis| redis.zmscore('key', 'a') } }.not_to raise_error
    end
  end
end
