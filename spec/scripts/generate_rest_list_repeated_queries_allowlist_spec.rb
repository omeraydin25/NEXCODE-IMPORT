# frozen_string_literal: true

require 'fast_spec_helper'
require 'tmpdir'
require_relative '../../scripts/generate_rest_list_repeated_queries_allowlist'

RSpec.describe GenerateRestListRepeatedQueriesAllowlist, feature_category: :api do
  let(:dir) { Dir.mktmpdir }
  let(:allowlist_path) { File.join(dir, 'allowlist.yml') }
  let(:output) { File.join(dir, 'rebuilt.yml') }
  let(:out) { StringIO.new }
  let(:today) { Date.new(2026, 12, 10) }
  let(:last_seen) { File.join(dir, 'last_seen.json') }

  before do
    current = { 'GET /api/:version/old' => ['users'], 'GET /api/:version/kept' => ['projects'] }
    File.write(allowlist_path, current.to_yaml)

    reports = File.join(dir, 'rspec/rest_list_repeated_queries')
    FileUtils.mkdir_p(reports)
    File.write(File.join(reports, 'job.1.ndjson'), [
      { endpoint: 'GET /api/:version/kept', table: 'projects' }.to_json,
      { endpoint: 'GET /api/:version/new', table: 'notes' }.to_json,
      { endpoint: 'GET /api/:version/new', table: nil }.to_json
    ].join("\n"))
  end

  after do
    FileUtils.rm_rf(dir)
  end

  def run(args = [dir, '--output', output, '--last-seen', last_seen])
    described_class.run(args, allowlist_path: allowlist_path, out: out, today: today)
  end

  def run_with(old_last_seen)
    File.write(last_seen, { 'GET /api/:version/old: users' => old_last_seen.iso8601 }.to_json)
    run
  end

  it 'removes an entry that no run saw for more than a week, and prints what changed' do
    run_with(today - 8)

    expect(YAML.safe_load_file(output)).to eq(
      'GET /api/:version/kept' => ['projects'],
      'GET /api/:version/new' => ['notes'],
      'GET /api/:version/projects/:id/labels' => ['find_namespaces_by_id']
    )
    expect(File.read(output)).to start_with(described_class::HEADER)
    expect(out.string).to include(
      'Can be removed: GET /api/:version/old: users',
      'Missing: GET /api/:version/new: notes',
      '1 can be removed, 2 missing.'
    )
  end

  it 'keeps an entry that a recent run saw, and dates the entries seen today' do
    run_with(today - 3)

    expect(YAML.safe_load_file(output)).to include('GET /api/:version/old' => ['users'])
    expect(out.string).to include('0 can be removed, 2 missing.')
    expect(YAML.safe_load_file(last_seen)).to eq(
      'GET /api/:version/kept: projects' => '2026-12-10',
      'GET /api/:version/new: notes' => '2026-12-10',
      'GET /api/:version/old: users' => '2026-12-07',
      'GET /api/:version/projects/:id/labels: find_namespaces_by_id' => '2026-12-10'
    )
  end

  it 'dates every entry today and removes nothing on the first run' do
    run

    expect(YAML.safe_load_file(output)).to include('GET /api/:version/old' => ['users'])
    expect(YAML.safe_load_file(last_seen).values.uniq).to eq(['2026-12-10'])
  end

  it 'stops without --last-seen' do
    expect { run([dir, '--output', output]) }.to raise_error(SystemExit)
  end

  it 'stops when there are no reports' do
    expect { run([File.join(dir, 'empty'), '--last-seen', last_seen]) }.to raise_error(SystemExit)
  end
end
