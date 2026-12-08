# frozen_string_literal: true

RSpec.describe QA::Resource::Project do
  describe '#api_post_body' do
    subject(:post_body) { project.api_post_body }

    let(:project) do
      described_class.new.tap do |project|
        project.personal_namespace = 'qa-user'
      end
    end

    before do
      allow(QA::Runtime::Env).to receive(:use_sha256_repository_object_storage).and_return(use_sha256)
    end

    context 'when SHA256 repositories are requested' do
      let(:use_sha256) { true }

      it 'requests a SHA256 repository' do
        expect(post_body).to include(repository_object_format: 'sha256')
      end

      context 'with a template' do
        before do
          project.template_name = 'dotnetcore'
        end

        it 'leaves the object format to the template' do
          expect(post_body).to include(template_name: 'dotnetcore')
          expect(post_body).not_to have_key(:repository_object_format)
        end
      end
    end

    context 'when SHA256 repositories are not requested' do
      let(:use_sha256) { false }

      it 'does not set an object format' do
        expect(post_body).not_to have_key(:repository_object_format)
      end
    end
  end
end
