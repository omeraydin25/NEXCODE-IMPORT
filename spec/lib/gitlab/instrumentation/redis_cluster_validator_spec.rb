# frozen_string_literal: true

# require 'fast_spec_helper' -- this no longer runs under fast_spec_helper
require 'spec_helper'
require 'rspec-parameterized'

RSpec.describe Gitlab::Instrumentation::RedisClusterValidator, feature_category: :scalability do
  include RailsHelpers

  describe '.validate' do
    using RSpec::Parameterized::TableSyntax

    where(:command, :arguments, :keys, :is_valid) do
      :rename | %w[foo bar] | 2 | false
      :RENAME | %w[foo bar] | 2 | false
      'rename' | %w[foo bar] | 2 | false
      'RENAME' | %w[foo bar] | 2 | false
      :rename | %w[iaa ahy] | 2 | true # 'iaa' and 'ahy' hash to the same slot
      :rename | %w[{foo}:1 {foo}:2] | 2 | true
      :rename | %w[foo foo bar] | 2 | true # This is not a valid command but should not raise here
      :mget | %w[foo bar] | 2 | false
      :mget | %w[foo foo bar] | 3 | false
      :mget | %w[foo foo] | 2 | true
      :blpop | %w[foo bar 1] | 2 | false
      :blpop | %w[foo foo 1] | 2 | true
      :mset | %w[foo a bar a] | 2 | false
      :mset | %w[foo a foo a] | 2 | true
      :del | %w[foo bar] | 2 | false
      :del | [%w[foo bar]] | 2 | false # Arguments can be a nested array
      :del | %w[foo foo] | 2 | true
      :hset | %w[foo bar] | 1 | nil # Single key write
      :get | %w[foo] | 1 | nil # Single key read
      :mget | [] | 0 | true # This is invalid, but not because it's a cross-slot command
    end

    with_them do
      it 'reports the command name, key count and cross-slot validity, or nil for single-key commands' do
        args = [[command] + arguments]
        if is_valid.nil?
          expect(described_class.validate(args)).to be_nil
        else
          expect(described_class.validate(args)[:valid]).to eq(is_valid)
          expect(described_class.validate(args)[:allowed]).to be(false)
          expect(described_class.validate(args)[:command_name]).to eq(command.to_s.upcase)
          expect(described_class.validate(args)[:key_count]).to eq(keys)
        end
      end
    end

    context 'with a single command with one argument' do
      where(:name, :argument, :output) do
        :exists | 'k' | { valid: true, key_count: 1, command_name: 'EXISTS', allowed: false }
        'del' | 'k' | { valid: true, key_count: 1, command_name: 'DEL', allowed: false }
        'MGET' | '{k}:1' | { valid: true, key_count: 1, command_name: 'MGET', allowed: false }
        :sunion | 'k' | { valid: true, key_count: 1, command_name: 'SUNION', allowed: false }
        :mset | 'k' | { valid: true, key_count: 1, command_name: 'MSET', allowed: false }
        :blpop | 'k' | { valid: true, key_count: 0, command_name: 'BLPOP', allowed: false }
        :bitop | 'and' | { valid: true, key_count: 0, command_name: 'BITOP', allowed: false }
        :unknowncmd | 'k' | { valid: true, key_count: 0, command_name: 'UNKNOWNCMD', allowed: false }
        :eval | 'script' | { valid: true, key_count: 0, command_name: 'EVAL', allowed: false }
        :get | 'k' | nil
      end

      with_them do
        it 'returns the same result as the multi-key path without extracting keys' do
          expect(described_class).not_to receive(:extract_keys)

          expect(described_class.validate([[name, argument]])).to eq(output)
        end
      end

      it 'matches the multi-key path for every multi-key command' do
        described_class::REDIS_COMMANDS.each do |name, positions|
          next if positions[:single_key]

          keys = described_class.send(:extract_keys, [name, 'k'])

          expect(described_class.validate([[name, 'k']]))
            .to eq({ valid: true, key_count: keys.size, command_name: name, allowed: false })
        end
      end

      it 'reports allowed cross-slot commands' do
        expect(described_class.allow_cross_slot_commands { described_class.validate([%w[del k]]) })
          .to eq({ valid: true, key_count: 1, command_name: 'DEL', allowed: true })
      end
    end

    where(:arguments, :should_raise, :output) do
      [
        [
          [[:get, "foo"], [:get, "bar"]],
          true,
          { valid: false, key_count: 2, command_name: 'PIPELINE/MULTI', allowed: false }
        ],
        [
          [[:get, "foo"], [:mget, "foo", "bar"]],
          true,
          { valid: false, key_count: 3, command_name: 'PIPELINE/MULTI', allowed: false }
        ],
        [
          [[:get, "{foo}:name"], [:get, "{foo}:profile"]],
          false,
          { valid: true, key_count: 2, command_name: 'PIPELINE/MULTI', allowed: false }
        ],
        [
          [[:del, "foo"], [:del, "bar"]],
          true,
          { valid: false, key_count: 2, command_name: 'PIPELINE/MULTI', allowed: false }
        ],
        [
          [],
          false,
          nil # pipeline or transaction opened and closed without ops
        ]
      ]
    end

    with_them do
      it 'returns the cross-slot validation result for the pipelined commands' do
        expect(described_class.validate(arguments)).to eq(output)
      end
    end
  end

  describe '.allow_cross_slot_commands' do
    it 'skips validation for allowed commands' do
      expect(
        described_class.allow_cross_slot_commands do
          described_class.validate([[:mget, 'foo', 'bar']])
        end
      ).to eq({ valid: false, key_count: 2, command_name: 'MGET', allowed: true })
    end

    it 'allows nested invocation' do
      expect(
        described_class.allow_cross_slot_commands do
          described_class.allow_cross_slot_commands do
            described_class.validate([[:mget, 'foo', 'bar']])
          end

          described_class.validate([[:mget, 'foo', 'bar']])
        end
      ).to eq({ valid: false, key_count: 2, command_name: 'MGET', allowed: true })
    end
  end
end
