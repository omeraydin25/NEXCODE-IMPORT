# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::WorkItemsController, feature_category: :team_planning do
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be(:work_item) { create(:work_item, project: project) }
  let_it_be(:user) { create(:user, developer_of: project) }

  before do
    project.project_setting.update!(duo_features_enabled: true)
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    sign_in(user)
  end

  describe 'GET #show' do
    subject(:get_show) { get project_work_item_path(project, work_item.iid) }

    context 'when the flag is off' do
      before do
        stub_feature_flags(dap_software_factory: false)
      end

      it 'pushes dap_software_factory as off' do
        get_show

        expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactory: false)
      end
    end

    context 'when the flag is on for the project' do
      before do
        stub_feature_flags(dap_software_factory: project)
      end

      it 'pushes dap_software_factory as on' do
        get_show

        expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactory: true)
      end

      context 'when Duo features are disabled for the project' do
        before do
          project.project_setting.update!(duo_features_enabled: false)
        end

        it 'pushes dap_software_factory as off' do
          get_show

          expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactory: false)
        end
      end

      context 'when the AI Catalog stage check fails' do
        before do
          allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(false)
        end

        it 'pushes dap_software_factory as off' do
          get_show

          expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactory: false)
        end
      end
    end

    context 'when the flag is on for the top-level group' do
      before do
        stub_feature_flags(dap_software_factory: group)
      end

      it 'pushes dap_software_factory as on' do
        get_show

        expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactory: true)
      end
    end

    context 'when the flag is on for another project' do
      before do
        stub_feature_flags(dap_software_factory: create(:project))
      end

      it 'pushes dap_software_factory as off' do
        get_show

        expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactory: false)
      end
    end

    context 'with dap_software_factory_side_panel' do
      context 'when the flag is off' do
        before do
          stub_feature_flags(dap_software_factory_side_panel: false)
        end

        it 'pushes dap_software_factory_side_panel as off' do
          get_show

          expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactorySidePanel: false)
        end
      end

      context 'when the flag is on for the top-level group' do
        before do
          stub_feature_flags(dap_software_factory_side_panel: group)
        end

        it 'pushes dap_software_factory_side_panel as on' do
          get_show

          expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactorySidePanel: true)
        end
      end

      context 'when the flag is on for the project only' do
        before do
          stub_feature_flags(dap_software_factory_side_panel: project)
        end

        it 'pushes dap_software_factory_side_panel as off' do
          get_show

          expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactorySidePanel: false)
        end
      end

      context 'when the flag is on for another group' do
        before do
          stub_feature_flags(dap_software_factory_side_panel: create(:group))
        end

        it 'pushes dap_software_factory_side_panel as off' do
          get_show

          expect(response.body).to have_pushed_frontend_feature_flags(dapSoftwareFactorySidePanel: false)
        end
      end
    end
  end
end
