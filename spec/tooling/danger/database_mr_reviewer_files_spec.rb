# frozen_string_literal: true

require 'gitlab/dangerfiles/spec_helper'
require 'fast_spec_helper'
require 'webmock/rspec'

require_relative '../../../danger/plugins/database_mr_reviewer_files'

RSpec.describe Tooling::Danger::DatabaseMrReviewerFiles, feature_category: :database do
  include_context 'with dangerfile'

  let(:fake_danger) { DangerSpecHelper.fake_danger.include(described_class) }

  let(:flow_inputs_url) do
    'https://gitlab.com/api/v4/projects/components%2Fagents-and-flows%2Fdatabase-mr-reviewer' \
      '/repository/files/flow_inputs.yml/raw?ref=main'
  end

  let(:deleted_files) { ['.ai/principles/distilled/database-queries.md'] }
  let(:renamed_files) { [] }
  let(:target_branch) { 'master' }
  let(:response_status) { 200 }
  let(:project) { 'gitlab-org/gitlab' }
  let(:flow_inputs) do
    <<~YAML
      project: #{project}
      flows:
        flows/db-review-queries.yml:
          ref: master
          files:
            - .ai/database-review/queries.md
            - .ai/principles/distilled/database-queries.md
        flows/db-review-migrations.yml:
          ref: master
          files:
            - .ai/principles/distilled/database-queries.md
    YAML
  end

  subject(:rule) { fake_danger.new(helper: fake_helper) }

  before do
    allow(fake_helper).to receive_messages(
      deleted_files: deleted_files,
      renamed_files: renamed_files,
      mr_target_branch: target_branch
    )

    stub_request(:get, flow_inputs_url).to_return(status: response_status, body: flow_inputs)
  end

  describe '#check!' do
    context 'when the merge request deletes a listed file' do
      it 'fails with the removed path, the flows that read it and the flow project', :aggregate_failures do
        expect(rule).to receive(:fail) do |message|
          expect(message).to include(
            '- `.ai/principles/distilled/database-queries.md`, read by ' \
              '`flows/db-review-queries.yml`, `flows/db-review-migrations.yml`'
          )
          expect(message).to include(described_class::FLOW_PROJECT_URL, described_class::FLOW_INPUTS_URL)
          expect(message).not_to include('`.ai/database-review/queries.md`')
        end

        rule.check!
      end
    end

    context 'when the merge request moves a listed file out of .ai/' do
      let(:deleted_files) { [] }
      let(:renamed_files) do
        [{ before: '.ai/principles/distilled/database-queries.md', after: 'doc/database-queries.md' }]
      end

      it 'fails' do
        expect(rule).to receive(:fail)

        rule.check!
      end
    end

    context 'when the merge request removes only files that no flow reads' do
      let(:deleted_files) { ['.ai/other.md'] }

      it 'does not fail' do
        expect(rule).not_to receive(:fail)

        rule.check!
      end
    end

    context 'when the merge request removes no file in .ai/' do
      let(:deleted_files) { ['app/models/old.rb'] }

      it 'does not download the list or fail', :aggregate_failures do
        expect(rule).not_to receive(:fail)

        rule.check!

        expect(a_request(:get, flow_inputs_url)).not_to have_been_made
      end
    end

    context 'when the merge request targets another branch than the flow ref' do
      let(:target_branch) { '18-6-stable-ee' }

      it 'does not fail' do
        expect(rule).not_to receive(:fail)

        rule.check!
      end
    end

    context 'when the list names another project' do
      let(:project) { 'gitlab-org/other' }

      it 'does not fail' do
        expect(rule).not_to receive(:fail)

        rule.check!
      end
    end

    context 'when the download returns an error' do
      let(:response_status) { 404 }

      it 'does not fail', :aggregate_failures do
        expect(rule).not_to receive(:fail)

        expect { rule.check! }.to output(/returned 404/).to_stdout
      end
    end

    context 'when the list is not valid YAML' do
      let(:flow_inputs) { "flows: [unclosed\n  - x: : y" }

      it 'does not fail', :aggregate_failures do
        expect(rule).not_to receive(:fail)

        expect { rule.check! }.to output(/Ignoring/).to_stdout
      end
    end

    context 'when the list names flows as an array' do
      let(:flow_inputs) { "project: gitlab-org/gitlab\nflows:\n  - flows/db-review-queries.yml\n" }

      it 'does not fail', :aggregate_failures do
        expect(rule).not_to receive(:fail)

        expect { rule.check! }.to output(/Ignoring/).to_stdout
      end
    end

    context 'when the download times out' do
      before do
        stub_request(:get, flow_inputs_url).to_timeout
      end

      it 'does not fail', :aggregate_failures do
        expect(rule).not_to receive(:fail)

        expect { rule.check! }.to output(/Ignoring/).to_stdout
      end
    end
  end
end
