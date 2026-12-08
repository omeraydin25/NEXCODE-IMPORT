# frozen_string_literal: true

require 'fast_spec_helper'
require 'active_model'

RSpec.describe Gitlab::Ci::Config::Entry::Product::MatrixValue, feature_category: :pipeline_composition do
  let(:entry) { described_class.new(config) }

  describe 'validations' do
    context 'when config has a value and an alias' do
      let(:config) { { value: 'registry.example.com/builder-deb:1', alias: 'deb' } }

      it { expect(entry).to be_valid }

      it 'returns the value and the alias as strings' do
        expect(entry.value).to eq({ value: 'registry.example.com/builder-deb:1', alias: 'deb' })
      end
    end

    context 'when the alias is an integer' do
      let(:config) { { value: 'registry.example.com/builder-deb:1', alias: 20 } }

      it { expect(entry).to be_valid }

      it 'normalizes the alias to a string' do
        expect(entry.value).to eq({ value: 'registry.example.com/builder-deb:1', alias: '20' })
      end
    end

    context 'when config is not a hash' do
      let(:config) { 'deb' }

      it 'is invalid' do
        expect(entry).not_to be_valid
        expect(entry.errors).to include(a_string_matching(/should be a hash/))
      end
    end

    context 'when the alias key is missing' do
      let(:config) { { value: 'registry.example.com/builder-deb:1' } }

      it 'is invalid' do
        expect(entry).not_to be_valid
        expect(entry.errors).to contain_exactly(a_string_matching(/missing required keys: alias/))
      end
    end

    context 'when the value key is missing' do
      let(:config) { { alias: 'deb' } }

      it 'is invalid' do
        expect(entry).not_to be_valid
        expect(entry.errors).to contain_exactly(a_string_matching(/missing required keys: value/))
      end
    end

    context 'when config has an unknown key' do
      let(:config) { { value: 'registry.example.com/builder-deb:1', alias: 'deb', extra: 'nope' } }

      it 'is invalid' do
        expect(entry).not_to be_valid
        expect(entry.errors).to contain_exactly(a_string_matching(/contains unknown keys: extra/))
      end
    end

    context 'when the value is not alphanumeric' do
      let(:config) { { value: ['nested'], alias: 'deb' } }

      it 'is invalid' do
        expect(entry).not_to be_valid
        expect(entry.errors).to contain_exactly(a_string_matching(/value must be an alphanumeric string/))
      end
    end

    context 'when the alias is invalid' do
      ['', ' ', 1.5, ['a']].each do |alias_value|
        context "with #{alias_value.inspect}" do
          let(:config) { { value: 'registry.example.com/builder-deb:1', alias: alias_value } }

          it 'is invalid' do
            expect(entry).not_to be_valid
            expect(entry.errors).to include(a_string_matching(/alias/))
          end
        end
      end
    end
  end
end
