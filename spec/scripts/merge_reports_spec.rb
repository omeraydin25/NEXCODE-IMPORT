# frozen_string_literal: true

require 'fast_spec_helper'
require 'open3'
require 'tmpdir'

RSpec.describe 'scripts/merge-reports', feature_category: :tooling do
  let(:script) { File.expand_path('../../scripts/merge-reports', __dir__) }
  let(:dir) { Dir.mktmpdir }
  let(:main_file) { File.join(dir, 'main.json') }
  let(:extra_file) { File.join(dir, 'extra.json') }

  after do
    FileUtils.remove_entry(dir)
  end

  def merge(main, extra)
    File.write(main_file, Gitlab::Json.generate(main))
    File.write(extra_file, Gitlab::Json.generate(extra))

    _output, status = Open3.capture2e('ruby', script, main_file, extra_file)
    raise 'merge-reports failed' unless status.success?

    Gitlab::Json::SafeParser.parse(File.read(main_file))
  end

  def example(id, status)
    { 'id' => id, 'file_path' => id.sub(/\[.*/, ''), 'status' => status }
  end

  context 'with RSpec JSON reports' do
    let(:main) do
      {
        'messages' => ['Run options: exclude {}'],
        'examples' => [
          example('./spec/a_spec.rb[1:1]', 'passed'),
          example('./spec/b_spec.rb[1:1]', 'failed'),
          example('./spec/c_spec.rb[1:1]', 'pending')
        ],
        'summary' => { 'duration' => 10.0, 'example_count' => 3, 'failure_count' => 1, 'pending_count' => 1 },
        'summary_line' => '3 examples, 1 failure, 1 pending'
      }
    end

    let(:retry_report) do
      {
        'messages' => ['Run options: include {last_run_status: "failed"}'],
        'examples' => [example('./spec/b_spec.rb[1:1]', 'passed')],
        'summary' => { 'duration' => 1.0, 'example_count' => 1, 'failure_count' => 0, 'pending_count' => 0 },
        'summary_line' => '1 example, 0 failures'
      }
    end

    subject(:merged) { merge(main, retry_report) }

    it 'keeps the examples of the first run and replaces the retried ones' do
      expect(merged['examples']).to eq([
        example('./spec/a_spec.rb[1:1]', 'passed'),
        example('./spec/b_spec.rb[1:1]', 'passed'),
        example('./spec/c_spec.rb[1:1]', 'pending')
      ])
    end

    it 'counts the merged examples in the summary', :aggregate_failures do
      expect(merged['summary']).to eq(
        'duration' => 10.0, 'example_count' => 3, 'failure_count' => 0, 'pending_count' => 1
      )
      expect(merged['summary_line']).to eq('3 examples, 0 failures, 1 pending')
    end

    it 'keeps the messages of the first run' do
      expect(merged['messages']).to eq(['Run options: exclude {}'])
    end

    context 'when the retry report has an example the first run did not report' do
      let(:retry_report) do
        { 'examples' => [example('./spec/d_spec.rb[1:1]', 'failed')], 'summary' => {} }
      end

      it 'adds the example and counts it', :aggregate_failures do
        expect(merged['examples'].last).to eq(example('./spec/d_spec.rb[1:1]', 'failed'))
        expect(merged['summary_line']).to eq('4 examples, 2 failures, 1 pending')
      end
    end

    context 'with one example, one failure and nothing pending' do
      let(:main) { { 'examples' => [example('./spec/a_spec.rb[1:1]', 'failed')], 'summary' => {} } }
      let(:retry_report) { { 'examples' => [example('./spec/a_spec.rb[1:1]', 'failed')], 'summary' => {} } }

      it 'uses the singular and leaves out pending' do
        expect(merged['summary_line']).to eq('1 example, 1 failure')
      end
    end
  end

  context 'with flat reports' do
    it 'adds and updates keys' do
      merged = merge({ 'spec/a_spec.rb' => 1.0, 'spec/b_spec.rb' => 2.0 }, { 'spec/b_spec.rb' => 3.0 })

      expect(merged).to eq('spec/a_spec.rb' => 1.0, 'spec/b_spec.rb' => 3.0)
    end
  end
end
