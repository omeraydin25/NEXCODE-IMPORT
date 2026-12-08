# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Elastic::MultiVersionClassProxy, feature_category: :global_search do
  subject(:proxy) { described_class.new(ProjectSnippet) }

  describe '#version' do
    it 'returns class proxy in specified version' do
      result = proxy.version('Latest')

      expect(result).to be_a(Elastic::Latest::SnippetClassProxy)
      expect(result.target).to eq(ProjectSnippet)
    end

    context 'for repository' do
      it 'returns class proxy in specified version' do
        repository_proxy = described_class.new(Repository)
        repository_result = repository_proxy.version('Latest')
        wiki_proxy = described_class.new(ProjectWiki)
        wiki_result = wiki_proxy.version('Latest')

        expect(repository_result).to be_a(Elastic::Latest::RepositoryClassProxy)
        expect(repository_result.target).to eq(Repository)
        expect(wiki_result).to be_a(Elastic::Latest::WikiClassProxy)
        expect(wiki_result.target).to eq(ProjectWiki)
      end
    end
  end

  describe 'method forwarding' do
    let(:old_target) { double(:old_target) }
    let(:new_target) { double(:new_target) }
    let(:response) do
      { "_index" => "gitlab-test", "_type" => "doc", "_id" => "snippet_1", "_version" => 3, "result" => "updated", "_shards" => { "total" => 2, "successful" => 1, "failed" => 0 }, "created" => false }
    end

    before do
      allow(proxy).to receive_messages(
        elastic_reading_target: old_target,
        elastic_writing_targets: [old_target, new_target]
      )
    end

    it 'forwards methods which should touch all write targets' do
      Elastic::Latest::SnippetClassProxy.methods_for_all_write_targets.each do |method|
        expect(new_target).to receive(method).and_return(response)
        expect(old_target).to receive(method).and_return(response)

        proxy.public_send(method)
      end
    end

    it 'forwards read methods to only reading target' do
      expect(old_target).to receive(:search)
      expect(new_target).not_to receive(:search)

      proxy.search

      expect(proxy).not_to respond_to(:method_missing)
    end

    it 'does not forward write methods which should touch specific version' do
      Elastic::Latest::SnippetClassProxy.methods_for_one_write_target.each do |method|
        expect(proxy).not_to respond_to(method)
      end
    end
  end
end
