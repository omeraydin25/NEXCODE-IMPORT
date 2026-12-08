# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::RiskAssessment::AreasParser, feature_category: :dap_code_review do
  using RSpec::Parameterized::TableSyntax

  let(:project) { build_stubbed(:project) }
  let(:commit_sha) { 'a' * 40 }
  let(:content) do
    <<~YAML
      version: 1
      areas:
        - name: db
          fileFilters:
            - "db/**/*"
            - "!db/fixtures/**/*"
          minimumLevel: high
          criteria: |
            critical: drops a column.
            high: any other schema change.
        - name: frontend
          fileFilters:
            - "app/assets/**/*"
        - just a string
    YAML
  end

  let(:file) do
    Gitlab::Duo::TemplateProjectResolver::SourceFile.new(
      layer: :group, project: project, ref: 'main', commit_sha: commit_sha, content: content
    )
  end

  subject(:parser) { described_class.new }

  it 'reads the MR risk assessment criteria file at a pinned commit', :aggregate_failures do
    expect(parser.file_path).to eq('.gitlab/duo/mr-risk-assessment-criteria.yaml')
    expect(parser.pin_commit?).to be(true)
  end

  describe '#parse' do
    subject(:areas) { parser.parse(file) }

    it 'returns every area, valid or not, with where it came from', :aggregate_failures do
      expect(areas.map { |area| [area.name, area.valid?] }).to eq([['db', true], ['frontend', false], [nil, false]])
      expect(areas).to all(have_attributes(layer: :group, project_id: project.id, commit_sha: commit_sha))
    end

    it 'parses the area attributes', :aggregate_failures do
      expect(areas.first).to have_attributes(file_filters: ['db/**/*', '!db/fixtures/**/*'], minimum_level: 'high')
      expect(areas.first.criteria).to include('critical: drops a column.')
      expect(areas.first.apply_to?('db/migrate/1_add.rb')).to be(true)
      expect(areas.first.apply_to?('db/fixtures/users.rb')).to be(false)
      expect(areas.second.errors).to contain_exactly("'criteria' is missing")
    end

    context 'with an invalid file' do
      where(:content, :error_class, :message) do
        'not a hash'                | described_class::ParseError              | 'Invalid configuration format'
        "version: 1\nareas: [\n"    | described_class::ParseError              | /did not find expected node content/
        "version: 2\nareas: []\n"   | described_class::UnsupportedVersionError | 'unsupported version: 2'
        "version: '1'\nareas: []\n" | described_class::UnsupportedVersionError | 'unsupported version: 1'
        "areas: []\n"               | described_class::UnsupportedVersionError | 'unsupported version: '
        "version: 1\nareas: db\n"   | described_class::InvalidFormatError      | "'areas' must be a list"
      end

      with_them do
        it { expect { areas }.to raise_error(error_class, message) }
      end
    end
  end

  describe '#merge' do
    def area(name, layer, file_filters: ['db/**/*'], minimum_level: nil, criteria: 'low: anything.')
      Gitlab::Duo::RiskAssessment::Area.new(
        name: name, file_filters: file_filters, minimum_level: minimum_level, criteria: criteria,
        layer: layer, project_id: 1, commit_sha: commit_sha
      )
    end

    it 'gives areas with the same name and file filters, in any order, the highest minimum level',
      :aggregate_failures do
      instance_db = area('db', :instance, file_filters: ['db/**/*', 'lib/db/**/*'], minimum_level: 'medium',
        criteria: 'a')
      group_db = area('db', :group, file_filters: ['lib/db/**/*', 'db/**/*'], minimum_level: 'critical', criteria: 'b')
      project_db = area('db', :project, file_filters: ['db/**/*', 'lib/db/**/*'], criteria: 'c')
      project_ci = area('ci', :project, minimum_level: 'low')

      merged = parser.merge([instance_db, group_db, project_db, project_ci])

      expect(merged.map { |area| [area.layer, area.name, area.minimum_level, area.criteria] }).to eq([
        [:instance, 'db', 'critical', 'a'],
        [:group, 'db', 'critical', 'b'],
        [:project, 'db', 'critical', 'c'],
        [:project, 'ci', 'low', 'low: anything.']
      ])
      expect(merged.second).to be(group_db)
    end

    it 'keeps the minimum level of areas with the same name and different file filters' do
      areas = [area('db', :group, minimum_level: 'high'),
        area('db', :project, file_filters: ['ee/db/**/*'], minimum_level: 'low')]

      expect(parser.merge(areas)).to eq(areas)
    end

    it 'keeps the areas unchanged when none of them has a minimum level' do
      areas = [area('db', :group), area('db', :project)]

      expect(parser.merge(areas)).to eq(areas)
    end

    it 'keeps every invalid area, so each one is reported' do
      invalid = [area('db', :group, criteria: nil), area('db', :project, criteria: nil),
        area('ci', :project, file_filters: nil)]

      expect(parser.merge(invalid)).to eq(invalid)
    end

    it 'does not take the minimum level of an invalid area' do
      areas = [area('db', :group, minimum_level: 'critical', criteria: nil), area('db', :project, minimum_level: 'low')]

      expect(parser.merge(areas)).to eq(areas)
    end
  end
end
