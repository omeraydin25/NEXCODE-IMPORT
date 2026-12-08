# frozen_string_literal: true

require 'fast_spec_helper'
require 'active_model'

RSpec.describe Gitlab::Ci::Config::Entry::Product::Variables, feature_category: :pipeline_composition do
  subject(:entry) { described_class.new(config) }

  before do
    allow(Gitlab::Ci::Config::FeatureFlags).to receive(:enabled?)
      .with(:ci_parallel_matrix_value_alias).and_return(true)
  end

  describe 'validations' do
    context 'when entry config value is correct' do
      let(:config) do
        {
          'VARIABLE_1' => 1,
          'VARIABLE_2' => 'value 2',
          'VARIABLE_3' => :value_3,
          :VARIABLE_4 => 'value 4',
          5 => ['value 5'],
          'VARIABLE_6' => ['value 6']
        }
      end

      describe '#value' do
        it 'returns hash with key value strings' do
          expect(entry.value).to match({
            'VARIABLE_1' => ['1'],
            'VARIABLE_2' => ['value 2'],
            'VARIABLE_3' => ['value_3'],
            'VARIABLE_4' => ['value 4'],
            '5' => ['value 5'],
            'VARIABLE_6' => ['value 6']
          })
        end
      end

      describe '#errors' do
        it 'does not append errors' do
          expect(entry.errors).to be_empty
        end
      end

      describe '#valid?' do
        it 'is valid' do
          expect(entry).to be_valid
        end
      end
    end

    context 'with only one variable' do
      let(:config) { { VAR: 'test' } }

      describe '#valid?' do
        it 'is valid' do
          expect(entry).to be_valid
        end
      end

      describe '#errors' do
        it 'does not append errors' do
          expect(entry.errors).to be_empty
        end
      end
    end

    context 'with a matrix value alias' do
      let(:config) do
        {
          'IMAGE' => [
            { 'value' => 'registry.example.com/builder-u20:0.0.3', 'alias' => 'u20' },
            'registry.example.com/builder-u22:0.0.1'
          ]
        }
      end

      describe '#valid?' do
        it 'is valid' do
          expect(entry).to be_valid
        end
      end

      describe '#value' do
        it 'normalizes the alias hash and keeps the plain string value' do
          expect(entry.value).to match({
            'IMAGE' => [
              { value: 'registry.example.com/builder-u20:0.0.3', alias: 'u20' },
              'registry.example.com/builder-u22:0.0.1'
            ]
          })
        end
      end
    end

    context 'with an isolated (non-array) matrix value alias' do
      let(:config) do
        { 'IMAGE' => { value: 'registry.example.com/builder-deb:1', alias: 'deb' } }
      end

      describe '#valid?' do
        it 'is valid' do
          expect(entry).to be_valid
        end
      end

      describe '#value' do
        it 'wraps the single hash value in a one-element array' do
          expect(entry.value).to match({
            'IMAGE' => [{ value: 'registry.example.com/builder-deb:1', alias: 'deb' }]
          })
        end
      end
    end

    context 'with a matrix value alias missing the alias key' do
      let(:config) { { 'IMAGE' => { value: 'registry.example.com/builder-deb:1' } } }

      it { is_expected.not_to be_valid }

      it 'returns an error about the missing alias' do
        expect(entry.errors).to contain_exactly(a_string_matching(/missing required keys: alias/))
      end
    end

    context 'with a matrix value alias missing the value key' do
      let(:config) { { 'IMAGE' => { alias: 'deb' } } }

      it { is_expected.not_to be_valid }

      it 'returns an error about the missing value' do
        expect(entry.errors).to contain_exactly(a_string_matching(/missing required keys: value/))
      end
    end

    context 'with a matrix value alias containing an unknown key' do
      let(:config) do
        { 'IMAGE' => { value: 'registry.example.com/builder-deb:1', alias: 'deb', extra: 'nope' } }
      end

      it { is_expected.not_to be_valid }

      it 'returns an error about the allowed keys' do
        expect(entry.errors).to contain_exactly(
          a_string_matching(/contains unknown keys: extra/)
        )
      end
    end

    context 'with a matrix value alias using a name key instead of alias' do
      let(:config) { { 'IMAGE' => { value: 'registry.example.com/builder-deb:1', name: 'deb' } } }

      it { is_expected.not_to be_valid }

      it 'returns the allowed keys and the missing alias errors' do
        expect(entry.errors).to contain_exactly(
          a_string_matching(/contains unknown keys: name/),
          a_string_matching(/missing required keys: alias/)
        )
      end
    end

    context 'with a matrix value alias with a non alphanumeric value' do
      let(:config) { { 'IMAGE' => { value: ['nested'], alias: 'deb' } } }

      it { is_expected.not_to be_valid }

      it 'returns an error about the value' do
        expect(entry.errors).to contain_exactly(
          a_string_matching(/value must be an alphanumeric string/)
        )
      end
    end

    context 'with an invalid alias' do
      ['', ' ', 1.5, nil, ['a']].each do |alias_value|
        context "when the alias is #{alias_value.inspect}" do
          let(:config) { { 'IMAGE' => { value: 'registry.example.com/builder-deb:1', alias: alias_value } } }

          it { is_expected.not_to be_valid }

          it 'returns an error about the alias' do
            expect(entry.errors).to include(a_string_matching(/alias/))
          end
        end
      end
    end

    context 'with an integer alias' do
      let(:config) { { 'IMAGE' => { value: 'registry.example.com/builder-deb:1', alias: 20 } } }

      it { is_expected.to be_valid }

      it 'normalizes the alias to a string' do
        expect(entry.value).to match({
          'IMAGE' => [{ value: 'registry.example.com/builder-deb:1', alias: '20' }]
        })
      end
    end

    context 'with the same alias error on several values' do
      let(:config) do
        { 'IMAGE' => [{ value: 'a', alias: '' }, { value: 'b', alias: '' }, { value: 'c', alias: ' ' }] }
      end

      it 'returns the error only once' do
        expect(entry.errors).to contain_exactly(a_string_matching(/alias can't be blank/))
      end
    end

    context 'when the ci_parallel_matrix_value_alias feature flag is disabled' do
      before do
        allow(Gitlab::Ci::Config::FeatureFlags).to receive(:enabled?)
          .with(:ci_parallel_matrix_value_alias).and_return(false)
      end

      let(:config) do
        { 'IMAGE' => [{ value: 'registry.example.com/builder-deb:1', alias: '' }, { alias: 'deb', extra: 1 }] }
      end

      it { is_expected.not_to be_valid }

      it 'returns a single error about unsupported matrix value aliases' do
        expect(entry.errors).to contain_exactly(
          a_string_matching(/matrix value aliases are not supported/)
        )
      end
    end

    context 'when entry config is not a hash' do
      let(:config) { 'IMAGE' }

      it { is_expected.not_to be_valid }

      it 'returns the variables error' do
        expect(entry.errors).to contain_exactly(a_string_matching(/should be a hash of key value pairs/))
      end
    end

    context 'without any hash value and the feature flag unreadable' do
      let(:config) { { 'VAR' => %w[a b] } }

      before do
        allow(Gitlab::Ci::Config::FeatureFlags).to receive(:enabled?)
          .with(:ci_parallel_matrix_value_alias).and_raise(StandardError)
      end

      it { is_expected.to be_valid }
    end
  end
end
