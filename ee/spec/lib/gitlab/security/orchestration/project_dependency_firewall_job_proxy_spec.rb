# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Security::Orchestration::ProjectDependencyFirewallJobProxy, feature_category: :dependency_firewall do
  let_it_be(:namespace) { create(:group) }
  let_it_be_with_refind(:project) { create(:project, group: namespace) }
  let_it_be(:policies_repository) { create(:project, group: namespace) }
  let_it_be(:security_orchestration_policy_configuration) do
    create(
      :security_orchestration_policy_configuration,
      project: project,
      security_policy_management_project: policies_repository
    )
  end

  let(:enabled_policy) { build(:dependency_firewall_policy, enabled: true) }
  let(:disabled_policy) { build(:dependency_firewall_policy, enabled: false) }

  let(:policy_yaml) do
    build(:orchestration_policy_yaml, dependency_firewall_policy: [enabled_policy, disabled_policy])
  end

  before do
    stub_licensed_features(security_orchestration_policies: true)
    allow(::Security::DependencyFirewall::Availability).to receive_messages(access_enabled?: true, enforced_for?: true)
    allow_next_instance_of(Repository, anything, anything, anything) do |repository|
      allow(repository).to receive(:blob_data_at).and_return(policy_yaml)
    end
  end

  describe '#scripts' do
    subject(:scripts) { described_class.new(project).scripts }

    it 'downloads the pinned glab release and starts one job-level proxy before the job' do
      before_script = scripts[:before_script].join("\n")

      expect(before_script).to include("DFW_CLI_VERSION=#{described_class::CLI_VERSION}")
      expect(before_script).to include("DFW_CLI_SHA256_AMD64=#{described_class::CLI_SHA256_AMD64}")
      expect(before_script).to include('https://gitlab.com/gitlab-org/cli/-/releases/v$DFW_CLI_VERSION/downloads/')
      expect(before_script).to include('sha256sum -c') # verify the release checksum before trusting it
      expect(before_script).to include('dependency-firewall job-proxy start')
    end

    it 'passes the project to `start` from CI variables, so the job does not need git' do
      before_script = scripts[:before_script].join("\n")

      expect(before_script).to include('GITLAB_REPO="$CI_SERVER_FQDN/$CI_PROJECT_PATH"')
      expect(before_script).not_to match(/\bgit\b/)
    end

    it 'leaves the job\'s own glab and environment alone' do
      before_script = scripts[:before_script].join("\n")

      expect(before_script).not_to include('export PATH')
      expect(before_script).not_to include('export GLAB_ENABLE_CI_AUTOLOGIN')
    end

    it 'only evals the exports `start` prints, since a syntax error in eval exits the job shell' do
      before_script = scripts[:before_script].join("\n")

      expect(before_script).not_to include('eval "$(')
      expect(before_script).to include('[ "${_dfw_env#export }" != "$_dfw_env" ]')
    end

    it 'bounds every download so a runner without internet access fails open quickly' do
      before_script = scripts[:before_script].join("\n")

      expect(before_script).to include('wget -q -T 20 -t 2', '--max-time 120')
      expect(before_script).to include('Acquire::http::Timeout=20') # the apt install is bounded too
    end

    it 'summarises blocked packages after the job' do
      after_script = scripts[:after_script].join("\n")

      expect(after_script).to include('dependency-firewall ci-summary')
      expect(after_script).to include('/tmp/dfw-glab-${CI_JOB_ID') # after_script does not inherit before_script's shell
    end

    it 'emits POSIX shell that passes shellcheck' do
      shellcheck = 'shellcheck'
      skip 'shellcheck is not installed' unless system(shellcheck, '--version', out: File::NULL, err: File::NULL)

      { before_script: scripts[:before_script], after_script: scripts[:after_script] }.each do |name, parts|
        Tempfile.create(['dfw-job-proxy', '.sh']) do |file|
          file.write(parts.join("\n"))
          file.flush

          # Gate on errors and warnings; info/style notes (e.g. SC2015) differ across shellcheck versions.
          output, status = Gitlab::Popen.popen([shellcheck, '--severity=warning', '--shell=sh', file.path])

          expect(status).to eq(0), "shellcheck reported issues in #{name}:\n#{output}"
        end
      end
    end

    describe 'running the before_script' do
      let(:bin_dir) { Dir.mktmpdir }

      def stub_command(name, body)
        File.write(File.join(bin_dir, name), "#!/bin/sh\n#{body}\n")
        File.chmod(0o755, File.join(bin_dir, name))
      end

      def run_before_script
        script = "#{scripts[:before_script].join("\n")}\necho \"started=${DFW_STARTED:-no}\""

        Gitlab::Popen.popen(['sh', '-c', script], nil, { 'PATH' => "#{bin_dir}:#{ENV['PATH']}", 'CI_JOB_ID' => 'spec' })
      end

      before do
        stub_command('glab', <<~SH)
          case "$*" in *--help*) echo job-proxy ;; *"job-proxy start"*) echo "export DFW_STARTED=yes" ;; esac
        SH
        stub_command('apk', 'exit 0') # keep the package install off the host
      end

      after do
        FileUtils.rm_rf(bin_dir)
      end

      it 'starts the proxy' do
        stub_command('wget', 'echo "GNU Wget 1.24.5"')

        output, status = run_before_script

        expect(status).to eq(0)
        expect(output).to include('started=yes')
      end

      context 'when wget is BusyBox and cannot be replaced' do
        it 'fails open without starting the proxy, since BusyBox wget downloads would fail through it' do
          stub_command('wget', 'echo "BusyBox v1.36.1 multi-call binary."')

          output, status = run_before_script

          expect(status).to eq(0)
          expect(output).to include('started=no', 'BusyBox wget cannot use it')
        end
      end

      context 'with the after_script in a fresh shell, on a runner that keeps processes and /tmp between jobs' do
        let(:job_id) { "spec-#{SecureRandom.hex(4)}" }
        let(:job_dir) { "/tmp/dfw-glab-#{job_id}" }
        let(:calls_log) { File.join(bin_dir, 'calls.log') }
        let(:env) { { 'PATH' => "#{bin_dir}:#{ENV['PATH']}", 'CI_JOB_ID' => job_id, 'CALLS_LOG' => calls_log } }

        def run_script(key)
          Gitlab::Popen.popen(['sh', '-c', scripts[key].join("\n")], nil, env)
        end

        def proxy_pid
          File.read(calls_log)[/^daemon pid=(\d+)$/, 1].to_i
        end

        def alive?(pid)
          Process.kill(0, pid)
          true
        rescue Errno::ESRCH
          false
        end

        before do
          stub_command('wget', 'echo "GNU Wget 1.24.5"')
          # Like glab v1.131.0: `start` detaches a daemon and uses GLAB_DF_JOB_PROXY_STATE_DIR, or a
          # fresh temp dir when unset; `stop` finds the daemon only through that variable.
          stub_command('glab', <<~'SH')
            case "$*" in
              *--help*) echo job-proxy ;;
              *"job-proxy start"*)
                dir="${GLAB_DF_JOB_PROXY_STATE_DIR:-$(mktemp -d)}"
                mkdir -p "$dir"
                sleep 300 >/dev/null 2>&1 &
                echo "$!" >"$dir/pid"
                echo "daemon pid=$!" >>"$CALLS_LOG"
                echo "start state_dir=$dir" >>"$CALLS_LOG"
                echo "export GLAB_DF_JOB_PROXY_STATE_DIR='$dir'"
                ;;
              *ci-summary*) echo ci-summary >>"$CALLS_LOG" ;;
              *"job-proxy stop"*)
                echo "stop state_dir=$GLAB_DF_JOB_PROXY_STATE_DIR" >>"$CALLS_LOG"
                kill "$(cat "$GLAB_DF_JOB_PROXY_STATE_DIR/pid")"
                ;;
            esac
          SH
        end

        after do
          pid = File.exist?(calls_log) ? proxy_pid : 0
          Process.kill('TERM', pid) if pid > 0 && alive?(pid)
          FileUtils.rm_rf(job_dir)
        end

        it 'recovers the state dir the bootstrap pinned, stops the proxy after the summary, then removes it' do
          _, status = run_script(:before_script)
          expect(status).to eq(0)

          pid = proxy_pid
          expect(alive?(pid)).to be(true)

          _, status = run_script(:after_script)
          expect(status).to eq(0)

          expect(File.readlines(calls_log, chomp: true)).to eq([
            "daemon pid=#{pid}",
            "start state_dir=#{job_dir}/proxy",
            'ci-summary',
            "stop state_dir=#{job_dir}/proxy"
          ])
          expect { Timeout.timeout(5) { sleep 0.05 while alive?(pid) } }.not_to raise_error
          expect(File.exist?(job_dir)).to be(false)
        end

        it 'stops nothing when the proxy never started' do
          stub_command('wget', 'echo "BusyBox v1.36.1 multi-call binary."')

          run_script(:before_script)
          _, status = run_script(:after_script)

          expect(status).to eq(0)
          expect(File.readlines(calls_log, chomp: true)).to eq(['ci-summary'])
          expect(File.exist?(job_dir)).to be(false)
        end
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_native_enablement_proxy: false)
      end

      it { is_expected.to be_nil }
    end

    context 'when no dependency firewall policy is enabled' do
      let(:policy_yaml) do
        build(:orchestration_policy_yaml, dependency_firewall_policy: [disabled_policy])
      end

      it { is_expected.to be_nil }
    end

    context 'when the dependency firewall policy does not apply to the project' do
      before do
        allow_next_instance_of(::Security::SecurityOrchestrationPolicies::PolicyScopeChecker) do |checker|
          allow(checker).to receive(:policy_applicable?).and_return(false)
        end
      end

      it { is_expected.to be_nil }
    end

    context 'when the dependency firewall is not enforced for the project' do
      before do
        allow(::Security::DependencyFirewall::Availability).to receive(:enforced_for?).with(project).and_return(false)
      end

      it { is_expected.to be_nil }
    end

    context 'when dependency firewall access is disabled' do
      before do
        allow(::Security::DependencyFirewall::Availability).to receive(:access_enabled?).and_return(false)
      end

      it { is_expected.to be_nil }
    end
  end
end
