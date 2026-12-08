# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Duo::RiskAssessment::Area, feature_category: :dap_code_review do
  using RSpec::Parameterized::TableSyntax

  let(:attributes) do
    {
      name: 'db',
      file_filters: ['db/**/*', 'lib/gitlab/database/**/*'],
      minimum_level: 'high',
      criteria: 'critical: drops a column. high: any other schema change.',
      layer: :group,
      project_id: 1,
      commit_sha: 'a' * 40
    }
  end

  subject(:area) { described_class.new(**attributes) }

  describe '#valid?' do
    it { is_expected.to be_valid }

    it 'accepts an area without a minimum level' do
      expect(described_class.new(**attributes, minimum_level: nil)).to be_valid
    end
  end

  describe '#errors' do
    where(:attribute, :value, :error) do
      :name   | nil          | "'name' is missing"
      :name   | ''           | "'name' is missing"
      :name   | 123          | "'name' is missing"
      :file_filters | nil          | "'fileFilters' must be a list of glob patterns"
      :file_filters | []           | "'fileFilters' must be a list of glob patterns"
      :file_filters | 'db/**/*'    | "'fileFilters' must be a list of glob patterns"
      :file_filters | ['db/**', ''] | "'fileFilters' must be a list of glob patterns"
      :file_filters | ['!']         | "'fileFilters' must be a list of glob patterns"
      :file_filters | ['db/**', '! '] | "'fileFilters' must be a list of glob patterns"
      :file_filters | ['{a,b}' * 6] | "'fileFilters' patterns can have at most 5 brace groups"
      :file_filters | ["{#{(1..22).to_a.join(',')}}"] | "'fileFilters' patterns can have at most 20 commas"
      :file_filters | ["db/\0/*"] | "'fileFilters' patterns cannot contain a null byte"
      :criteria | nil          | "'criteria' is missing"
      :criteria | '  '         | "'criteria' is missing"
      :minimum_level | 'severe' | "'minimumLevel' must be one of: low, medium, high, critical"
    end

    with_them do
      subject(:area) { described_class.new(**attributes, attribute => value) }

      it 'is invalid with the error', :aggregate_failures do
        expect(area).not_to be_valid
        expect(area.errors).to contain_exactly(error)
      end
    end
  end

  describe '#merge_key' do
    it 'ignores the order and repetition of file filters' do
      other = described_class.new(**attributes, file_filters: ['lib/gitlab/database/**/*', 'db/**/*', 'db/**/*'])

      expect(other.merge_key).to eq(area.merge_key)
    end
  end

  describe '#with_minimum_level' do
    it 'returns a copy with the new minimum level' do
      expect(area.with_minimum_level('critical')).to have_attributes(attributes.merge(minimum_level: 'critical'))
    end
  end

  describe '#to_criteria_h' do
    it 'returns the area in the format of the criteria file' do
      expect(area.to_criteria_h).to eq(
        'name' => 'db',
        'fileFilters' => ['db/**/*', 'lib/gitlab/database/**/*'],
        'minimumLevel' => 'high',
        'criteria' => 'critical: drops a column. high: any other schema change.'
      )
    end

    it 'leaves out a missing minimum level' do
      expect(described_class.new(**attributes, minimum_level: nil).to_criteria_h).not_to have_key('minimumLevel')
    end
  end

  describe '#apply_to?' do
    where(:path, :result) do
      'db/migrate/20261116000000_add_column.rb' | true
      'lib/gitlab/database/migration.rb'        | true
      'db/.keep'                                | true
      'app/models/user.rb'                      | false
      'ee/db/fixtures/data.rb'                  | false
    end

    with_them do
      it { expect(area.apply_to?(path)).to be(result) }
    end

    context 'with other glob patterns' do
      where(:pattern, :path, :result) do
        'db/*'          | 'db/schema.rb'             | true
        'db/*'          | 'db/migrate/add_column.rb' | false
        '{app,ee}/**/*' | 'ee/app/models/user.rb'    | true
        '{app,ee}/**/*' | 'lib/gitlab.rb'            | false
        '**/*'          | '.gitlab-ci.yml'           | true
      end

      with_them do
        subject(:area) { described_class.new(**attributes, file_filters: [pattern]) }

        it { expect(area.apply_to?(path)).to be(result) }
      end
    end

    context 'with exclusion filters' do
      where(:file_filters, :path, :result) do
        ['db/**/*', '!db/fixtures/**/*'] | 'db/migrate/add_column.rb' | true
        ['db/**/*', '!db/fixtures/**/*'] | 'db/fixtures/data.rb'      | false
        ['!doc/**/*']                    | 'app/models/user.rb'       | true
        ['!doc/**/*']                    | 'doc/index.md'             | false
      end

      with_them do
        subject(:area) { described_class.new(**attributes, file_filters: file_filters) }

        it { expect(area.apply_to?(path)).to be(result) }
      end
    end

    context 'when the area is invalid' do
      where(:attribute, :value) do
        :file_filters | nil
        :criteria | nil
      end

      with_them do
        subject(:area) { described_class.new(**attributes, attribute => value) }

        it { expect(area.apply_to?('db/schema.rb')).to be(false) }
      end
    end
  end
end
