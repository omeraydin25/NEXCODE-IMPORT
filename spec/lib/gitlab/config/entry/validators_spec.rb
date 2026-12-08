# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Config::Entry::Validators, feature_category: :pipeline_composition do
  let(:klass) do
    Class.new do
      include ActiveModel::Validations
      include Gitlab::Config::Entry::Validators
    end
  end

  let(:instance) { klass.new }

  describe described_class::MutuallyExclusiveKeysValidator do
    using RSpec::Parameterized::TableSyntax

    before do
      klass.instance_eval do
        validates :config, mutually_exclusive_keys: [:foo, :bar]
      end

      allow(instance).to receive(:config).and_return(config)
    end

    where(:context, :config, :valid_result) do
      'with mutually exclusive keys' | { foo: 1, bar: 2 } | false
      'without mutually exclusive keys' | { foo: 1 } | true
      'without mutually exclusive keys' | { bar: 1 } | true
      'with other keys' | { foo: 1, baz: 2 } | true
    end

    with_them do
      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)

        unless valid_result
          expect(instance.errors.messages_for(:config)).to include(/these keys cannot be used together: foo, bar/)
        end
      end
    end
  end

  describe described_class::DisallowedKeysValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :disallowed_keys, :ignore_nil, :valid_result) do
      { foo: '1' }                     | 'foo'      | false | false
      { foo: '1', bar: '2', baz: '3' } | 'foo, bar' | false | false
      { baz: '1', qux: '2' }           | ''         | false | true
      { foo: nil }                     | 'foo'      | false | false
      { foo: nil, bar: '2', baz: '3' } | 'foo, bar' | false | false
      { foo: nil, bar: nil, baz: '3' } | 'foo, bar' | false | false
      { baz: nil, qux: nil }           | ''         | false | true
      { foo: '1' }                     | 'foo'      | true  | false
      { foo: '1', bar: '2', baz: '3' } | 'foo, bar' | true  | false
      { baz: '1', qux: '2' }           | ''         | true  | true
      { foo: nil }                     | ''         | true  | true
      { foo: nil, bar: '2', baz: '3' } | 'bar'      | true  | false
      { foo: nil, bar: nil, baz: '3' } | ''         | true  | true
      { baz: nil, qux: nil }           | ''         | true  | true
    end

    with_them do
      before do
        klass.instance_variable_set(:@ignore_nil, ignore_nil)

        klass.instance_eval do
          validates :config, disallowed_keys: {
            in: %i[foo bar],
            ignore_nil: @ignore_nil # rubocop:disable RSpec/InstanceVariable
          }
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)

        unless valid_result
          expect(instance.errors.messages_for(:config)).to include "contains disallowed keys: #{disallowed_keys}"
        end
      end
    end

    context 'when custom message is provided' do
      before do
        klass.instance_eval do
          validates :config, disallowed_keys: {
            in: %i[foo bar],
            message: 'custom message'
          }
        end

        allow(instance).to receive(:config).and_return({ foo: '1' })
      end

      it 'returns the custom message when invalid' do
        expect(instance).not_to be_valid
        expect(instance.errors.messages_for(:config)).to include "custom message: foo"
      end
    end
  end

  describe described_class::OnlyOneOfKeysValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :valid_result) do
      { foo: '1' }                     | true
      { foo: '1', bar: '2', baz: '3' } | false
      { bar: '2' }                     | true
      { foo: '1' }                     | true
      {}                               | false
      { baz: '3' }                     | false
    end

    with_them do
      before do
        klass.instance_eval do
          validates :config, only_one_of_keys: %i[foo bar]
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)

        unless valid_result
          expect(instance.errors.messages_for(:config)).to(
            include "must use exactly one of these keys: foo, bar"
          )
        end
      end
    end
  end

  describe described_class::ScalarValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :valid_result) do
      'string' | true
      :symbol  | true
      true     | true
      false    | true
      2        | true
      2.2      | true
      []       | false
      {}       | false
    end

    with_them do
      before do
        klass.instance_eval do
          validates :config, scalar: %i[foo bar]
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)
        expect(instance.errors.messages_for(:config)).to contain_exactly('must be a scalar') unless valid_result
      end
    end
  end

  describe described_class::VariablesValidator do
    using RSpec::Parameterized::TableSyntax

    context 'with array_values: false (default)' do
      before do
        klass.instance_eval do
          validates :config, variables: true
        end

        allow(instance).to receive(:config).and_return(config)
      end

      where(:config, :valid_result) do
        { foo: 'bar' }             | true
        { foo: '' }                | true
        { foo: nil }               | false
        { 'foo' => 'bar' }         | true
        { 'foo' => '' }            | true
        { foo: 'bar', baz: 'qux' } | true
        { foo: '', baz: '' }       | true
        { 123 => 'bar' }           | true
        { foo: 123 }               | true
        { nil => 'bar' }           | false
        []                         | false
        'string'                   | false
      end

      with_them do
        it 'validates the instance' do
          expect(instance.valid?).to be(valid_result)

          unless valid_result
            expect(instance.errors.messages_for(:config)).to include(/should be a hash of key value pairs/)
          end
        end
      end
    end

    context 'with array_values: true' do
      before do
        klass.instance_eval do
          validates :config, variables: { array_values: true }
        end

        allow(instance).to receive(:config).and_return(config)
      end

      where(:config, :valid_result) do
        { foo: 'bar' }                | true
        { foo: ['bar'] }              | true
        { foo: '' }                   | true
        { foo: [''] }                 | true
        { foo: nil }                  | false
        { 'foo' => 'bar' }            | true
        { 'foo' => ['bar'] }          | true
        { 'foo' => '' }               | true
        { 'foo' => [''] }             | true
        { foo: 'bar', baz: 'qux' }    | true
        { foo: ['bar'], baz: ['qux'] } | true
        { foo: '', baz: '' }          | true
        { foo: [''], baz: [''] }      | true
        { 123 => 'bar' }              | true
        { foo: 123 }                  | true
        { foo: [123] }                | true
        { nil => 'bar' }              | false
        []                            | false
        'string'                      | false
      end

      with_them do
        it 'validates the instance' do
          expect(instance.valid?).to be(valid_result)

          unless valid_result
            expect(instance.errors.messages_for(:config))
              .to include(/should be a hash of key value pairs, value can be an array/)
          end
        end
      end
    end

    context 'with array_values: true and allow_hash_values: true' do
      before do
        klass.instance_eval do
          validates :config, variables: { array_values: true, allow_hash_values: true }
        end

        allow(instance).to receive(:config).and_return(config)
      end

      where(:config, :valid_result) do
        { foo: { bar: 'baz' } }          | true
        { foo: [{ bar: 'baz' }, 'qux'] } | true
        { foo: ['bar'] }                 | true
        { foo: 1.5 }                     | false
        { foo: [nil] }                   | false
        { foo: nil }                     | false
      end

      with_them do
        it 'validates the instance' do
          expect(instance.valid?).to be(valid_result)
        end
      end
    end

    context 'with array_values: true and hash values not allowed' do
      before do
        klass.instance_eval do
          validates :config, variables: { array_values: true }
        end

        allow(instance).to receive(:config).and_return({ foo: [{ bar: 'baz' }] })
      end

      it 'is invalid' do
        expect(instance.valid?).to be(false)
      end
    end
  end

  describe described_class::ArrayOfIntegersOrIntegerValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :valid_result) do
      1        | true
      0        | true
      [1, 2]   | true
      []       | true
      '1'      | false
      1.5      | false
      nil      | false
      [1, '2'] | false
      [[1]]    | false
      { a: 1 } | false
    end

    with_them do
      before do
        klass.instance_eval do
          validates :config, array_of_integers_or_integer: true
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)

        unless valid_result
          expect(instance.errors.messages_for(:config))
            .to contain_exactly('should be an array of integers or an integer')
        end
      end
    end
  end

  describe described_class::BooleanValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :valid_result) do
      true   | true
      false  | true
      nil    | false
      'true' | false
      0      | false
      {}     | false
    end

    with_them do
      before do
        klass.instance_eval do
          validates :config, boolean: true
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)

        unless valid_result
          expect(instance.errors.messages_for(:config))
            .to contain_exactly('should be a boolean value')
        end
      end
    end
  end

  describe described_class::HashOrBooleanValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :valid_result) do
      true     | true
      false    | true
      {}       | true
      { a: 1 } | true
      nil      | false
      'true'   | false
      []       | false
    end

    with_them do
      before do
        klass.instance_eval do
          validates :config, hash_or_boolean: true
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)

        unless valid_result
          expect(instance.errors.messages_for(:config))
            .to contain_exactly('should be a hash or a boolean value')
        end
      end
    end
  end

  describe described_class::StringValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :valid_result) do
      'string' | true
      ''       | true
      :symbol  | true
      nil      | false
      1        | false
      true     | false
      []       | false
      {}       | false
    end

    with_them do
      before do
        klass.instance_eval do
          validates :config, string: true
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)

        unless valid_result
          expect(instance.errors.messages_for(:config))
            .to contain_exactly('should be a string or symbol')
        end
      end
    end
  end

  describe described_class::KeyValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :error_message) do
      'key'     | nil
      :key      | nil
      '.key'    | nil
      'a/b'     | 'cannot contain the "/" character'
      'a%2Fb'   | 'cannot contain the "/" character'
      '.'       | 'cannot be "." or ".."'
      '..'      | 'cannot be "." or ".."'
      '%2E%2E'  | 'cannot be "." or ".."'
      nil       | 'should be a string or symbol'
      1         | 'should be a string or symbol'
      ['key']   | 'should be a string or symbol'
    end

    with_them do
      before do
        klass.instance_eval do
          validates :config, key: true
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(error_message.nil?)

        expect(instance.errors.messages_for(:config)).to contain_exactly(error_message) if error_message
      end
    end
  end

  describe described_class::ArrayOfStringsValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :valid_result) do
      %w[a b]    | true
      ['a', :b]  | true
      []         | true
      'a'        | false
      nil        | false
      ['a', 1]   | false
      ['a', nil] | false
      [['a']]    | false
      { a: 'b' } | false
    end

    with_them do
      before do
        klass.instance_eval do
          validates :config, array_of_strings: true
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)

        unless valid_result
          expect(instance.errors.messages_for(:config))
            .to contain_exactly('should be an array of strings')
        end
      end
    end

    context 'with a format' do
      where(:config, :error_message) do
        %w[a1 b2] | nil
        %w[a1 b]  | 'contains elements that do not match the format'
        ['a1', 1] | 'should be an array of strings'
      end

      with_them do
        before do
          klass.instance_eval do
            validates :config, array_of_strings: { with: /\d/ }
          end

          allow(instance).to receive(:config).and_return(config)
        end

        it 'validates the instance' do
          expect(instance.valid?).to be(error_message.nil?)

          expect(instance.errors.messages_for(:config)).to contain_exactly(error_message) if error_message
        end
      end
    end
  end

  describe described_class::ArrayOfStringsOrStringValidator do
    using RSpec::Parameterized::TableSyntax

    where(:config, :valid_result) do
      'a'        | true
      :a         | true
      %w[a b]    | true
      []         | true
      nil        | false
      1          | false
      ['a', 1]   | false
      [['a']]    | false
      { a: 'b' } | false
    end

    with_them do
      before do
        klass.instance_eval do
          validates :config, array_of_strings_or_string: true
        end

        allow(instance).to receive(:config).and_return(config)
      end

      it 'validates the instance' do
        expect(instance.valid?).to be(valid_result)

        unless valid_result
          expect(instance.errors.messages_for(:config))
            .to contain_exactly('should be an array of strings or a string')
        end
      end
    end
  end

  describe described_class::DurationValidator do
    using RSpec::Parameterized::TableSyntax

    describe '#validate_each' do
      context 'when variable is allowed' do
        before do
          klass.instance_eval do
            validates :config, duration: { variable: true }
          end

          allow(instance).to receive(:config).and_return(config)
        end

        where(:config, :valid_result) do
          '30s'                 | true
          '42'                  | true
          '42 seconds'          | true
          '3 mins 4 sec'        | true
          '2 hrs 20 min'        | true
          '2h20min'             | true
          '6 mos 1 day'         | true
          '47 yrs 6 mos and 4d' | true
          '3 weeks and 2 days'  | true
          '$DURATION'           | true
          '${DURATION}'         | true
          '%DURATION%'          | true
          '1$DURATION'          | true
          'invalid'             | false
          ''                    | false
        end

        with_them do
          it 'validates the duration with variables' do
            expect(instance.valid?).to eq(valid_result)

            expect(instance.errors.messages_for(:config)).to include(/should be a duration/) unless valid_result
          end
        end
      end

      context 'when variable is not allowed and limit is set' do
        before do
          klass.instance_eval do
            validates :config, duration: { limit: '1h' }
          end

          allow(instance).to receive(:config).and_return(config)
        end

        where(:config, :valid_result, :error_message) do
          '30m'       | true  | nil
          '2h'        | false | 'should not exceed the limit'
          'invalid'   | false | 'should be a duration'
          '$DURATION' | false | 'should be a duration'
          ''          | false | 'should be a duration'
        end

        with_them do
          it 'validates duration and applies limit' do
            expect(instance.valid?).to eq(valid_result)

            expect(instance.errors.messages_for(:config)).to include(/#{error_message}/) unless valid_result
          end
        end

        context 'with a valid duration' do
          let(:config) { '30m' }

          it 'parses the value once and does not parse the limit again' do
            expect(ChronicDuration).to receive(:parse).once.with('30m').and_call_original

            expect(instance).to be_valid
          end
        end
      end

      context 'when the limit uses the custom parser' do
        let(:parser) do
          Module.new do
            def self.validate_duration(value)
              value == 'max' ? 1.hour.to_i : ChronicDuration.parse(value)
            end
          end
        end

        before do
          duration_parser = parser

          klass.instance_eval do
            validates :config, duration: { parser: duration_parser, limit: 'max' }
          end

          allow(instance).to receive(:config).and_return(config)
        end

        where(:config, :valid_result, :error_message) do
          '30m'     | true  | nil
          '2h'      | false | 'should not exceed the limit'
          'invalid' | false | 'should be a duration'
        end

        with_them do
          it 'parses the limit with the parser' do
            expect(instance.valid?).to eq(valid_result)

            expect(instance.errors.messages_for(:config)).to include(/#{error_message}/) unless valid_result
          end
        end
      end

      context 'when the value is invalid and a limit is set' do
        before do
          klass.instance_eval do
            validates :config, duration: { limit: '1h' }
          end

          allow(instance).to receive(:config).and_return('invalid')
        end

        it 'adds both errors' do
          expect(instance).to be_invalid

          expect(instance.errors.messages_for(:config))
            .to contain_exactly('should be a duration', 'should not exceed the limit')
        end
      end

      context 'when the limit is invalid' do
        where(limit: ['', 'invalid', '0'])

        with_them do
          it 'raises when the validation is defined' do
            duration_limit = limit

            expect do
              klass.instance_eval do
                validates :config, duration: { limit: duration_limit }
              end
            end.to raise_error(ArgumentError, /Invalid duration limit/)
          end
        end

        it 'raises when the parser does not return a number for the limit' do
          expect do
            klass.instance_eval do
              validates :config, duration: { parser: ::Gitlab::Ci::Build::DurationParser, limit: 'never' }
            end
          end.to raise_error(ArgumentError, /Invalid duration limit: "never"/)
        end
      end

      context 'when ci_config_duration_validator_parse_once is disabled' do
        let(:parser) do
          Module.new do
            def self.validate_duration(value)
              value == 'max' ? 1.hour.to_i : ChronicDuration.parse(value)
            end
          end
        end

        before do
          stub_feature_flags(ci_config_duration_validator_parse_once: false)

          duration_options = options

          klass.instance_eval do
            validates :config, duration: duration_options
          end

          allow(instance).to receive(:config).and_return(config)
        end

        where(:options, :config, :errors) do
          { limit: '1h' }                        | '30m'     | []
          { limit: '1h' }                        | '2h'      | ['should not exceed the limit']
          { limit: '1h' }                        | 'invalid' | ['should be a duration', 'should not exceed the limit']
          { limit: '1h' }                        | ''        | ['should be a duration', 'should not exceed the limit']
          { limit: '1h' }                        | 30        | ['should be a duration', 'should not exceed the limit']
          { parser: ref(:parser) }               | 'max'     | []
          { parser: ref(:parser), limit: 'max' } | '30m'     | ['should not exceed the limit']
          { parser: ref(:parser), limit: 'max' } | 'invalid' | ['should be a duration', 'should not exceed the limit']
        end

        with_them do
          it 'keeps the errors of the previous validation' do
            instance.valid?

            expect(instance.errors.messages_for(:config)).to match_array(errors)
          end
        end

        context 'with a valid duration and a limit' do
          let(:options) { { limit: '1h' } }
          let(:config) { '30m' }

          it 'parses the value twice and the limit on every validation' do
            expect(ChronicDuration).to receive(:parse).twice.with('30m').and_call_original
            expect(ChronicDuration).to receive(:parse).once.with('1h').and_call_original

            expect(instance).to be_valid
          end
        end
      end
    end
  end
end
