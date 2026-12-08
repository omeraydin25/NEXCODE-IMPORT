# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'gitlab:env:info', feature_category: :tooling do
  before do
    Rake.application.rake_require 'tasks/gitlab/info'

    allow(Gitlab::Popen).to receive(:popen).and_call_original
    {
      %w[rvm --version] => 'rvm 1.29.12 (latest) by Michal Papis',
      %w[ruby --version] => 'ruby 3.4.10p123 (2026-01-01 revision abc) [x86_64-linux]',
      %w[bundle --version] => 'Bundler version 2.6.9',
      %w[rake --version] => 'rake, version 13.3.0'
    }.each { |command, output| allow(Gitlab::Popen).to receive(:popen).with(command).and_return([output, 0]) }

    allow_next_instances_of(Gitlab::GitalyClient::ServerService, nil) do |service|
      allow(service).to receive(:info)
        .and_return(Gitaly::ServerInfoResponse.new(server_version: '18.0.0', git_version: '2.50.0'))
    end
  end

  it 'prints the tool versions parsed from their output' do
    expect { run_rake_task('gitlab:env:info') }.to output(
      a_string_including(
        "RVM Version:\t1.29.12",
        "Ruby Version:\t3.4.10p123",
        "Bundler Version:2.6.9",
        "Rake Version:\t13.3.0"
      )
    ).to_stdout
  end
end
