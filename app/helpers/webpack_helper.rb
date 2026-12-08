# frozen_string_literal: true

module WebpackHelper
  include ViteHelper

  def prefetch_link_tag(source)
    href = asset_path(source)

    link_tag = tag.link(rel: 'prefetch', href: href)

    early_hints_link = "<#{href}>; rel=prefetch"

    request.send_early_hints("Link" => early_hints_link)

    link_tag
  end

  def webpack_bundle_tag(bundle, **options)
    if vite_enabled?
      vite_javascript_tag(bundle, **options)
    else
      javascript_include_tag(*webpack_entrypoint_paths(bundle), **options)
    end
  end

  def webpack_preload_asset_tag(asset, options = {})
    return if vite_enabled?

    path = Gitlab::Webpack::Manifest.asset_paths(asset, manifest_filename: bundler_manifest_filename).first

    if options.delete(:prefetch)
      prefetch_link_tag(path)
    else
      preload_link_tag(path, options)
    end
  rescue Gitlab::Webpack::Manifest::AssetMissingError
    # In development/test, incremental compilation may be enabled, meaning not
    # all chunks may be available/split out
    raise unless Gitlab.dev_or_test_env?
  end

  def webpack_controller_bundle_tags(custom_action_name = nil)
    chunks = []

    action_name = custom_action_name || controller.action_name
    action = case action_name
             when 'create' then 'new'
             when 'update' then 'edit'
             else action_name
             end

    route = [*controller.controller_path.split('/'), action].compact

    until chunks.any? || route.empty?
      entrypoint = "pages.#{route.join('.')}"
      begin
        chunks = webpack_entrypoint_paths(entrypoint, extension: 'js')
      rescue Gitlab::Webpack::Manifest::AssetMissingError
        # no bundle exists for this path
      end
      route.pop
    end

    javascript_include_tag(*chunks)
  end

  def webpack_entrypoint_paths(source, extension: nil, exclude_duplicates: true)
    return "" unless source.present?

    paths = Gitlab::Webpack::Manifest.entrypoint_paths(source, manifest_filename: bundler_manifest_filename)
    paths.select! { |p| p.ends_with? ".#{extension}" } if extension

    force_host = webpack_public_host
    paths.map! { |p| "#{force_host}#{p}" } if force_host

    if exclude_duplicates
      @used_paths ||= []
      new_paths = paths - @used_paths
      @used_paths += new_paths
      new_paths
    else
      paths
    end
  end

  def webpack_public_host
    # We proxy webpack output in 'test' and 'dev' environment, so we can just use asset_host
    ActionController::Base.asset_host.try(:chomp, '/')
  end

  def rspack_enabled?
    return true if Rails.env.production?

    Gitlab::Utils.to_boolean(ENV['ENABLE_RSPACK'], default: Gitlab.config.webpack.bundler == 'rspack')
  end

  def bundler_manifest_filename
    rspack_enabled? ? Gitlab::Webpack::Manifest::RSPACK_MANIFEST_FILENAME : Gitlab.config.webpack.manifest_filename
  end

  def universal_stylesheet_link_tag(path, **options)
    if vite_enabled?
      options[:extname] = false

      vite_stylesheet_tag(vite_css_entrypoint_name(path), **options)
    elsif email_stylesheets?
      stylesheet_link_tag(path, **options)
    else
      rspack_stylesheet_link_tag(path, **options)
    end
  end

  def universal_path_to_stylesheet(path, **options)
    if vite_enabled?
      ViteRuby.instance.manifest.path_for(vite_css_entrypoint_name(path), **options)
    elsif email_stylesheets?
      ActionController::Base.helpers.stylesheet_path(path, **options)
    else
      ActionController::Base.helpers.asset_path(rspack_stylesheet_paths(path).first)
    end
  end

  private

  # Premailer inlines email stylesheets from the asset pipeline.
  def email_stylesheets?
    respond_to?(:controller) && controller.is_a?(ActionMailer::Base)
  end

  # we must add `styles/` because ViteRuby prepends assets folder to the request if `/` is missing
  # we must use `.css` extension, otherwise Vite will not detect this as a CSS entrypoint
  def vite_css_entrypoint_name(path)
    "styles/#{path}.css"
  end

  def rspack_stylesheet_entrypoint(path)
    "styles/#{path}"
  end

  def rspack_stylesheet_manifest_paths(path)
    Gitlab::Webpack::Manifest
      .entrypoint_paths(rspack_stylesheet_entrypoint(path), manifest_filename: Gitlab::Webpack::Manifest::RSPACK_MANIFEST_FILENAME)
      .select { |p| p.end_with?('.css') }
  end

  def rspack_stylesheet_paths(path)
    rspack_stylesheet_manifest_paths(path).map { |p| "#{webpack_public_host}#{p}" }
  end

  def rspack_stylesheet_link_tag(path, **options)
    link_tags = stylesheet_link_tag(*rspack_stylesheet_paths(path), **options, extname: false)
    return link_tags unless rspack_stylesheet_hot_reload?

    # Hot module replacement swaps a stylesheet only when its entry script is on the page.
    entry_scripts = webpack_entrypoint_paths(rspack_stylesheet_entrypoint(path), extension: 'js')
    link_tags + javascript_include_tag(*entry_scripts)
  end

  def rspack_stylesheet_hot_reload?
    Gitlab.config.webpack.dev_server.enabled
  end
end
