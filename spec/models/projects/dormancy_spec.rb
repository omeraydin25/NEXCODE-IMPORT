# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Dormancy, feature_category: :groups_and_projects do
  include ProjectHelpers

  describe '#dormant?' do
    let_it_be_with_reload(:project) { create(:project, name: 'test-project') }

    it_behaves_like 'returns true if project is dormant'
  end

  describe '.dormant' do
    before do
      stub_application_setting(inactive_projects_min_size_mb: 5)
      stub_application_setting(inactive_projects_send_warning_email_after_months: 12)
    end

    it 'returns projects that are dormant' do
      create_project_with_statistics.tap do |project|
        project.update!(last_activity_at: Time.current)
      end
      create_project_with_statistics.tap do |project|
        project.update!(last_activity_at: 13.months.ago)
      end
      dormant_large_project = create_project_with_statistics(with_data: true, size_multiplier: 2.gigabytes)
                                 .tap { |project| project.update!(last_activity_at: 2.years.ago) }
      create_project_with_statistics(with_data: true, size_multiplier: 2.gigabytes)
                               .tap { |project| project.update!(last_activity_at: 1.month.ago) }

      expect(described_class.dormant(Project.all)).to contain_exactly(dormant_large_project)
    end
  end
end
