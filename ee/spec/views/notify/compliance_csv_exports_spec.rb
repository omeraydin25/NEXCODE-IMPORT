# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Compliance CSV export emails', :skip_html_escaped_tags_check, feature_category: :compliance_management do
  using RSpec::Parameterized::TableSyntax

  let(:group) { build_stubbed(:group, name: '<strong>Example & Co</strong>', path: 'example') }

  before do
    assign(:group, group)
  end

  where(:template, :translation_method) do
    'notify/compliance_frameworks_csv_email'          | :s_
    'notify/compliance_project_frameworks_csv_email'  | :s_
    'notify/compliance_standards_adherence_csv_email' | :s_
    'notify/compliance_violations_csv_email'          | :s_
    'notify/merge_commits_csv_email'                  | :_
  end

  with_them do
    it 'renders the group link with an escaped group name', :aggregate_failures do
      render template: template, formats: [:html]

      expect(rendered).to have_link(group.name, href: group_url(group))
      expect(rendered).to have_no_css('strong')
    end

    it 'escapes HTML in the translation while preserving the group link', :aggregate_failures do
      allow(view).to receive(translation_method).and_return(
        'Export <strong>ready</strong>: %{group_link} & confirmation.'
      )

      render template: template, formats: [:html]

      expect(rendered).to have_text('Export <strong>ready</strong>:')
      expect(rendered).to have_text('& confirmation.')
      expect(rendered).to have_no_css('strong')
      expect(rendered).to have_link(group.name, href: group_url(group))
    end
  end
end
