# frozen_string_literal: true

require 'spec_helper'

RSpec.describe LicenseTemplateFinder, feature_category: :subscription_management do
  let_it_be(:project) { create(:project) }

  let(:params) { {} }
  let(:fake_template_source) { double(::Gitlab::CustomFileTemplates) }
  let(:custom_template) { ::LicenseTemplate.new(key: 'foo', name: 'foo', project: project, category: nil, content: 'Template') }
  let(:custom_templates) { [custom_template] }

  subject(:finder) { described_class.new(project, params) }

  describe '#execute' do
    subject(:result) { finder.execute }

    before do
      expect(Gitlab::CustomFileTemplates)
        .to receive(:new)
        .with(::Gitlab::Template::CustomLicenseTemplate, project)
        .and_return(fake_template_source)

      allow(fake_template_source)
        .to receive(:find)
        .with(custom_template.key, nil)
        .and_return(custom_template)

      allow(fake_template_source)
        .to receive(:all)
        .and_return(custom_templates)
    end

    context 'when custom templates are enabled' do
      before do
        allow(fake_template_source).to receive(:enabled?).and_return(true)
      end

      it 'returns custom templates' do
        is_expected.to include(custom_template)
      end

      context 'when popular_only is requested' do
        let(:params) { { popular: true } }

        it 'does not return any custom templates' do
          is_expected.not_to include(custom_template)
        end
      end

      context 'when a custom template is specified by name' do
        let(:params) { { name: custom_template.key } }

        it 'returns the custom template if its name is specified' do
          is_expected.to eq(custom_template)
        end
      end
    end

    context 'when custom templates are disabled' do
      before do
        allow(fake_template_source).to receive(:enabled?).and_return(false)
      end

      it 'does not return any custom templates' do
        is_expected.not_to include(custom_template)
      end
    end
  end
end
