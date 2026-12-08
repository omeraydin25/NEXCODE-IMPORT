# frozen_string_literal: true

require "fog/google"

RSpec.describe QA::Tools::Ci::QaChanges, feature_category: :tooling do
  include QA::Support::Helpers::StubEnv
  subject(:qa_changes) { described_class.new(mr_diff) }

  before do
    allow(File).to receive(:directory?).and_return(false)
  end

  context "with spec only changes" do
    let(:mr_diff) do
      [
        { path: "qa/qa/specs/features/test_spec.rb", diff: "" },
        { path: "qa/qa/specs/features/another_test_spec.rb", diff: "" }
      ]
    end

    it ".qa_tests return changed specs" do
      expect(qa_changes.qa_tests).to eq(
        ["qa/specs/features/test_spec.rb", "qa/specs/features/another_test_spec.rb"]
      )
    end

    it ".framework_changes? return false" do
      expect(qa_changes.framework_changes?).to be(false)
    end

    it ".quarantine_changes? return false" do
      expect(qa_changes.quarantine_changes?).to be(false)
    end
  end

  context "with only unit test changes" do
    let(:mr_diff) do
      [
        { path: "spec/features/test_spec.rb", diff: "" },
        { path: "ee/spec/features/another_test_spec.rb", diff: "" }
      ]
    end

    it ".only_changes_to_non_e2e_spec_files? returns true" do
      expect(qa_changes.only_changes_to_non_e2e_spec_files?).to be(true)
    end
  end

  context "with framework changes" do
    let(:mr_diff) { [{ path: "qa/qa.rb" }] }

    it ".qa_tests do not return specific specs" do
      expect(qa_changes.qa_tests).to be_empty
    end

    it ".framework_changes? return true" do
      expect(qa_changes.framework_changes?).to be(true)
    end

    it ".quarantine_changes? return false" do
      expect(qa_changes.quarantine_changes?).to be(false)
    end
  end

  context "with shared example changes" do
    let(:mr_diff) { [{ path: "qa/qa/specs/features/shared_context/some_context.rb", diff: "" }] }

    it ".qa_tests do not return specific specs" do
      expect(qa_changes.qa_tests).to be_empty
    end
  end

  context "with empty diff" do
    let(:mr_diff) { [] }

    it ".framework_changes? return false" do
      expect(qa_changes.framework_changes?).to be(false)
    end

    it ".quarantine_changes? return false" do
      expect(qa_changes.quarantine_changes?).to be(false)
    end

    it ".only_spec_removal? return false" do
      expect(qa_changes.only_spec_removal?).to be(false)
    end

    it ".qa_tests returns empty array" do
      expect(qa_changes.qa_tests).to eq([])
    end

    it ".only_changes_to_non_e2e_spec_files? returns false" do
      expect(qa_changes.only_changes_to_non_e2e_spec_files?).to be(false)
    end
  end

  context "with non qa changes" do
    let(:mr_diff) { [{ path: "Gemfile" }] }

    it ".framework_changes? return false" do
      expect(qa_changes.framework_changes?).to be(false)
    end

    it ".quarantine_changes? return false" do
      expect(qa_changes.quarantine_changes?).to be(false)
    end

    context "with from_code_path_mapping option for #qa_tests" do
      let(:code_paths_mapping_data) do
        {
          "./qa/specs/features/test_spec.rb:23" => %w[lib/model.rb lib/second.rb],
          "./qa/specs/features/test_spec_2.rb:11" => ['app/controller.rb']
        }
      end

      let(:selected_specs) { ["qa/specs/features/test_spec.rb"] }
      let(:gcs_project_id) { 'gitlab-qa-resources' }
      let(:gcs_creds) { 'gcs-creds' }
      let(:gcs_bucket_name) { 'metrics-gcs-bucket' }
      let(:gcs_client) { double("Fog::Google::StorageJSON::Real", put_object: nil) } # rubocop:disable RSpec/VerifiedDoubles -- instance_double complains put_object is not implemented but it is

      let(:code_paths_mapping) do
        instance_double(QA::Tools::Ci::CodePathsMapping, import: code_paths_mapping_data)
      end

      before do
        stub_env('QA_CODE_PATH_MAPPINGS_GCS_CREDENTIALS', gcs_creds)

        allow(QA::Tools::Ci::CodePathsMapping).to receive(:new).and_return(code_paths_mapping)
        allow(Fog::Google::Storage).to receive(:new)
          .with(google_project: gcs_project_id, google_json_key_string: gcs_creds)
          .and_return(gcs_client)
      end

      context 'when there is a match from code paths mapping' do
        let(:mr_diff) { [{ path: 'lib/model.rb' }] }

        it "returns specific specs" do
          expect(qa_changes.qa_tests(from_code_path_mapping: true)).to eq(selected_specs)
        end
      end

      context 'when there is no match from code paths mapping' do
        let(:mr_diff) { [{ path: 'lib/new.rb' }] }

        it "returns nil" do
          expect(qa_changes.qa_tests(from_code_path_mapping: true)).to be_empty
        end
      end

      context 'when code paths mapping import returns nil' do
        let(:mr_diff) { [{ path: 'lib/model.rb' }] }
        let(:code_paths_mapping) do
          instance_double(QA::Tools::Ci::CodePathsMapping, import: nil)
        end

        it "raises a mapping error" do
          expect { qa_changes.qa_tests(from_code_path_mapping: true) }
            .to raise_error(QA::Tools::Ci::E2eTestSelector::MappingUnavailableError)
        end
      end

      context "with frontend selective execution" do
        let(:frontend_code_paths_mapping_data) do
          {
            "./qa/specs/features/browser_ui/1_manage/project/create_project_spec.rb:123" =>
              %w[/builds/gitlab-org/gitlab/app/assets/javascripts/projects/new/index.js /builds/gitlab-org/
                gitlab/app/views/projects/new.html.haml],
            "./qa/specs/features/browser_ui/2_plan/issue/create_issue_spec.rb:45" => [
              "/builds/gitlab-org/gitlab/app/assets/javascripts/issues/new/index.js"
            ]
          }
        end

        let(:backend_code_paths_mapping_data) do
          {
            "./qa/specs/features/api/test_spec.rb:23" => ["lib/model.rb"],
            "./qa/specs/features/ui/test_spec_2.rb:11" => ["app/controller.rb"]
          }
        end

        let(:frontend_code_paths_mapping) do
          instance_double(QA::Tools::Ci::CodePathsMapping, import: frontend_code_paths_mapping_data)
        end

        let(:backend_code_paths_mapping) do
          instance_double(QA::Tools::Ci::CodePathsMapping, import: backend_code_paths_mapping_data)
        end

        before do
          stub_env('QA_CODE_PATH_MAPPINGS_GCS_CREDENTIALS', 'gcs-creds')
          stub_env('FRONTEND_SELECTIVE_EXECUTION', 'true')
          allow(QA::Tools::Ci::CodePathsMapping).to receive(:new).and_return(backend_code_paths_mapping,
            frontend_code_paths_mapping)
        end

        context "with frontend file changes" do
          let(:mr_diff) { [{ path: 'app/assets/javascripts/projects/new/index.js' }] }

          it "returns frontend-related specs from code paths mapping" do
            result = qa_changes.qa_tests(from_code_path_mapping: true)
            expect(result).to include("qa/specs/features/browser_ui/1_manage/project/create_project_spec.rb")
          end
        end

        context "with backend file changes" do
          let(:mr_diff) { [{ path: 'lib/model.rb' }] }

          it "returns backend-related specs from code paths mapping" do
            result = qa_changes.qa_tests(from_code_path_mapping: true)
            expect(result).to include("qa/specs/features/api/test_spec.rb")
          end
        end

        context "with both frontend and backend file changes" do
          let(:mr_diff) do
            [
              { path: 'app/assets/javascripts/projects/new/index.js' },
              { path: 'lib/model.rb' }
            ]
          end

          it "returns both frontend and backend specs without duplicates" do
            result = qa_changes.qa_tests(from_code_path_mapping: true)
            expect(result).to include(
              "qa/specs/features/browser_ui/1_manage/project/create_project_spec.rb",
              "qa/specs/features/api/test_spec.rb"
            )
            expect(result.uniq.length).to eq(result.length)
          end
        end
      end
    end
  end

  describe "#only_mappable_changes?" do
    let(:mr_diff) { paths.map { |path| { path: path, diff: "" } } }

    let(:repo_root) { File.expand_path("..", QA::Runtime::Path.qa_root) }
    let(:runtime_ruby) { "def run\nend\n" }
    let(:files) do
      mr_diff.reject { |change| change[:deleted_file] }.to_h { |change| [change[:path], runtime_ruby] }
    end

    def repo_path(file)
      file.to_s.delete_prefix("#{repo_root}/") if file.to_s.start_with?("#{repo_root}/")
    end

    before do
      stub_env("FRONTEND_SELECTIVE_EXECUTION", "true")

      %i[file? exist?].each do |method|
        allow(File).to receive(method).and_wrap_original do |original, file|
          path = repo_path(file)
          path ? files.key?(path) : original.call(file)
        end
      end

      allow(File).to receive(:read).and_wrap_original do |original, file, *args, **kwargs|
        path = repo_path(file)
        next original.call(file, *args, **kwargs) unless path

        files.fetch(path) { raise Errno::ENOENT, file.to_s }
      end
    end

    context "with mapped code and files that never run in GitLab" do
      let(:paths) do
        %w[
          app/models/user.rb ee/lib/ee/api/search.rb app/assets/javascripts/issues/show.vue
          ee/app/assets/javascripts/ai/index.js spec/models/user_spec.rb ee/spec/frontend/ai/app_spec.js
          doc/user/index.md ee/config/feature_flags/beta/my_flag.yml db/docs/users.yml locale/gitlab.pot
        ]
      end

      it { expect(qa_changes.only_mappable_changes?).to be(true) }
    end

    %w[
      app/views/projects/show.html.haml ee/app/assets/javascripts/ai/queries/get.query.graphql
      config/authz/roles/maintainer.yml db/migrate/20261118111622_add_column.rb db/structure.sql
      locale/de/gitlab.po lib/tasks/gitlab/db.rake .gitlab/ci/qa.gitlab-ci.yml scripts/rspec_helpers.sh
      qa/qa/page/main/menu.rb Gemfile.lock spec/contracts/consumer/internal/yarn.lock
    ].each do |path|
      context "with #{path}" do
        let(:paths) { ["app/models/user.rb", path] }

        it { expect(qa_changes.only_mappable_changes?).to be(false) }
      end
    end

    context "with an empty diff" do
      let(:paths) { [] }

      it { expect(qa_changes.only_mappable_changes?).to be(false) }
    end

    context "when frontend selection is off" do
      before do
        stub_env("FRONTEND_SELECTIVE_EXECUTION", "false")
      end

      context "with frontend code" do
        let(:paths) { ["app/assets/javascripts/issues/show.vue"] }

        it { expect(qa_changes.only_mappable_changes?).to be(false) }
      end

      context "with backend code" do
        let(:paths) { ["app/models/user.rb"] }

        it { expect(qa_changes.only_mappable_changes?).to be(true) }
      end
    end

    context "with a renamed file" do
      let(:mr_diff) { [{ path: "app/models/new_name.rb", diff: "", renamed_file: true }] }

      it { expect(qa_changes.only_mappable_changes?).to be(false) }
    end

    context "with Ruby that only declares things" do
      let(:paths) { ["app/models/declared.rb"] }
      let(:files) { { "app/models/declared.rb" => lines.join } }

      context "with exposures and fields" do
        let(:lines) do
          ["# def in a comment\n", "class Declared < Grape::Entity\n",
            "  expose :id, documentation: { type: 'Integer' }\n", "  field :name, GraphQL::Types::String\n", "end\n"]
        end

        it { expect(qa_changes.only_mappable_changes?).to be(false) }
      end

      context "with runtime words only inside strings" do
        let(:lines) do
          ["class Declared < ApplicationRecord\n", "  validates :name, message: 'what users can do'\n",
            "  enum :state, { open: \"def -> proc\" }\n", "end\n"]
        end

        it { expect(qa_changes.only_mappable_changes?).to be(false) }
      end

      context "with boot-only blocks and trailing comments" do
        let(:lines) do
          ["module Declared\n", "  included do\n", "    has_many :widgets # do not remove\n", "  end\n",
            "  validates :name, format: \"#\" # def\n", "end\n"]
        end

        it { expect(qa_changes.only_mappable_changes?).to be(false) }
      end

      context "with runtime words only inside a heredoc" do
        let(:lines) do
          ["class Declared < ApplicationRecord\n", "  HELP = <<~TEXT\n", "    Use def to define -> things\n",
            "  TEXT\n", "  validates :name\n", "end\n"]
        end

        it { expect(qa_changes.only_mappable_changes?).to be(false) }
      end

      context "with a block inside string interpolation" do
        let(:lines) { ["class Declared < ApplicationRecord\n", "  NAME = \"\#{%w[a].map { |x| x }}\"\n", "end\n"] }

        it { expect(qa_changes.only_mappable_changes?).to be(true) }
      end

      context "with a block" do
        let(:lines) { ["class Declared < ApplicationRecord\n", "  after_save do |record|\n", "  end\n", "end\n"] }

        it { expect(qa_changes.only_mappable_changes?).to be(true) }
      end
    end

    %w[
      app/graphql/types/project_type.rb ee/app/graphql/ee/types/project_type.rb lib/api/entities/project.rb
      ee/lib/ee/api/entities/project.rb app/serializers/merge_request_widget_entity.rb
    ].each do |path|
      context "with response shape file #{path}" do
        let(:paths) { [path] }

        it { expect(qa_changes.only_mappable_changes?).to be(false) }
      end
    end

    context "with a GraphQL mutation" do
      let(:paths) { ["app/graphql/mutations/issues/create.rb"] }

      it { expect(qa_changes.only_mappable_changes?).to be(true) }
    end

    context "with a deleted file" do
      let(:mr_diff) { [{ path: "app/models/removed_model.rb", diff: "", deleted_file: true }] }

      it { expect(qa_changes.only_mappable_changes?).to be(false) }
    end

    context "with new files" do
      let(:mr_diff) { [{ path: path, diff: "", new_file: true }] }

      let(:files) { super().merge("app/assets/javascripts/shared.js" => "") }

      {
        "app/services/projects/create_service.rb" => true,
        "ee/app/assets/javascripts/ai/new.vue" => true,
        "ee/app/models/ee/project.rb" => false,
        "ee/lib/ee/gitlab/cleanup/remote_uploads.rb" => false,
        "app/assets/javascripts/pages/projects/new_page/index.js" => false,
        "ee/app/assets/javascripts/shared.js" => false
      }.each do |new_path, mappable|
        context "with #{new_path}" do
          let(:path) { new_path }

          it { expect(qa_changes.only_mappable_changes?).to be(mappable) }
        end
      end
    end
  end

  context "with quarantine changes" do
    let(:mr_diff) { [{ path: "qa/qa/specs/features/test_spec.rb", diff: "+ , quarantine: true" }] }

    it ".quarantine_changes? return true" do
      expect(qa_changes.quarantine_changes?).to be(true)
    end
  end

  %w[GITALY_SERVER_VERSION Gemfile.lock yarn.lock Dockerfile.assets].each do |dependency_file|
    context "when #{dependency_file} change" do
      let(:mr_diff) { [{ path: dependency_file }] }

      it ".qa_tests do not return specific specs" do
        expect(qa_changes.qa_tests).to be_empty
      end
    end
  end
end
