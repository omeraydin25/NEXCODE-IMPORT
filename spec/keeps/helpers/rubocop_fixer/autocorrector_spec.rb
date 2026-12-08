# frozen_string_literal: true

require 'fast_spec_helper'
require 'gitlab/housekeeper/shell'
require './keeps/helpers/rubocop_fixer/autocorrector'

RSpec.describe Keeps::Helpers::RubocopFixer::Autocorrector, feature_category: :tooling do
  let(:autocorrector) do
    described_class.new(logger: Logger.new(nil), batch_size: 2, skip_file: File.join(Dir.tmpdir, 'skipped_cops.yml'))
  end

  def stub_rubocop(out, exitstatus)
    status = instance_double(Process::Status, exitstatus: exitstatus, success?: exitstatus == 0)

    allow(Open3).to receive(:capture3)
      .with(a_hash_including('REVEAL_RUBOCOP_TODO' => nil), *command)
      .and_return([out, '', status])
  end

  describe '#autocorrect' do
    let(:command) { ['rubocop', '--autocorrect', '--force-exclusion', 'a.rb', 'b.rb'] }

    def autocorrect
      autocorrector.autocorrect(%w[a.rb b.rb])
    end

    it 'succeeds when RuboCop fixes every offense' do
      stub_rubocop('', 0)

      expect { autocorrect }.not_to raise_error
    end

    it 'succeeds when offenses remain' do
      stub_rubocop('', 1)

      expect { autocorrect }.not_to raise_error
    end

    it 'raises when RuboCop fails' do
      stub_rubocop('', 2)

      expect { autocorrect }.to raise_error(::Gitlab::Housekeeper::Shell::Error, /Failed with/)
    end

    it 'raises when RuboCop is killed, rather than treating the files as unfixable' do
      stub_rubocop('', nil)

      expect { autocorrect }.to raise_error(::Gitlab::Housekeeper::Shell::Error, /Failed with/)
    end
  end

  describe '#offending_files' do
    let(:command) { ['rubocop', '--format', 'files', '--force-exclusion', 'a.rb', 'b.rb'] }

    def offending_files
      autocorrector.offending_files(%w[a.rb b.rb])
    end

    it 'returns no files when nothing offends' do
      stub_rubocop('', 0)

      expect(offending_files).to eq([])
    end

    it 'returns the offending files relative to the working directory' do
      stub_rubocop("#{Dir.pwd}/b.rb\n", 1)

      expect(offending_files).to eq(%w[b.rb])
    end

    it 'raises when RuboCop fails' do
      stub_rubocop('', 2)

      expect { offending_files }.to raise_error(::Gitlab::Housekeeper::Shell::Error, /Failed with/)
    end

    it 'raises when RuboCop is killed, rather than treating every file as fixed' do
      stub_rubocop('', nil)

      expect { offending_files }.to raise_error(::Gitlab::Housekeeper::Shell::Error, /Failed with/)
    end
  end
end
