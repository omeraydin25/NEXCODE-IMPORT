# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Ci::Config::Yaml::Dumper, feature_category: :pipeline_composition do
  describe '.dump' do
    subject(:dump) { described_class.dump(object) }

    let(:object) { { 'include' => [{ 'local' => 'child.yml', 'inputs' => { 'value' => value } }] } }

    # @note Same options as `Gitlab::Config::Loader::Yaml`, which loads the YAML back.
    def load_back(yaml)
      YAML.safe_load(yaml, permitted_classes: [Symbol], permitted_symbols: [], aliases: true)
    end

    context 'with a string that looks like a date or time, but is not a valid one' do
      where(:value) do
        ['2026-0-0', '2026-1-00', '2026-02-30', '2026-00-10 10:00:00 +00:00', '2026-02-30 25:61:61']
      end

      with_them do
        it 'loads back as the same string' do
          expect(load_back(dump)).to eq(object)
        end

        # TODO: Remove the `::Gitlab::Ci::Config::Yaml::Dumper` workaround once
        # https://github.com/ruby/psych/issues/262 is resolved. This documents the buggy behavior.
        it 'would not load back when dumped with Psych' do
          expect { load_back(YAML.dump(object)) }.to raise_error(Psych::DisallowedClass)
        end
      end
    end

    context 'with any other string' do
      where(:value) do
        ['2026-10-19', '2026-13-01', '2026-50-50', '00-00-2026', 'v1.2.3', '1.0', '0123', 'true', '', ':sym', "a\nb"]
      end

      with_them do
        it 'loads back as the same string, and is dumped like Psych does' do
          expect(load_back(dump)).to eq(object)
          expect(dump).to eq(YAML.dump(object))
        end
      end
    end

    context 'with values of other types, and an invalid date as a key' do
      let(:object) { { include: [{ '2026-0-0' => 5, 'a' => 1.5, 'b' => false, 'c' => %w[x y], 'd' => nil }] } }

      it 'loads back as the same values' do
        expect(load_back(dump)).to eq(object)
      end
    end
  end
end
