# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact-Central/Login.gitlab-ci.yml', :aggregate_failures, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  subject(:template) { Gitlab::Template::GitlabCiYmlTemplate.find('Artifact-Central/Login') }

  let(:login_script) { YAML.safe_load(template.content).dig('.artifact_central_login', 'before_script') }

  describe 'the created pipeline' do
    let_it_be(:project) { create(:project, :small_repo) }

    let(:user) { project.first_owner }
    let(:service) { Ci::CreatePipelineService.new(project, user, ref: project.default_branch) }
    let(:pipeline) { service.execute(:push).payload }
    let(:build) { pipeline.builds.find_by!(name: 'publish') }

    before do
      stub_application_setting(ci_jwt_signing_key: OpenSSL::PKey::RSA.generate(3072).to_s)
      stub_ci_pipeline_yaml_file(<<~YAML)
        include:
          - template: Artifact-Central/Login.gitlab-ci.yml

        publish:
          extends: .artifact_central_login
          script:
            - npm publish
      YAML
    end

    it 'creates the job with the login script and an ID token for the token exchange' do
      expect(build.options).to include(before_script: login_script, script: ['npm publish'])

      build.runner = build_stubbed(:ci_runner)
      id_token = build.variables.to_runner_variables.find { |variable| variable[:key] == 'ARTIFACT_CENTRAL_ID_TOKEN' }
      payload, _header = JWT.decode(id_token[:value], nil, false)

      expect(id_token).to include(public: false, masked: true)
      expect(payload).to include(
        'aud' => "#{Gitlab.config.gitlab.url}/api/v4/token_exchange",
        'target_audience' => 'gitlab-artifact-registry'
      )
      expect(build.id_token_target_audience_not_allowed?).to be(false)
    end
  end

  # Runs the login script with a fake curl as the only command on PATH, which also
  # shows that the script needs no other tool.
  describe 'the login script' do
    let(:id_token) { 'id-token-secret' }
    let(:job_token) { 'job-token-secret' }
    let(:minted_from_id_token) { 'minted-from-id-token' }
    let(:minted_from_job_token) { 'minted-from-job-token' }
    let(:id_token_response) { %(201 {"access_token":"#{minted_from_id_token}","token_type":"Bearer"}) }
    let(:job_token_response) { %(201 {"access_token":"#{minted_from_job_token}","token_type":"Bearer"}) }
    let(:env) { {} }
    let(:preamble) { '' }
    let(:with_curl) { true }

    let(:tmp_dir) { Dir.mktmpdir }
    let(:bin_dir) { File.join(tmp_dir, 'bin').tap { |dir| FileUtils.mkdir_p(dir) } }
    let(:requests_log) { File.join(tmp_dir, 'requests.log') }

    # Answers "<status> <body>" from FAKE_*_RESPONSE, chosen by the credential header on
    # stdin; "fail" is a transport error. FAKE_TLS_FAILURE and FAKE_CACERT_FAILURE are
    # certificate-error exit codes without and with --cacert.
    let(:fake_curl) do
      <<~'SH'
        #!/bin/sh
        config=
        while IFS= read -r line || [ -n "$line" ]; do config="${config}${line};"; done
        { printf 'stdin=%s args=%s argv=' "$config" "$*"; printf '<%s>' "$@"; printf '\n'; } >> "$FAKE_CURL_LOG"
        case " $* " in
          *' --cacert '*) tls_failure=${FAKE_CACERT_FAILURE:-} ;;
          *) tls_failure=${FAKE_TLS_FAILURE:-} ;;
        esac
        if [ -n "$tls_failure" ]; then printf '000'; exit "$tls_failure"; fi
        case $config in
          *'Authorization: Bearer '*) response=$FAKE_ID_TOKEN_RESPONSE ;;
          *'JOB-TOKEN: '*) response=$FAKE_JOB_TOKEN_RESPONSE ;;
          *) response=fail ;;
        esac
        if [ "$response" = fail ]; then printf '000'; exit 7; fi
        printf '%s%s' "${response#* }" "${response%% *}"
      SH
    end

    let(:requests) { File.exist?(requests_log) ? File.readlines(requests_log, chomp: true) : [] }

    before do
      if with_curl
        File.write(File.join(bin_dir, 'curl'), fake_curl)
        File.chmod(0o755, File.join(bin_dir, 'curl'))
      end
    end

    after do
      FileUtils.remove_entry(tmp_dir)
    end

    def run_login(shell)
      program = <<~SH
        set -e
        #{preamble}
        #{login_script.join("\n")}
        _flags_after=$-
        set +x
        printf 'flags=%s\\n' "$_flags_after"
        printf 'token=%s\\n' "${ARTIFACT_CENTRAL_TOKEN:-}"
        for _name in _ac_token _ac_status _ac_reason _ac_expires_in _ac_xtrace _ac_body _ac_response _ac_value _ac_rc; do
          eval "_set=\\${$_name+set}"
          if [ -n "$_set" ]; then printf 'leftover=%s\\n' "$_name"; fi
        done
        for _name in _ac_warn _ac_fail _ac_curl _ac_json_string _ac_exchange _ac_fail_conflict; do
          if command -v "$_name" > /dev/null 2>&1; then printf 'leftover=%s\\n' "$_name"; fi
        done
      SH

      base_env = {
        'PATH' => bin_dir,
        'CI_SERVER_URL' => 'https://gitlab.example.com',
        'CI_JOB_TIMEOUT' => '3600',
        'CI_JOB_TOKEN' => job_token,
        'ARTIFACT_CENTRAL_ID_TOKEN' => id_token,
        'FAKE_CURL_LOG' => requests_log,
        'FAKE_ID_TOKEN_RESPONSE' => id_token_response,
        'FAKE_JOB_TOKEN_RESPONSE' => job_token_response
      }

      Open3.capture3(base_env.merge(env).compact, shell, '-c', program, unsetenv_others: true)
    end

    shells = %w[/bin/sh /bin/dash /bin/bash].select { |shell| File.executable?(shell) }.uniq { |s| File.realpath(s) }

    shells.each do |shell|
      context "with #{shell}" do
        subject(:result) { run_login(shell) }

        let(:stdout) { result[0] }
        let(:stderr) { result[1] }
        let(:status) { result[2] }

        def expect_token_from(source)
          expect(status).to be_success, stderr
          expect(stdout).to include("token=#{public_send(:"minted_from_#{source}")}")
        end

        def expect_job_failure(message)
          expect(status).not_to be_success
          expect(stderr).to include(message)
          expect(stdout).not_to include('token=')
        end

        def expect_job_token_fallback
          expect_token_from(:job_token)
          expect(stderr).to include('WARNING:', 'have no build attribution')
          expect(requests.last).to include('stdin=header = "JOB-TOKEN: job-token-secret"')
        end

        context 'when the exchange accepts the ID token' do
          it 'exports the token from one bounded request and cleans up' do
            expect_token_from(:id_token)
            expect(stderr).to be_empty
            expect(requests.size).to eq(1)
            expect(requests.first).to include(
              'stdin=header = "Authorization: Bearer id-token-secret"',
              '--data-urlencode audience=gitlab-artifact-registry',
              '--data-urlencode expires_in=3600',
              '<--connect-timeout><10>', '<--max-time><30>', '<--retry><3>', '<--retry-connrefused>',
              '<--retry-max-time><60>',
              'https://gitlab.example.com/api/v4/token_exchange'
            )
            expect(requests.first[/args=.*/]).not_to include(id_token, job_token)
            expect(stdout).to match(/^flags=[^x]*$/)
            expect(stdout).not_to include('leftover=')
          end
        end

        context 'when CI_JOB_TIMEOUT is above 12 hours or not set' do
          where(:timeout) { ['86400', nil] }

          with_them do
            let(:env) { { 'CI_JOB_TIMEOUT' => timeout } }

            it 'asks for 12 hours' do
              expect_token_from(:id_token)
              expect(requests.first).to include('expires_in=43200')
            end
          end
        end

        context 'when the runner does not set CI_SERVER_TLS_CA_FILE' do
          where(:value) { [nil, ''] }

          with_them do
            let(:env) { { 'CI_SERVER_TLS_CA_FILE' => value } }

            it "uses curl's default trust store" do
              expect_token_from(:id_token)
              expect(requests.first).not_to include('--cacert')
            end
          end
        end

        context 'when the runner sets CI_SERVER_TLS_CA_FILE' do
          let(:ca_file) { '/builds/my group/project.tmp/CI_SERVER_TLS_CA_FILE' }
          let(:env) { { 'CI_SERVER_TLS_CA_FILE' => ca_file } }

          it 'trusts that CA' do
            expect_token_from(:id_token)
            expect(requests.size).to eq(1)
            expect(requests.first).to include("<--cacert><#{ca_file}>")
          end

          context 'when that CA does not verify the server' do
            where(:exit_code) { %w[60 77] }

            with_them do
              let(:env) { { 'CI_SERVER_TLS_CA_FILE' => ca_file, 'FAKE_CACERT_FAILURE' => exit_code } }

              it "tries again with curl's default trust store" do
                expect_token_from(:id_token)
                expect(requests.size).to eq(2)
                expect(requests.first).to include('--cacert')
                expect(requests.last).not_to include('--cacert')
              end
            end
          end

          context 'when curl fails for another reason' do
            let(:id_token_response) { 'fail' }

            it "falls back without trying curl's default trust store" do
              expect_job_token_fallback
              expect(requests.size).to eq(2)
              expect(requests).to all(include('--cacert'))
            end
          end
        end

        context 'when curl reports a certificate error and the runner sets no CA file' do
          let(:env) { { 'FAKE_TLS_FAILURE' => '60' } }

          it 'fails after sending each credential once' do
            expect_job_failure('CI_JOB_TOKEN exchange failed (HTTP 000)')
            expect(requests.size).to eq(2)
          end
        end

        context 'when the exchange refuses the ID token' do
          let(:id_token_response) { '401 {"message":"401 Unauthorized"}' }

          it 'falls back and names the reason' do
            expect_job_token_fallback
            expect(stderr).to include('ID token exchange failed (HTTP 401: 401 Unauthorized)')
          end

          context 'when ARTIFACT_CENTRAL_REQUIRE_BUILD_ATTRIBUTION is set to another value' do
            where(:value) { %w[TRUE 1 yes] }

            with_them do
              let(:env) { { 'ARTIFACT_CENTRAL_REQUIRE_BUILD_ATTRIBUTION' => value } }

              it 'falls back' do
                expect_job_token_fallback
              end
            end
          end

          context 'when ARTIFACT_CENTRAL_REQUIRE_BUILD_ATTRIBUTION is "true"' do
            let(:env) { { 'ARTIFACT_CENTRAL_REQUIRE_BUILD_ATTRIBUTION' => 'true' } }

            it 'fails without exchanging the job token' do
              expect_job_failure('ARTIFACT_CENTRAL_REQUIRE_BUILD_ATTRIBUTION is "true"')
              expect(requests.size).to eq(1)
            end
          end
        end

        # On a retry, curl writes the body of every attempt and then the final status.
        context 'when curl retried the ID token exchange' do
          context 'and the last attempt succeeded' do
            let(:id_token_response) do
              %(201 {"message":"503 Service Unavailable"}{"access_token":"#{minted_from_id_token}"})
            end

            it 'exports the token' do
              expect_token_from(:id_token)
            end
          end

          context 'and every attempt failed' do
            let(:id_token_response) { '503 {"message":"502 Bad Gateway"}{"message":"503 Service Unavailable"}' }

            it 'falls back and names the reason from the last attempt' do
              expect_job_token_fallback
              expect(stderr).to include('(HTTP 503: 503 Service Unavailable)')
            end
          end

          context 'and the last attempt failed with a different field' do
            let(:id_token_response) do
              '400 {"message":"503 Service Unavailable"}{"error":"audience does not have a valid value"}'
            end

            it 'names the reason from the last attempt' do
              expect_job_token_fallback
              expect(stderr).to include('(HTTP 400: audience does not have a valid value)')
            end
          end
        end

        context 'when the exchange answers with whitespace in its JSON' do
          where(:id_token_response) do
            [
              '201 {"access_token": "minted-from-id-token", "token_type": "Bearer"}',
              %(201 {\n  "access_token" : "minted-from-id-token",\n  "token_type": "Bearer"\n}\n),
              %(201 {\n  "message": "503 Service Unavailable"\n}\n{\n  "access_token":\t"minted-from-id-token"\n}\n)
            ]
          end

          with_them do
            it 'exports the token' do
              expect_token_from(:id_token)
              expect(stderr).to be_empty
            end
          end

          context 'when the exchange refuses the ID token' do
            where(:id_token_response, :reason) do
              %(401 {\n  "message": "401 Unauthorized"\n}\n) | 'HTTP 401: 401 Unauthorized'
              %(400 {"message": "503"}\n{\n  "error" : "audience does not have a valid value"\n}) |
                'HTTP 400: audience does not have a valid value'
            end

            with_them do
              it 'falls back and names the reason from the last attempt' do
                expect_job_token_fallback
                expect(stderr).to include("ID token exchange failed (#{reason})")
              end
            end
          end
        end

        context 'when the exchange cannot be reached with the ID token' do
          let(:id_token_response) { 'fail' }

          it 'falls back and names the reason' do
            expect_job_token_fallback
            expect(stderr).to include('(HTTP 000)')
          end
        end

        context 'when the job has no ID token' do
          let(:env) { { 'ARTIFACT_CENTRAL_ID_TOKEN' => nil } }

          it 'sends only the job token' do
            expect_job_token_fallback
            expect(requests.size).to eq(1)
          end
        end

        context 'when the user belongs to more than one organization' do
          let(:id_token_response) { '409 {"message":"409 Conflict"}' }

          it 'fails with a link to the issue and does not fall back' do
            expect_job_failure('more than one Artifact Central organization')
            expect(stderr).to include('https://gitlab.com/gitlab-org/gitlab/-/work_items/636235')
            expect(requests.size).to eq(1)
          end

          context 'when the conflict comes from the job token' do
            let(:id_token_response) { '401 {"message":"401 Unauthorized"}' }
            let(:job_token_response) { '409 {"message":"409 Conflict"}' }

            it 'fails' do
              expect_job_failure('more than one Artifact Central organization')
            end
          end
        end

        context 'when the exchange refuses both tokens' do
          let(:id_token_response) { '401 {"message":"401 Unauthorized"}' }
          let(:job_token_response) { '400 {"error":"audience does not have a valid value"}' }

          it 'fails' do
            expect_job_failure('CI_JOB_TOKEN exchange failed (HTTP 400: audience does not have a valid value)')
          end
        end

        context 'when the exchange answers 201 without an access token' do
          let(:id_token_response) { '201 {}' }
          let(:job_token_response) { '201 {}' }

          it 'fails' do
            expect_job_failure('HTTP 201 without an access_token')
          end
        end

        context 'when the job image has no curl' do
          let(:with_curl) { false }

          it 'fails' do
            expect_job_failure('needs curl. Use a job image with curl')
          end
        end

        context 'when shell tracing is on' do
          let(:preamble) { 'set -x' }
          let(:id_token_response) { '401 {"message":"401 Unauthorized"}' }

          it 'does not trace the credentials and turns tracing back on' do
            expect_job_token_fallback
            expect(stderr).to include('+ set +x')
            expect(stderr).not_to include(id_token, job_token, minted_from_job_token)
            expect(stdout).to match(/^flags=.*x/)
            expect(stdout).not_to include('leftover=')
          end
        end
      end
    end
  end
end
