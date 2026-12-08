# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WebpackHelper, feature_category: :tooling do
  let(:source) { 'foo.js' }
  let(:asset_path) { "/assets/webpack/#{source}" }

  before do
    allow(helper).to receive(:vite_enabled?).and_return(false)
  end

  describe '#prefetch_link_tag' do
    it 'returns prefetch link tag' do
      expect(helper.prefetch_link_tag(source)).to eq("<link rel=\"prefetch\" href=\"/#{source}\">")
    end
  end

  describe '#webpack_preload_asset_tag' do
    before do
      allow(Gitlab::Webpack::Manifest).to receive(:asset_paths).and_return([asset_path])
      allow(helper).to receive(:content_security_policy_nonce).and_return('noncevalue')
    end

    it 'preloads the resource by default' do
      expect(helper).to receive(:preload_link_tag).with(asset_path, {}).and_call_original

      output = helper.webpack_preload_asset_tag(source)

      expect(output).to eq("<link rel=\"preload\" href=\"#{asset_path}\" as=\"script\" type=\"text/javascript\" nonce=\"noncevalue\">")
    end

    it 'prefetches the resource if explicitly asked' do
      expect(helper).to receive(:prefetch_link_tag).with(asset_path).and_call_original

      output = helper.webpack_preload_asset_tag(source, prefetch: true)

      expect(output).to eq("<link rel=\"prefetch\" href=\"#{asset_path}\">")
    end
  end

  describe '#bundler_manifest_filename' do
    before do
      allow(Gitlab.config.webpack).to receive(:bundler).and_return('webpack')
    end

    it 'uses the Webpack manifest by default' do
      expect(helper.bundler_manifest_filename).to eq(Gitlab.config.webpack.manifest_filename)
    end

    context 'when ENABLE_RSPACK is set' do
      before do
        stub_env('ENABLE_RSPACK', 'true')
      end

      it 'uses the Rspack manifest' do
        expect(helper.bundler_manifest_filename).to eq('manifest.rspack.json')
      end
    end

    context 'when the configured bundler is Rspack' do
      before do
        allow(Gitlab.config.webpack).to receive(:bundler).and_return('rspack')
      end

      it 'uses the Rspack manifest' do
        expect(helper.bundler_manifest_filename).to eq('manifest.rspack.json')
      end

      it 'lets ENABLE_RSPACK override the configuration' do
        stub_env('ENABLE_RSPACK', 'false')

        expect(helper.bundler_manifest_filename).to eq(Gitlab.config.webpack.manifest_filename)
      end
    end

    context 'in production' do
      before do
        stub_rails_env('production')
      end

      it 'uses the Rspack manifest' do
        expect(helper.bundler_manifest_filename).to eq('manifest.rspack.json')
      end

      it 'ignores ENABLE_RSPACK=false' do
        stub_env('ENABLE_RSPACK', 'false')

        expect(helper.bundler_manifest_filename).to eq('manifest.rspack.json')
      end
    end
  end

  context 'when vite enabled' do
    let(:bundle) { 'bundle.js' }

    before do
      stub_rails_env('development')

      allow(helper).to receive_messages(vite_javascript_tag: 'vite', vite_enabled?: true)
    end

    describe '#webpack_bundle_tag' do
      it 'return vite javascript tag' do
        expect(helper.webpack_bundle_tag(bundle)).to eq('vite')
      end

      it 'forwards options to the vite javascript tag' do
        expect(helper).to receive(:vite_javascript_tag).with(bundle, blocking: 'render')

        helper.webpack_bundle_tag(bundle, blocking: 'render')
      end
    end
  end

  describe '#webpack_bundle_tag' do
    let(:bundle) { 'bundle.js' }

    before do
      allow(helper).to receive(:webpack_entrypoint_paths).with(bundle).and_return([asset_path])
    end

    it 'forwards options to the javascript include tag' do
      expect(helper).to receive(:javascript_include_tag).with(asset_path, blocking: 'render')

      helper.webpack_bundle_tag(bundle, blocking: 'render')
    end
  end

  describe '#webpack_controller_bundle_tags' do
    before do
      allow(helper.controller).to receive_messages(
        controller_path: 'projects/jobs',
        action_name: 'show'
      )
      allow(Gitlab::Webpack::Manifest).to receive(:entrypoint_paths) do |entry|
        raise Gitlab::Webpack::Manifest::AssetMissingError unless served_entries.include?(entry)

        ["/assets/webpack/#{entry}.js"]
      end
    end

    context 'when the route has no page entry' do
      let(:served_entries) { ['main'] }

      it 'renders nothing, because the layout loads main on its own' do
        expect(helper.webpack_controller_bundle_tags).to be_empty
      end
    end

    context 'when the page has an entry' do
      let(:served_entries) { ['pages.projects.jobs.show'] }

      it 'renders the page entry' do
        expect(helper.webpack_controller_bundle_tags).to include('pages.projects.jobs.show.js')
      end
    end

    context 'when a route segment has no bundle' do
      let(:served_entries) { ['pages.projects'] }

      it 'walks up to the ancestor entry' do
        expect(helper.webpack_controller_bundle_tags).to include('pages.projects.js')
      end
    end
  end

  describe '#universal_stylesheet_link_tag' do
    let(:path) { 'application' }
    let(:options) { { media: '(prefers-color-scheme: dark)' } }
    let(:dev_server_enabled) { false }
    let(:output) { Capybara.string(helper.universal_stylesheet_link_tag(path, **options)) }

    subject(:link_tag) { output.first('link', visible: :all) }

    before do
      allow(Gitlab.config.webpack.dev_server).to receive(:enabled).and_return(dev_server_enabled)
      allow(Gitlab::Webpack::Manifest).to receive(:entrypoint_paths)
        .with("styles/#{path}", manifest_filename: anything) do
          %W[/assets/webpack/runtime.bundle.js /assets/webpack/styles/#{path}.css
            /assets/webpack/styles/#{path}.bundle.js]
        end
    end

    it 'links the stylesheet from the Rspack manifest' do
      expect(output).to have_css('link', visible: :all, count: 1)
      expect(link_tag[:href]).to eq('/assets/webpack/styles/application.css')
      expect(link_tag[:media]).to eq('(prefers-color-scheme: dark)')
      expect(output).not_to have_css('script', visible: :all)
    end

    context 'with the dev server' do
      let(:dev_server_enabled) { true }

      it 'also loads the entry scripts for hot module replacement' do
        expect(link_tag[:href]).to eq('/assets/webpack/styles/application.css')
        expect(output.all('script', visible: :all).pluck(:src))
          .to eq(%w[/assets/webpack/runtime.bundle.js /assets/webpack/styles/application.bundle.js])
      end
    end

    context 'when Vite is enabled' do
      let(:options) { {} }

      before do
        allow(helper).to receive(:vite_enabled?).and_return(true)

        allow(ViteRuby.instance.manifest).to receive(:path_for)
                                               .with("styles/#{path}.css", type: :stylesheet)
                                               .and_return("/assets/vite/styles/#{path}.css")
      end

      it 'uses vite_stylesheet_tag' do
        expect(link_tag[:rel]).to eq('stylesheet')
        expect(link_tag[:href]).to eq('/assets/vite/styles/application.css')
      end
    end

    context 'when rendering an email' do
      before do
        allow(helper).to receive(:controller).and_return(ActionMailer::Base.new)
      end

      it 'uses the asset pipeline' do
        expect(link_tag[:href]).to match_asset_path("#{path}.css")
        expect(output).not_to have_css('script', visible: :all)
      end
    end
  end

  describe '#universal_path_to_stylesheet' do
    let(:path) { 'application' }

    before do
      allow(Gitlab::Webpack::Manifest).to receive(:entrypoint_paths)
        .with("styles/#{path}", manifest_filename: anything)
        .and_return(%W[/assets/webpack/styles/#{path}.css])
    end

    it 'uses the Rspack manifest' do
      expect(helper.universal_path_to_stylesheet(path)).to eq('/assets/webpack/styles/application.css')
    end

    it 'prefixes the relative URL root' do
      allow(ActionController::Base.helpers.config).to receive(:relative_url_root).and_return('/gitlab')

      expect(helper.universal_path_to_stylesheet(path)).to eq('/gitlab/assets/webpack/styles/application.css')
    end

    context 'when Vite is enabled' do
      let(:out_path) { 'out/application' }

      before do
        allow(helper).to receive(:vite_enabled?).and_return(true)
        allow(ViteRuby.instance.manifest).to receive(:path_for)
                                               .with("styles/#{path}.css")
                                               .and_return(out_path)
      end

      it 'uses the Vite manifest' do
        expect(helper.universal_path_to_stylesheet(path)).to be(out_path)
      end
    end

    context 'when rendering an email' do
      before do
        allow(helper).to receive(:controller).and_return(ActionMailer::Base.new)
      end

      it 'uses the asset pipeline' do
        expect(helper.universal_path_to_stylesheet(path)).to match_asset_path("#{path}.css")
      end
    end
  end
end
