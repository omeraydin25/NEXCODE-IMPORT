# frozen_string_literal: true

require 'tmpdir'
require 'fast_spec_helper'
require './keeps/helpers/rubocop_fixer/file_helper'

RSpec.describe Keeps::Helpers::RubocopFixer::FileHelper, feature_category: :tooling do
  let(:file_helper) { described_class.new }
  let(:temp_dir) { Dir.mktmpdir }
  let(:test_file) { File.join(temp_dir, 'test_rubocop_todo.yml') }

  after do
    FileUtils.remove_entry(temp_dir)
  end

  describe '#remove_exclusions' do
    before do
      File.write(test_file, <<~YAML)
        # Cop supports --autocorrect.
        RuboCop/SomeRule:
          Exclude:
            - file1.rb
            - "file2.rb"
            - 'dir/file3.rb'
      YAML
    end

    it 'removes only the given paths, however they are quoted, and returns how many are left', :aggregate_failures do
      expect(file_helper.remove_exclusions(test_file, %w[file2.rb dir/file3.rb])).to eq(1)
      expect(File.read(test_file)).to eq(<<~YAML)
        # Cop supports --autocorrect.
        RuboCop/SomeRule:
          Exclude:
            - file1.rb
      YAML
    end

    it 'leaves comment lines that look like list items alone', :aggregate_failures do
      File.write(test_file, <<~YAML)
        RuboCop/SomeRule:
          Exclude:
            # - file1.rb
            # Note - keep this comment
            - file1.rb
            - dir/file3.rb
      YAML

      expect(file_helper.remove_exclusions(test_file, %w[file1.rb])).to eq(1)
      expect(File.read(test_file)).to eq(<<~YAML)
        RuboCop/SomeRule:
          Exclude:
            # - file1.rb
            # Note - keep this comment
            - dir/file3.rb
      YAML
    end

    it 'returns 0 when every exclusion is removed' do
      expect(file_helper.remove_exclusions(test_file, %w[file1.rb file2.rb dir/file3.rb])).to eq(0)
    end
  end

  describe '#skip_cop' do
    it 'creates the file with a header and the cop' do
      file_helper.skip_cop(test_file, 'Some/Cop')

      expect(File.read(test_file)).to start_with(described_class::SKIPPED_COPS_HEADER)
      expect(file_helper.skipped_cops(test_file)).to eq(%w[Some/Cop])
    end

    it 'keeps the list sorted and without duplicates' do
      file_helper.skip_cop(test_file, 'Some/Cop')
      file_helper.skip_cop(test_file, 'Other/Cop')
      file_helper.skip_cop(test_file, 'Some/Cop')

      expect(file_helper.skipped_cops(test_file)).to eq(%w[Other/Cop Some/Cop])
    end
  end

  describe '#skipped_cops' do
    it 'returns no cops when the file does not exist' do
      expect(file_helper.skipped_cops(test_file)).to eq([])
    end
  end
end
