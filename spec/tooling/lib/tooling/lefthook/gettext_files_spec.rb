# frozen_string_literal: true

require 'fast_spec_helper'
require 'open3'
require 'tmpdir'

require_relative '../../../../../tooling/lib/tooling/lefthook/gettext_files'

RSpec.describe Tooling::Lefthook::GettextFiles, feature_category: :tooling do
  let(:repo) { Dir.mktmpdir }

  let(:git_env) do
    {
      'GIT_CONFIG_GLOBAL' => '/dev/null', 'GIT_CONFIG_SYSTEM' => '/dev/null',
      'GIT_AUTHOR_NAME' => 'Test', 'GIT_AUTHOR_EMAIL' => 'test@example.com',
      'GIT_COMMITTER_NAME' => 'Test', 'GIT_COMMITTER_EMAIL' => 'test@example.com'
    }
  end

  let(:files) do
    ['added.vue', '"caf\\303\\251.rb"', 'deleted.rb', 'moved.rb', 'name_(1).rb', 'near.rb', 'renamed.rb']
  end

  before do
    git('init', '-q', '-b', 'master')
    commit('base',
      'near.rb' => "a = _('Text')\nb = 1\n",
      'far.rb' => "a = _('Text')\nb = 1\nc = 2\nd = 3\n",
      'deleted.rb' => "_('Gone')\n",
      'plain.rb' => "x = 1\n",
      'renamed.rb' => "_('Moved')\n")

    git('checkout', '-q', '-b', 'feature')
    git('rm', '-q', 'deleted.rb')
    git('mv', 'renamed.rb', 'moved.rb')
    commit('feature',
      'near.rb' => "a = _('Text')\nb = 2\n",
      'far.rb' => "a = _('Text')\nb = 1\nc = 2\nd = 4\n",
      'added.vue' => "s__('One|Two')\n",
      'plain.rb' => "x = 2\n",
      'name_(1).rb' => "x = 1\n",
      "café.rb" => "_('Coffee')\n")

    git('checkout', '-q', 'master')
    commit('later on master', 'only_on_master.rb' => "_('Master')\n")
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

  def gettext_files
    described_class.new(dir: repo)
  end

  describe '#list' do
    it 'returns the files whose diff with one line of context has a translation call' do
      expect(gettext_files.list).to eq(files)
    end

    it 'returns the same files with Git configuration that changes the diff output' do
      git('config', 'diff.noprefix', 'true')
      git('config', 'color.diff', 'always')
      git('config', 'diff.external', 'false')

      expect(gettext_files.list).to eq(files)
    end

    it 'returns no files when origin/master does not exist' do
      git('update-ref', '-d', 'refs/remotes/origin/master')

      expect { expect(gettext_files.list).to be_empty }.to output(%r{origin/master}).to_stderr_from_any_process
    end
  end

  describe '#execute' do
    it 'prints one file on each line', :aggregate_failures do
      expect { expect(gettext_files.execute).to be(true) }.to output(files.map { |file| "#{file}\n" }.join).to_stdout
    end

    it 'returns true when origin/master does not exist', :aggregate_failures do
      git('update-ref', '-d', 'refs/remotes/origin/master')

      expect { expect(gettext_files.execute).to be(true) }.to output('').to_stdout
        .and output(%r{origin/master}).to_stderr_from_any_process
    end

    it 'returns true when the reader of the list stops early' do
      allow($stdout).to receive(:print).and_raise(Errno::EPIPE)

      expect(gettext_files.execute).to be(true)
    end
  end

  describe 'tooling/bin/lefthook_gettext_files' do
    let(:wrapper) { File.expand_path('../../../../../tooling/bin/lefthook_gettext_files', __dir__) }

    it 'prints the list when Bundler options are set', :aggregate_failures do
      stdout, status = Open3.capture2({ 'RUBYOPT' => '-rbundler/setup' }, wrapper, chdir: repo)

      expect(stdout).to eq(files.map { |file| "#{file}\n" }.join)
      expect(status).to be_success
    end
  end
end
