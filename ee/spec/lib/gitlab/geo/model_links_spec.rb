# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::ModelLinks, feature_category: :geo_replication do
  let(:url_helpers) { Gitlab::Routing.url_helpers }

  describe '#links' do
    subject(:links) { described_class.new(model).links }

    context 'when Geo is enabled' do
      let_it_be(:geo_node) { create(:geo_node) }

      context 'with a project' do
        let_it_be(:model) { create(:project) }

        it 'returns the view, documentation and troubleshooting links' do
          expect(links).to eq([
            { type: 'view_model', text: s_('Geo|View project'), link: url_helpers.admin_project_url(model) },
            {
              type: 'model_docs',
              text: s_('Geo|Projects documentation'),
              link: url_helpers.help_page_url('user/project/_index.md')
            },
            {
              type: 'troubleshooting',
              text: s_('Geo|View troubleshooting docs'),
              link: url_helpers.help_page_url('administration/geo/replication/troubleshooting/common.md')
            }
          ])
        end
      end

      context 'with a model that has no view or documentation link' do
        let(:model) { build_stubbed(:label) }

        it 'returns only the troubleshooting link' do
          expect(links.pluck(:type)).to eq(['troubleshooting'])
        end
      end

      context 'when building the view link raises an error' do
        let_it_be(:model) { create(:project) }

        where(:error) do
          [
            [ActionController::UrlGenerationError.new('No route matches')],
            [NotImplementedError.new('No URL builder defined')]
          ]
        end

        with_them do
          before do
            allow(url_helpers).to receive(:admin_project_url).and_raise(error)
          end

          it 'returns the other links and reports the error' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception)
              .with(error, model_class: 'Project', model_id: model.id)

            expect(links.pluck(:type)).to eq(%w[model_docs troubleshooting])
          end
        end
      end
    end

    context 'when Geo is disabled' do
      let_it_be(:model) { create(:project) }

      it 'does not return the troubleshooting link' do
        expect(links.pluck(:type)).to eq(%w[view_model model_docs])
      end
    end
  end
end
