# frozen_string_literal: true

require 'fast_spec_helper'
require 'nokogiri'
require 'tmpdir'
require_relative '../../../scripts/coverage/split_cobertura_formatter'

RSpec.describe SplitCoberturaFormatter, feature_category: :tooling do
  let(:tmp_dir) { Dir.mktmpdir }
  let(:root) { File.join(tmp_dir, 'gitlab-org/gitlab') }
  let(:output_dir) { File.join(root, 'coverage') }
  let(:groups) { { 'Models' => SimpleCov::StringFilter.new('app/models') } }
  let(:coverage) do
    {
      'app/models/user.rb' => { 'lines' => [1, 0, nil] },
      'app/models/group.rb' => { 'lines' => [1, nil] },
      'lib/tool.rb' => { 'lines' => [nil, 2] }
    }
  end

  let(:result) do
    original_result = coverage.to_h do |path, data|
      file = File.join(root, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, Array.new(data['lines'].size) { |i| "line_#{i}" }.join("\n"))

      [file, data]
    end

    filter_config = SimpleCov::Result::FilterConfig.new(filters: [], cover_filters: [], groups: groups)
    SimpleCov::Result.new(original_result, filter_config: filter_config)
  end

  subject(:formatter) { described_class.new(root: root, output_dir: output_dir) }

  before do
    allow(SimpleCov).to receive(:branch_coverage?).and_return(false)
  end

  after do
    FileUtils.rm_rf(tmp_dir)
  end

  def run
    expect { formatter.format(result) }.to output.to_stdout
  end

  def report_files
    Dir.glob(File.join(output_dir, 'coverage-*.xml'))
  end

  def documents
    report_files.map { |path| Nokogiri::XML(File.read(path), &:strict) }
  end

  def parsed_coverage
    report = Gitlab::Ci::Reports::CoverageReport.new

    report_files.each do |path|
      Gitlab::Ci::Parsers::Coverage::Cobertura.new.parse!(
        File.read(path), report, project_path: 'gitlab-org/gitlab', worktree_paths: coverage.keys
      )
    end

    report.files
  end

  it 'writes the covered and missed lines of each file, relative to the source root' do
    run

    expect(report_files).to contain_exactly(File.join(output_dir, 'coverage-0.xml'))
    expect(documents.first.at_xpath('//sources/source').text).to eq(root)
    expect(parsed_coverage).to eq(
      'app/models/user.rb' => { 1 => 1, 2 => 0 },
      'app/models/group.rb' => { 1 => 1 },
      'lib/tool.rb' => { 2 => 2 }
    )
  end

  it 'puts each file in the package of its group' do
    run

    packages = documents.first.xpath('//package').to_h do |package|
      [package['name'], package.xpath('classes/class').map { |klass| klass['filename'] }]
    end

    expect(packages).to eq(
      'Models' => ['app/models/group.rb', 'app/models/user.rb'],
      'Ungrouped' => ['lib/tool.rb']
    )
  end

  context 'when a file name has XML special characters' do
    let(:coverage) { { 'app/models/a&b.rb' => { 'lines' => [1] } } }

    it 'escapes them' do
      run

      expect(documents.first.at_xpath('//class')['filename']).to eq('app/models/a&b.rb')
    end
  end

  it 'prints the line coverage for the job coverage regex' do
    expect { formatter.format(result) }.to output(%r{^Line Coverage: 75.0% \(3 / 4\)$}).to_stdout
  end

  it 'removes report files from an earlier run' do
    FileUtils.mkdir_p(output_dir)
    File.write(File.join(output_dir, 'coverage-7.xml'), '')

    run

    expect(report_files).to contain_exactly(File.join(output_dir, 'coverage-0.xml'))
  end

  context 'when the classes exceed the file size limit' do
    before do
      stub_const("#{described_class}::MAX_CLASSES_SIZE", 300)
    end

    it 'splits them into several complete reports' do
      run

      expect(report_files.size).to be > 1
      expect(parsed_coverage).to eq(
        'app/models/user.rb' => { 1 => 1, 2 => 0 },
        'app/models/group.rb' => { 1 => 1 },
        'lib/tool.rb' => { 2 => 2 }
      )
    end
  end

  context 'when each class exceeds the file size limit' do
    before do
      stub_const("#{described_class}::MAX_CLASSES_SIZE", 1)
    end

    it 'writes each class to its own report, without an empty one' do
      run

      expect(documents.map { |document| document.xpath('//class').size }).to eq([1, 1, 1])
    end

    context 'when a class fails after a report was written' do
      before do
        calls = 0
        allow(formatter).to receive(:class_xml).and_wrap_original do |original, file|
          calls += 1
          raise 'boom' if calls == 3

          original.call(file)
        end
      end

      it 'removes the reports it wrote and raises' do
        expect { formatter.format(result) }.to raise_error('boom')
        expect(report_files).to be_empty
      end
    end
  end

  context 'without any files' do
    let(:coverage) { {} }

    it 'writes an empty report' do
      run

      expect(documents.size).to eq(1)
      expect(documents.first.xpath('//class')).to be_empty
    end
  end

  it 'leaves out the branch attributes without branch coverage' do
    run

    expect(documents.first.xpath('//@branch-rate | //@branch | //@condition-coverage')).to be_empty
  end

  context 'with branch coverage' do
    before do
      allow(SimpleCov).to receive(:branch_coverage?).and_return(true)
    end

    let(:coverage) do
      {
        'app/models/user.rb' => {
          'lines' => [1, 1, 0],
          'branches' => {
            '[:if, 0, 1, 0, 3, 3]' => { '[:then, 1, 2, 2, 2, 6]' => 1, '[:else, 2, 3, 2, 3, 6]' => 0 }
          }
        }
      }
    end

    it 'marks the lines with branches and their condition coverage' do
      run

      lines = documents.first.xpath('//line').to_h do |line|
        [line['number'].to_i, line.attributes.slice('branch', 'condition-coverage').transform_values(&:value)]
      end

      expect(lines).to eq(
        1 => { 'branch' => 'true', 'condition-coverage' => '50% (1/2)' },
        2 => { 'branch' => 'false' },
        3 => { 'branch' => 'false' }
      )
    end

    context 'when the branch keys are arrays, as in a coverage run' do
      let(:coverage) do
        {
          'app/models/user.rb' => {
            'lines' => [1, 1, 0],
            'branches' => { [:if, 0, 1, 0, 3, 3] => { [:then, 1, 2, 2, 2, 6] => 1, [:else, 2, 3, 2, 3, 6] => 1 } }
          }
        }
      end

      it 'counts them on the line of the condition' do
        run

        expect(documents.first.at_xpath('//line[@number="1"]')['condition-coverage']).to eq('100% (2/2)')
      end
    end
  end
end
