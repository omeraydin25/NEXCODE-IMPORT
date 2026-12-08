# frozen_string_literal: true

module Gitlab
  module Ci
    module Build
      module Credentials
        module Registry
          # Runner matches credentials on the exact `host:port`, so a portless image path
          # (`gitlab.com/...`) gets no credential from {DependencyProxy} (`gitlab.com:443`).
          class DependencyProxyWithoutPort < DependencyProxy
            def initialize(build)
              super
              @project = build.project
            end

            def url
              Gitlab.config.gitlab.host
            end

            def valid?
              super &&
                default_port? &&
                url != registry_url &&
                Feature.enabled?(:ci_dependency_proxy_credential_without_port, @project)
            end

            private

            def default_port?
              Gitlab.config.gitlab.port.to_i == (Gitlab.config.gitlab.https ? 443 : 80)
            end

            def registry_url
              Gitlab.config.registry.host_port if Gitlab.config.registry.enabled
            end
          end
        end
      end
    end
  end
end
