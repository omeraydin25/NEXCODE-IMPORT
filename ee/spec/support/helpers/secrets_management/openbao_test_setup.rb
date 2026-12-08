# frozen_string_literal: true

module SecretsManagement
  class OpenbaoTestSetup
    SERVER_ADDRESS = '127.0.0.1:9800'
    SERVER_ADDRESS_WITH_HTTP = "http://#{SERVER_ADDRESS}".freeze
    SERVER_URI_TO_PING = "#{SERVER_ADDRESS_WITH_HTTP}/v1/sys/health".freeze
    ROOT_TOKEN = 'root'
    # For client specs that exercise paths production never calls, like mounts in the root namespace
    UNRESTRICTED_ROLE = 'unrestricted'

    class << self
      def install_dir
        File.join('tmp', 'tests', 'openbao')
      end

      def bin_path
        File.join(install_dir, 'bin', 'bao')
      end

      def build_openbao_binary
        if File.exist?(bin_path)
          # In CI, this should also be true if the cache has been warmed up
          puts 'OpenBao binary already built. Skip building...'
          true
        else
          puts 'OpenBao binary not yet built. Building...'
          system("make clean build > /dev/null", chdir: install_dir)
        end
      end

      def start_server
        return if server_running?

        puts "Starting up OpenBao server..."

        server_pid = Process.spawn(
          %(#{bin_path} server -dev -dev-root-token-id=#{ROOT_TOKEN} -dev-listen-address="#{SERVER_ADDRESS}"),
          [:out, :err] => "log/test-openbao-server.log"
        )

        at_exit do
          Process.kill("TERM", server_pid)
        end

        wait_for_ready
      end

      # @note The test server outlives a spec run, so a changed GitLab URL would
      #   otherwise fail every login with "invalid issuer".
      def jwt_auth_configured?(issuer)
        jwt_path = SecretsManagerClient::GITLAB_JWT_AUTH_PATH
        command = [bin_path, 'read', "-address=#{SERVER_ADDRESS_WITH_HTTP}", '-field=bound_issuer',
          "auth/#{jwt_path}/config"]

        stored_issuer = IO.popen(command, err: File::NULL, &:read)
        $?.success? && stored_issuer.strip == issuer
      end

      def configure_jwt_auth(jwt_public_key)
        return if jwt_auth_configured?(Gitlab.config.gitlab.url)

        opts = "-address=#{SERVER_ADDRESS_WITH_HTTP}"
        policy_path = SecretsManagement::RakeTask::UpdateSecretsManagerPolicy::POLICY_FILE
        unrestricted_policy_path = File.join(__dir__, 'unrestricted_policy.hcl')

        # Redirect both stdout and stderr to /dev/null for all commands
        # Try to enable JWT auth - fail silently if already enabled
        jwt_path = SecretsManagerClient::GITLAB_JWT_AUTH_PATH
        system(%(#{bin_path} auth enable #{opts} -path=#{jwt_path} jwt >/dev/null 2>&1))

        # Always update the JWT config with the new public key
        system(%(#{bin_path} write #{opts} auth/#{jwt_path}/config \
                bound_issuer="#{Gitlab.config.gitlab.url}" \
                jwt_validation_pubkeys="#{jwt_public_key}" >/dev/null 2>&1))

        # Update role configuration
        roles = { SecretsManagerClient::DEFAULT_JWT_ROLE => 'secrets_manager', UNRESTRICTED_ROLE => UNRESTRICTED_ROLE }
        # Quoting from Openbao docs below:
        # If a role parameter (e.g. bound_claims) requires a map value
        # it can't be set individually using the OpenBao CLI.
        # In these cases the best approach is to write the entire configuration as a single JSON object:
        roles.each do |role, policy|
          system(%(#{bin_path} write #{opts} auth/#{jwt_path}/role/#{role} -<<EOF
            {
              "role_type": "jwt",
              "bound_audiences": "#{SERVER_ADDRESS_WITH_HTTP}",
              "bound_claims": { "secrets_manager_scope": "privileged" },
              "claim_mappings": {
                "correlation_id": "correlation_id",
                "user_id": "user_id",
                "project_id": "project_id",
                "group_id": "group_id",
                "namespace_id": "namespace_id"
              },
              "bound_subject": "gitlab_secrets_manager",
              "user_claim": "user_id",
              "token_policies": "#{policy}"
            }
          EOF >/dev/null 2>&1))
        end

        # Update policy configuration
        system(%(#{bin_path} policy write #{opts} secrets_manager #{policy_path} >/dev/null 2>&1))
        system(%(#{bin_path} policy write #{opts} #{UNRESTRICTED_ROLE} #{unrestricted_policy_path} >/dev/null 2>&1))
      end

      def server_running?
        ping_success?(SERVER_URI_TO_PING)
      rescue Errno::ECONNREFUSED
        false
      end

      private

      def ping_success?(uri)
        uri = URI(uri)
        response = Net::HTTP.get_response(uri)
        response.code.to_i == 200
      end

      def wait_for_ready
        Timeout.timeout(15) do
          loop do
            begin
              break if ping_success?(SERVER_URI_TO_PING)

              raise "OpenBao server responded with #{response.code}."
            rescue Errno::ECONNREFUSED
              puts "Waiting for OpenBao server to start..."
            end
            sleep 2
          end
          puts "OpenBao server started..."
        end
      rescue Timeout::Error
        puts "Check log/test-openbao-server.log for more information."
        puts "You may need to setup the environment variable export BAO_ADDR='http://127.0.0.1:9800'"
        raise "Timed out waiting for OpenBao #{service} to start."
      end
    end
  end
end
