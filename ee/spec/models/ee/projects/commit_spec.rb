# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EE::Projects::Commit, feature_category: :source_code_management do
  let_it_be(:project) { create(:project, :public, :small_repo) }
  let_it_be(:commit)  { project.commit }

  it { is_expected.to include_module(::Ai::Model) }

  describe '#resource_parent' do
    it 'returns the project' do
      expect(commit.resource_parent).to eq(project)
    end
  end

  describe '#has_agent_session?' do
    using RSpec::Parameterized::TableSyntax

    let(:commit_for_test) { project.commit }
    let(:session_url) { "#{Gitlab.config.gitlab.url}/#{project.full_path}/-/automate/agent-sessions/123" }
    let(:trailers_hash) { has_trailer ? { 'Duo-Session' => session_url } : {} }

    where(:feature_flag, :license, :duo_features, :setting_enabled, :has_trailer, :expected) do
      true  | true  | true  | true  | true  | true
      true  | true  | true  | true  | false | false
      false | true  | true  | true  | true  | false
      true  | false | true  | true  | true  | false
      true  | true  | false | true  | true  | false
      true  | true  | true  | false | true  | false
    end

    with_them do
      before do
        stub_feature_flags(dap_session_commit_tracking: feature_flag ? project : false)
        stub_licensed_features(ai_workflows: license)
        project.project_setting.update!(
          duo_features_enabled: duo_features,
          dap_session_tracking_enabled: setting_enabled
        )
        allow(commit_for_test).to receive(:trailers).and_return(trailers_hash)
      end

      it { expect(commit_for_test.has_agent_session?).to eq(expected) }
    end

    context 'when project is nil' do
      it 'returns false' do
        allow(commit_for_test).to receive(:project).and_return(nil)

        expect(commit_for_test.has_agent_session?).to be false
      end
    end

    context 'when trailers hash is empty (GraphQL ListCommits path)' do
      before do
        stub_licensed_features(ai_workflows: true)
        project.project_setting.update!(
          duo_features_enabled: true,
          dap_session_tracking_enabled: true
        )
        allow(commit_for_test).to receive(:trailers).and_return({})
      end

      context 'when safe_message contains the Duo-Session trailer' do
        before do
          allow(commit_for_test).to receive(:safe_message).and_return(
            "feat: implement feature\n\nSome description\n\nDuo-Session: #{session_url}\n"
          )
        end

        it 'returns true via regex fallback' do
          expect(commit_for_test.has_agent_session?).to be true
        end
      end

      context 'when the trailer does not name a session on this instance' do
        before do
          allow(commit_for_test).to receive(:safe_message).and_return(
            "feat: implement feature\n\n" \
              "Duo-Session: https://other.example.com/group/project/-/automate/agent-sessions/1\n"
          )
        end

        it 'still returns true, unlike agent_session_ids' do
          expect(commit_for_test.has_agent_session?).to be true
          expect(commit_for_test.agent_session_ids).to eq([])
        end
      end

      context 'when safe_message does not contain the Duo-Session trailer' do
        before do
          allow(commit_for_test).to receive(:safe_message).and_return(
            "feat: implement feature\n\nSome description\n"
          )
        end

        it 'returns false' do
          expect(commit_for_test.has_agent_session?).to be false
        end
      end

      context 'when the trailer line has CRLF endings, trailing text or an empty value' do
        where(:line) do
          [
            ["Duo-Session: #{Gitlab.config.gitlab.url}/group/project/-/automate/agent-sessions/1\r"],
            ["Duo-Session: #{Gitlab.config.gitlab.url}/group/project/-/automate/agent-sessions/1 (session 3)"],
            ['Duo-Session: ']
          ]
        end

        with_them do
          before do
            allow(commit_for_test).to receive(:safe_message).and_return("feat: x\n\n#{line}\n")
          end

          it 'still counts the trailer, as the Gitaly trailer path does' do
            expect(commit_for_test.has_agent_session?).to be true
          end
        end
      end
    end

    context 'when trailers is nil' do
      before do
        stub_licensed_features(ai_workflows: true)
        project.project_setting.update!(
          duo_features_enabled: true,
          dap_session_tracking_enabled: true
        )
        allow(commit_for_test).to receive(:trailers).and_return(nil)
      end

      context 'when safe_message contains the Duo-Session trailer' do
        before do
          allow(commit_for_test).to receive(:safe_message).and_return(
            "fix: update config\n\nDuo-Session: #{session_url}\n"
          )
        end

        it 'returns true via regex fallback' do
          expect(commit_for_test.has_agent_session?).to be true
        end
      end

      context 'when safe_message is nil' do
        before do
          allow(commit_for_test).to receive(:safe_message).and_return(nil)
        end

        it 'returns false' do
          expect(commit_for_test.has_agent_session?).to be false
        end
      end

      context 'when safe_message does not contain the trailer' do
        before do
          allow(commit_for_test).to receive(:safe_message).and_return("fix: update config\n")
        end

        it 'returns false' do
          expect(commit_for_test.has_agent_session?).to be false
        end
      end
    end
  end

  describe '#agent_session_ids' do
    let(:commit_for_test) { project.commit }
    let(:trailer_values) { [] }
    let(:trailers_hash) { trailer_values.empty? ? {} : { 'Duo-Session' => trailer_values.last } }
    let(:extended_trailers_hash) { trailer_values.empty? ? {} : { 'Duo-Session' => trailer_values } }

    def session_url(id)
      "#{Gitlab.config.gitlab.url}/#{project.full_path}/-/automate/agent-sessions/#{id}"
    end

    before do
      stub_licensed_features(ai_workflows: true)
      project.project_setting.update!(duo_features_enabled: true, dap_session_tracking_enabled: true)
      allow(commit_for_test).to receive_messages(trailers: trailers_hash, extended_trailers: extended_trailers_hash)
    end

    context 'without a Duo-Session trailer' do
      it 'returns nothing' do
        expect(commit_for_test.agent_session_ids).to eq([])
      end
    end

    context 'with one trailer' do
      let(:trailer_values) { [session_url(1)] }

      it 'returns the session id' do
        expect(commit_for_test.agent_session_ids).to eq([1])
      end
    end

    context 'with the URL a session writes' do
      let(:workflow) { build_stubbed(:duo_workflows_workflow, project: project) }
      let(:trailer_values) { [workflow.web_url] }

      it 'returns the session id' do
        expect(commit_for_test.agent_session_ids).to eq([workflow.id])
      end
    end

    context 'with several trailers, as on a squashed commit' do
      let(:trailer_values) { [session_url(1), session_url(2), "#{session_url(1)}?tab=logs"] }

      it 'returns each id once, in trailer order' do
        expect(commit_for_test.agent_session_ids).to eq([1, 2])
      end
    end

    context 'with more trailers than the cap' do
      let(:trailer_values) { (1..(described_class::MAX_AGENT_SESSIONS + 1)).map { |id| session_url(id) } }

      it 'keeps the first ones' do
        expect(commit_for_test.agent_session_ids).to eq((1..described_class::MAX_AGENT_SESSIONS).to_a)
      end
    end

    context 'when the trailer value is not a session URL on this instance' do
      let(:trailer_values) do
        [
          "https://example.com/#{project.full_path}/-/automate/agent-sessions/1",
          "#{Gitlab.config.gitlab.url}/#{project.full_path}",
          "#{Gitlab.config.gitlab.url}/#{project.full_path}/-/automate/agent-sessions/abc",
          'javascript:alert(1)',
          session_url(2)
        ]
      end

      it 'drops the value' do
        expect(commit_for_test.agent_session_ids).to eq([2])
      end
    end

    context 'with a group-level session URL' do
      let(:trailer_values) { ["#{Gitlab.config.gitlab.url}/groups/some-group/-/automate/agent-sessions/3"] }

      it 'drops it, since only project sessions write trailers' do
        expect(commit_for_test.agent_session_ids).to eq([])
      end
    end

    context 'when session tracking is disabled for the project' do
      let(:trailer_values) { [session_url(1)] }

      before do
        project.project_setting.update!(dap_session_tracking_enabled: false)
      end

      it 'returns nothing' do
        expect(commit_for_test.agent_session_ids).to eq([])
      end
    end

    context 'when project is nil' do
      let(:trailer_values) { [session_url(1)] }

      before do
        allow(commit_for_test).to receive(:project).and_return(nil)
      end

      it 'returns nothing' do
        expect(commit_for_test.agent_session_ids).to eq([])
      end
    end

    context 'when neither trailers nor a message are loaded' do
      let(:trailers_hash) { {} }
      let(:extended_trailers_hash) { {} }

      before do
        allow(commit_for_test).to receive(:safe_message).and_return(nil)
      end

      it 'returns nothing' do
        expect(commit_for_test.agent_session_ids).to eq([])
      end
    end

    context 'when trailers were not loaded with the commit' do
      let(:trailers_hash) { {} }
      let(:extended_trailers_hash) { {} }

      before do
        allow(commit_for_test).to receive(:safe_message).and_return(
          "Squash\n\nDuo-Session: #{session_url(1)}\nDuo-Session: #{session_url(2)} \n"
        )
      end

      it 'reads the trailers from the message' do
        expect(commit_for_test.agent_session_ids).to eq([1, 2])
      end

      context 'with CRLF line endings' do
        before do
          allow(commit_for_test).to receive(:safe_message).and_return(
            "Squash\r\n\r\nDuo-Session: #{session_url(1)}\r\nDuo-Session: #{session_url(2)}\r\n"
          )
        end

        it 'reads the trailers from the message' do
          expect(commit_for_test.agent_session_ids).to eq([1, 2])
        end
      end

      context 'with text after the value' do
        before do
          allow(commit_for_test).to receive(:safe_message)
            .and_return("Fix\n\nDuo-Session: #{session_url(1)} (session 3)\n")
        end

        it 'does not resolve it, like a Gitaly trailer with that value' do
          expect(commit_for_test.agent_session_ids).to eq([])
          expect(commit_for_test.has_agent_session?).to be true
        end
      end

      context 'with repeated and too many trailers' do
        before do
          lines = (1..(described_class::MAX_AGENT_SESSIONS + 1)).map { |id| "Duo-Session: #{session_url(id)}" }
          allow(commit_for_test).to receive(:safe_message).and_return(
            "Squash\n\nDuo-Session: #{session_url(1)}\n#{lines.join("\n")}\n"
          )
        end

        it 'deduplicates and caps like the trailer path' do
          expect(commit_for_test.agent_session_ids).to eq((1..described_class::MAX_AGENT_SESSIONS).to_a)
        end
      end
    end

    context 'when the trailers have no Duo-Session key' do
      let(:trailers_hash) { { 'Signed-off-by' => 'Someone <someone@example.com>' } }
      let(:extended_trailers_hash) { { 'Signed-off-by' => ['Someone <someone@example.com>'] } }

      before do
        allow(commit_for_test).to receive(:safe_message).and_return("Fix\n\nDuo-Session: #{session_url(1)}\n")
      end

      it 'returns nothing without falling back to the message' do
        expect(commit_for_test.agent_session_ids).to eq([])
      end
    end

    context 'when only the single-value trailers hash is loaded' do
      let(:trailers_hash) { { 'Duo-Session' => session_url(1) } }

      context 'and extended_trailers is empty' do
        let(:extended_trailers_hash) { {} }

        it 'reads the trailer value' do
          expect(commit_for_test.agent_session_ids).to eq([1])
        end
      end

      context 'and extended_trailers is nil' do
        let(:extended_trailers_hash) { nil }

        it 'reads the trailer value' do
          expect(commit_for_test.agent_session_ids).to eq([1])
        end
      end
    end
  end
end
