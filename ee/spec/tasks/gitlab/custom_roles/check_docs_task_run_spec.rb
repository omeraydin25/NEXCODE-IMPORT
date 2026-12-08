# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

RSpec.describe Tasks::Gitlab::CustomRoles::CheckDocsTask, feature_category: :permissions do
  it 'aborts when custom roles documentation is outdated' do
    Dir.mktmpdir do |dir|
      docs_path = File.join(dir, 'docs.md')
      template_path = File.join(dir, 'template.erb')

      File.write(docs_path, 'outdated documentation')
      File.write(template_path, 'expected documentation')

      task = described_class.new(dir, docs_path, template_path)

      expect { task.run }.to raise_error(SystemExit)
    end
  end
end
