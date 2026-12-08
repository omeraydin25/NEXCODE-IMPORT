# frozen_string_literal: true

require 'fast_spec_helper'
require 'open3'
require 'tmpdir'

require_relative '../../../../../tooling/lib/tooling/lefthook/changed_files'

RSpec.describe Tooling::Lefthook::ChangedFiles, feature_category: :tooling do
  let(:repo) { Dir.mktmpdir }
  let(:cache_dir) { File.join(repo, 'tmp/lefthook/changed-files') }

  let(:git_env) do
    {
      'GIT_CONFIG_GLOBAL' => '/dev/null', 'GIT_CONFIG_SYSTEM' => '/dev/null',
      'GIT_AUTHOR_NAME' => 'Test', 'GIT_AUTHOR_EMAIL' => 'test@example.com',
      'GIT_COMMITTER_NAME' => 'Test', 'GIT_COMMITTER_EMAIL' => 'test@example.com'
    }
  end

  before do
    git('init', '-q', '-b', 'master')
    commit('base', 'changed.rb' => 'old', 'deleted.rb' => 'old', 'untouched.rb' => 'old')

    git('checkout', '-q', '-b', 'feature')
    git('rm', '-q', 'deleted.rb')
    commit('feature', 'changed.rb' => 'new', 'added.rb' => 'new')

    git('checkout', '-q', 'master')
    commit('later on master', 'only_on_master.rb' => 'new')
    git('update-ref', 'refs/remotes/origin/master', 'master')
    git('checkout', '-q', 'feature')
  end

  after do
    FileUtils.rm_rf(repo)
  end

  def git(*args)
    _stdout, stderr, status = Open3.capture3(git_env, 'git', '-C', repo, *args)
    raise "git #{args.join(' ')} failed: #{stderr}" unless status.success?
  end

  def commit(message, files)
    files.each { |path, content| File.write(File.join(repo, path), content) }
    git('add', '--', *files.keys)
    git('commit', '-q', '-m', message)
  end

  def changed_files(*options)
    described_class.new(options, dir: repo)
  end

  def list(*options)
    changed_files(*options).list.split("\n")
  end

  describe '#list' do
    where(:options, :files) do
      [
        [[], %w[added.rb changed.rb deleted.rb]],
        [%w[--diff-filter=d], %w[added.rb changed.rb]],
        [%w[--diff-filter=A], %w[added.rb]],
        [%w[-- changed.rb untouched.rb], %w[changed.rb]]
      ]
    end

    with_them do
      it 'returns the files that the branch changes' do
        expect(list(*options)).to eq(files)
      end
    end

    it 'returns the new list after a new commit' do
      list
      commit('more', 'another.rb' => 'new')

      expect(list).to eq(%w[added.rb another.rb changed.rb deleted.rb])
    end

    it 'returns the new list after origin/master moves' do
      list
      git('update-ref', 'refs/remotes/origin/master', 'feature')

      expect(list).to be_empty
    end

    it 'keeps one list for each set of options' do
      lists = [
        list('--diff-filter=A'),
        list,
        list('--', 'changed.rb', 'untouched.rb'),
        list('--', 'changed.rbuntouched.rb')
      ]

      expect(lists).to eq([%w[added.rb], %w[added.rb changed.rb deleted.rb], %w[changed.rb], []])
    end

    it 'removes the list of an older commit' do
      list
      older_lists = Dir.children(cache_dir)
      commit('more', 'another.rb' => 'new')
      list

      expect(Dir.children(cache_dir) & older_lists).to be_empty
    end

    it 'returns the list when it cannot save the list' do
      File.write(File.join(repo, 'tmp'), '')

      expect(list).to eq(%w[added.rb changed.rb deleted.rb])
    end

    it 'returns no files when origin/master does not exist' do
      git('update-ref', '-d', 'refs/remotes/origin/master')

      expect { expect(list).to be_empty }.to output(%r{origin/master}).to_stderr_from_any_process
    end

    it 'runs git diff one time for hooks that start one after the other', :aggregate_failures do
      allow(Open3).to receive(:capture2).and_call_original

      lists = Array.new(2) { list('--diff-filter=d') }

      expect(lists.uniq).to eq([%w[added.rb changed.rb]])
      expect(Open3).to have_received(:capture2).with('git', 'diff', any_args).once
    end

    it 'runs git diff one time for hooks that start together', :aggregate_failures do
      allow(Open3).to receive(:capture2).and_call_original

      lists = Array.new(8) { Thread.new { list('--diff-filter=d') } }.map(&:value)

      expect(lists.uniq).to eq([%w[added.rb changed.rb]])
      expect(Open3).to have_received(:capture2).with('git', 'diff', any_args).once
    end

    it 'returns the list when another hook keeps the lock' do
      stub_const("#{described_class}::LOCK_WAIT_SECONDS", 0.1)
      list
      saved_list, lock = Dir.glob(File.join(cache_dir, '*'))
      File.delete(saved_list)

      File.open(lock) do |kept_lock|
        kept_lock.flock(File::LOCK_EX)

        expect(list).to eq(%w[added.rb changed.rb deleted.rb])
      end
    end

    it 'returns nil when git diff fails' do
      expect { expect(changed_files('--no-such-option').list).to be_nil }
        .to output(/usage: git diff/).to_stderr_from_any_process
    end
  end

  describe '#execute' do
    it 'prints the list', :aggregate_failures do
      expect { expect(changed_files.execute).to be(true) }.to output("added.rb\nchanged.rb\ndeleted.rb\n").to_stdout
    end

    it 'returns false when git diff fails' do
      expect { expect(changed_files('--no-such-option').execute).to be(false) }
        .to output(/usage: git diff/).to_stderr_from_any_process
    end

    it 'returns true when the reader of the list stops early' do
      allow($stdout).to receive(:print).and_raise(Errno::EPIPE)

      expect(changed_files.execute).to be(true)
    end
  end

  describe 'tooling/bin/lefthook_changed_files' do
    let(:wrapper) { File.expand_path('../../../../../tooling/bin/lefthook_changed_files', __dir__) }

    it 'prints the list when Bundler options are set', :aggregate_failures do
      stdout, status = Open3.capture2({ 'RUBYOPT' => '-rbundler/setup' }, wrapper, '--diff-filter=d', chdir: repo)

      expect(stdout).to eq("added.rb\nchanged.rb\n")
      expect(status).to be_success
    end
  end
end
