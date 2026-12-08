# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Banzai::Pipeline::CommitDescriptionPipeline, feature_category: :source_code_management do
  describe 'formatting a cherry-picked commit description html' do
    let_it_be(:project) { create(:project, :small_repo, :public) }

    it 'formats correctly' do
      markdown = <<~MESSAGE
        (cherry-picked from commit #{project.repository.commit.id})

        Co-authored-by: example <example@example.com>
      MESSAGE

      result = described_class.call(markdown, project: project)

      expect(result[:output].to_html).to include("</a>)\n\nCo-authored-by")
    end
  end

  describe 'commit trailer avatars after post-processing', :clean_gitlab_redis_cache do
    let_it_be(:project) { create(:project, :small_repo, :public) }

    let(:email) { 'unknown-trailer-author@example.com' }
    let(:url_with_root) { "http://#{Gitlab.config.gitlab.host}/gitlab" }

    subject(:avatar_src) do
      html = Banzai.render_and_post_process(
        "Signed-off-by: Unknown Author <#{email}>",
        project: project,
        pipeline: :commit_description,
        ref: project.default_branch,
        current_user: nil
      )

      Nokogiri::HTML.fragment(html).at_css('img.avatar')['src']
    end

    shared_examples 'an avatar the repository link filter leaves alone' do
      it 'does not point into the repository' do
        expect(avatar_src).not_to include("#{project.full_path}/-/")
      end
    end

    context 'when Gravatar is disabled' do
      before do
        stub_application_setting(gravatar_enabled: false)
      end

      it_behaves_like 'an avatar the repository link filter leaves alone'

      it 'uses the absolute URL of the default avatar' do
        expect(avatar_src).to eq(
          URI.join(Gitlab.config.gitlab.url, ActionController::Base.helpers.image_path('no_avatar.png')).to_s
        )
      end

      context 'with a relative URL root' do
        before do
          stub_config_setting(url: url_with_root, relative_url_root: '/gitlab')
          allow(ActionController::Base.helpers).to receive(:image_path).and_call_original
          allow(ActionController::Base.helpers).to receive(:image_path).with('no_avatar.png')
            .and_return('/gitlab/assets/no_avatar-digest.png')
        end

        it_behaves_like 'an avatar the repository link filter leaves alone'

        it 'keeps the relative URL root once' do
          expect(avatar_src).to eq("#{url_with_root}/assets/no_avatar-digest.png")
        end
      end
    end

    context 'when Gravatar is enabled' do
      before do
        stub_application_setting(gravatar_enabled: true)
      end

      it_behaves_like 'an avatar the repository link filter leaves alone'

      it 'uses the Gravatar URL' do
        expect(avatar_src).to start_with('https://www.gravatar.com/avatar/')
      end

      context 'with a relative URL root' do
        before do
          stub_config_setting(url: url_with_root, relative_url_root: '/gitlab')
        end

        it_behaves_like 'an avatar the repository link filter leaves alone'
      end
    end
  end
end
