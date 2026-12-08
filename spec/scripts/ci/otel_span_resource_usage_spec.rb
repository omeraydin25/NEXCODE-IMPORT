# frozen_string_literal: true

require 'fast_spec_helper'
require 'tmpdir'
require_relative '../../../scripts/ci/otel_span_resource_usage'

RSpec.describe OtelSpanResourceUsage, feature_category: :tooling do
  let(:tmp_dir) { Dir.mktmpdir }
  let(:mountpoint) { File.join(tmp_dir, 'cgroup') }
  let(:directory) { File.join(mountpoint, 'job') }
  let(:cgroup_file) { File.join(tmp_dir, 'membership') }
  let(:mountinfo_file) { File.join(tmp_dir, 'mountinfo') }
  let(:prefix) { described_class::PREFIX }
  let(:disk) { instance_double(OtelSpanDiskUsage, snapshot: {}, attributes: {}) }
  let(:network) { instance_double(OtelSpanNetworkUsage, snapshot: {}, attributes: {}) }
  let(:network_enabled) { true }
  let(:collector) do
    described_class.new(cgroup_file: cgroup_file, mountinfo_file: mountinfo_file, disk: disk, network: network,
      network_enabled: network_enabled)
  end

  before do
    FileUtils.mkdir_p(directory)
    File.write(cgroup_file, "0::/job\n")
    File.write(mountinfo_file, "1 2 0:1 / #{mountpoint} rw - cgroup2 cgroup rw\n")
    write_counters(directory, cpu: 100, memory: 200, limit: 1000)
  end

  after do
    FileUtils.rm_rf(tmp_dir)
  end

  def write_counters(path, cpu: 100, memory: 200, limit: 1000, events: 0, io: nil)
    File.write(File.join(path, 'cpu.stat'), "usage_usec #{cpu}\nuser_usec 50\n")
    File.write(File.join(path, 'memory.current'), memory.to_s)
    File.write(File.join(path, 'memory.max'), limit.to_s)
    File.write(File.join(path, 'memory.events'), "high #{events}\nmax #{events}\noom #{events}\noom_kill #{events}\n")
    File.write(File.join(path, 'io.stat'), io) unless io.nil?
  end

  describe '#attributes' do
    context 'when network collection is disabled' do
      let(:network_enabled) { false }

      it 'retains cgroup observations without sampling or attributing network traffic', :aggregate_failures do
        previous = Gitlab::Json.generate(collector.snapshot)
        expect(collector.attributes(previous)).to include("#{prefix}scope" => 'current_cgroup')
        expect(network).not_to have_received(:snapshot)
        expect(network).not_to have_received(:attributes)
      end
    end

    context 'when the caller does not enable network collection' do
      before do
        stub_env('GLCI_OTEL_NETWORK_USAGE', 'true')
      end

      it 'defaults network sampling to off regardless of the environment', :aggregate_failures do
        default_collector = described_class.new(cgroup_file: cgroup_file, mountinfo_file: mountinfo_file,
          disk: disk, network: network)
        expect(default_collector.snapshot).not_to have_key('network')
        expect(network).not_to have_received(:snapshot)
      end
    end

    context 'when only network measurements are available' do
      before do
        File.unlink(cgroup_file)
        allow(network).to receive_messages(snapshot: { 'identity' => [[1, 2], [['eth0', 2, false]]] },
          attributes: { 'gitlab.cicd.network.receive_bytes' => 100 })
      end

      it 'retains network enrichment independently of disk and cgroup data' do
        expect(collector.attributes(Gitlab::Json.generate(collector.snapshot))).to eq(
          'gitlab.cicd.network.receive_bytes' => 100)
      end
    end

    context 'with the real network collector' do
      let(:counters_file) { File.join(tmp_dir, 'net_dev') }
      let(:namespace_file) { File.join(tmp_dir, 'net_ns') }
      let(:network) { OtelSpanNetworkUsage.new(counters_file: counters_file, namespace_file: namespace_file) }
      let(:ethernet) { instance_double(Socket::Ifaddr, name: 'eth0', ifindex: 2, flags: 0x11043) }

      before do
        stub_const('RUBY_PLATFORM', 'x86_64-linux')
        File.write(namespace_file, '')
        allow(Socket).to receive(:getifaddrs).and_return([ethernet])
        write_network_counters(receive: 100, transmit: 200)
      end

      def write_network_counters(receive:, transmit:)
        File.write(counters_file, "header\nheader\neth0: #{receive} 0 0 0 0 0 0 0 #{transmit} 0 0 0 0 0 0 0\n")
      end

      it 'reports byte deltas from a JSON round-tripped start snapshot' do
        previous = Gitlab::Json.generate(collector.snapshot)
        write_network_counters(receive: 150, transmit: 230)

        expect(collector.attributes(previous)).to include(
          "#{prefix}scope" => 'current_cgroup',
          'gitlab.cicd.network.receive_bytes' => 50,
          'gitlab.cicd.network.transmit_bytes' => 30,
          'gitlab.cicd.network.interface.name' => 'eth0'
        )
      end

      it 'keeps disk and cgroup attributes when the network observation is invalid', :aggregate_failures do
        allow(disk).to receive(:attributes).and_return('gitlab.cicd.disk.space_available_end_bytes' => 100)
        previous = Gitlab::Json.generate(collector.snapshot)
        write_network_counters(receive: 50, transmit: 230)

        attributes = collector.attributes(previous)

        expect(attributes).to include("#{prefix}memory_end_bytes" => 200,
          'gitlab.cicd.disk.space_available_end_bytes' => 100)
        expect(attributes.keys.grep(/\Agitlab\.cicd\.network\./)).to be_empty
      end
    end

    it 'combines network attributes without mutating the disk collector result', :aggregate_failures do
      disk_attributes = { 'gitlab.cicd.disk.space_available_end_bytes' => 100 }.freeze
      allow(disk).to receive(:attributes).and_return(disk_attributes)
      allow(network).to receive(:attributes).and_return('gitlab.cicd.network.receive_bytes' => 50)

      expect(collector.attributes(Gitlab::Json.generate(collector.snapshot))).to include(
        'gitlab.cicd.disk.space_available_end_bytes' => 100, 'gitlab.cicd.network.receive_bytes' => 50)
      expect(disk_attributes.keys).to eq(['gitlab.cicd.disk.space_available_end_bytes'])
    end

    it 'collects disk independently when cgroups are unavailable' do
      disk = instance_double(OtelSpanDiskUsage)
      allow(disk).to receive_messages(snapshot: { 'identity' => [1, 'abcd'] },
        attributes: { 'gitlab.cicd.disk.space_available_end_bytes' => 100 })
      collector = described_class.new(cgroup_file: '/missing/cgroup', disk: disk, network: network)

      expect(collector.attributes(Gitlab::Json.dump(collector.snapshot))).to eq(
        'gitlab.cicd.disk.space_available_end_bytes' => 100
      )
    end

    it 'reports numeric CPU deltas, memory boundaries, headroom and pressure event deltas' do
      previous = Gitlab::Json.generate(collector.snapshot)
      write_counters(directory, cpu: 1_500_100, memory: 400, limit: 800, events: 2)

      expect(collector.attributes(previous)).to include(
        "#{prefix}scope" => 'current_cgroup',
        "#{prefix}source" => 'cgroup_v2',
        "#{prefix}cpu_time_seconds" => 1.5,
        "#{prefix}memory_start_bytes" => 200,
        "#{prefix}memory_end_bytes" => 400,
        "#{prefix}memory_limit_start_bytes" => 1000,
        "#{prefix}memory_limit_end_bytes" => 800,
        "#{prefix}memory_headroom_start_bytes" => 800,
        "#{prefix}memory_headroom_end_bytes" => 400,
        "#{prefix}memory_events_high" => 2,
        "#{prefix}memory_events_max" => 2,
        "#{prefix}memory_events_oom" => 2,
        "#{prefix}memory_events_oom_kill" => 2
      )
    end

    it 'uses each ancestor own usage for shared headroom' do
      write_counters(mountpoint, memory: 900, limit: 1000)
      previous = Gitlab::Json.generate(collector.snapshot)
      write_counters(mountpoint, memory: 950, limit: 1000)

      expect(collector.attributes(previous)).to include(
        "#{prefix}memory_headroom_start_bytes" => 800,
        "#{prefix}memory_visible_ancestor_headroom_start_bytes" => 100,
        "#{prefix}memory_visible_ancestor_headroom_end_bytes" => 50
      )
    end

    it 'omits unlimited headroom without replacing it with host available memory' do
      write_counters(directory, limit: 'max')

      attributes = collector.attributes(Gitlab::Json.generate(collector.snapshot))

      expect(attributes).to include("#{prefix}memory_start_bytes" => 200)
      expect(attributes.keys).not_to include("#{prefix}memory_limit_start_bytes",
        "#{prefix}memory_headroom_start_bytes")
    end

    it 'keeps valid measurements when another counter is malformed or absent' do
      previous = Gitlab::Json.generate(collector.snapshot)
      File.write(File.join(directory, 'cpu.stat'), 'usage_usec invalid')
      File.unlink(File.join(directory, 'memory.events'))

      attributes = collector.attributes(previous)

      expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
      expect(attributes.keys).not_to include("#{prefix}cpu_time_seconds", "#{prefix}memory_events_oom")
    end

    it 'omits deltas after counters reset' do
      write_counters(directory, cpu: 100, events: 10)
      previous = Gitlab::Json.generate(collector.snapshot)
      write_counters(directory, cpu: 50, events: 2)

      attributes = collector.attributes(previous)

      expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
      expect(attributes.keys).not_to include("#{prefix}cpu_time_seconds", "#{prefix}memory_events_high")
    end

    it 'clamps headroom at zero when usage exceeds the limit' do
      write_counters(directory, memory: 1200)

      expect(collector.attributes(Gitlab::Json.generate(collector.snapshot))).to include(
        "#{prefix}memory_headroom_start_bytes" => 0
      )
    end

    it 'omits measurements when the process changes cgroup' do
      write_counters(directory, io: "8:0 rbytes=100 wbytes=200\n")
      previous = Gitlab::Json.generate(collector.snapshot)
      File.write(cgroup_file, "0::/\n")

      expect(collector.attributes(previous)).to be_empty
    end

    describe 'cgroup v2 block I/O counters' do
      let(:io_stat) do
        "8:0 rbytes=100 wbytes=200 rios=1 wios=2 dbytes=0 dios=0 cost.usage=5\n8:16 wbytes=50 rbytes=300\n"
      end

      before do
        File.write(File.join(directory, 'io.stat'), io_stat)
      end

      it 'sums read and write byte deltas across devices' do
        previous = Gitlab::Json.generate(collector.snapshot)
        File.write(
          File.join(directory, 'io.stat'),
          "8:16 rbytes=450 wbytes=150 rios=4 wios=5\n8:0 rbytes=350 wbytes=500 dbytes=0\n"
        )

        expect(collector.attributes(previous)).to include(
          "#{prefix}scope" => 'current_cgroup',
          "#{prefix}source" => 'cgroup_v2',
          "#{prefix}io_read_bytes" => 400,
          "#{prefix}io_write_bytes" => 400
        )
      end

      it 'preserves genuine zero deltas when counters do not change' do
        previous = Gitlab::Json.generate(collector.snapshot)

        expect(collector.attributes(previous)).to include(
          "#{prefix}io_read_bytes" => 0,
          "#{prefix}io_write_bytes" => 0
        )
      end

      context 'when io.stat is empty' do
        let(:io_stat) { '' }

        it 'preserves genuine zero deltas when no devices record I/O' do
          previous = Gitlab::Json.generate(collector.snapshot)

          expect(collector.attributes(previous)).to include(
            "#{prefix}io_read_bytes" => 0,
            "#{prefix}io_write_bytes" => 0
          )
        end

        it 'starts newly appearing devices from zero' do
          previous = Gitlab::Json.generate(collector.snapshot)
          File.write(File.join(directory, 'io.stat'), "8:0 rbytes=4096 wbytes=8192 rios=1 wios=2\n")

          expect(collector.attributes(previous)).to include(
            "#{prefix}io_read_bytes" => 4096,
            "#{prefix}io_write_bytes" => 8192
          )
        end
      end

      it 'adds a newly appearing device alongside existing devices' do
        previous = Gitlab::Json.generate(collector.snapshot)
        File.write(
          File.join(directory, 'io.stat'),
          "8:0 rbytes=150 wbytes=250\n8:16 rbytes=300 wbytes=50\n259:0 rbytes=1024 wbytes=2048\n"
        )

        expect(collector.attributes(previous)).to include(
          "#{prefix}io_read_bytes" => 1074,
          "#{prefix}io_write_bytes" => 2098
        )
      end

      it 'treats device-only and policy-only rows as zero without losing other device deltas' do
        File.write(File.join(directory, 'io.stat'), "8:0 \n8:16 cost.usage=0\n8:32 rbytes=100 wbytes=200\n")
        previous = Gitlab::Json.generate(collector.snapshot)
        File.write(File.join(directory, 'io.stat'), "8:0 rbytes=10 wbytes=20\n8:16 \n8:32 rbytes=140 wbytes=250\n")

        expect(collector.attributes(previous)).to include(
          "#{prefix}io_read_bytes" => 50,
          "#{prefix}io_write_bytes" => 70
        )
      end

      it 'omits I/O attributes when a device disappears between snapshots', :aggregate_failures do
        previous = Gitlab::Json.generate(collector.snapshot)
        File.write(File.join(directory, 'io.stat'), "8:0 rbytes=500 wbytes=600\n")

        attributes = collector.attributes(previous)

        expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
        expect(attributes.keys).not_to include("#{prefix}io_read_bytes", "#{prefix}io_write_bytes")
      end

      context 'when a single device counter resets even if the aggregate would increase' do
        where(:end_io_stat) do
          [
            ["8:0 rbytes=50 wbytes=200\n8:16 rbytes=900 wbytes=50\n"],
            ["8:0 rbytes=100 wbytes=150\n8:16 rbytes=300 wbytes=900\n"],
            ["8:0 cost.usage=0\n8:16 rbytes=900 wbytes=900\n"]
          ]
        end

        with_them do
          it 'omits both I/O attributes and keeps other cgroup measurements', :aggregate_failures do
            previous = Gitlab::Json.generate(collector.snapshot)
            File.write(File.join(directory, 'io.stat'), end_io_stat)

            attributes = collector.attributes(previous)

            expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
            expect(attributes.keys).not_to include("#{prefix}io_read_bytes", "#{prefix}io_write_bytes")
          end
        end
      end

      context 'when io.stat is unavailable' do
        it 'omits I/O attributes when missing at both boundaries', :aggregate_failures do
          File.unlink(File.join(directory, 'io.stat'))
          previous = Gitlab::Json.generate(collector.snapshot)

          attributes = collector.attributes(previous)

          expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
          expect(attributes.keys).not_to include("#{prefix}io_read_bytes", "#{prefix}io_write_bytes")
        end

        it 'omits I/O attributes when removed before export', :aggregate_failures do
          previous = Gitlab::Json.generate(collector.snapshot)
          File.unlink(File.join(directory, 'io.stat'))

          attributes = collector.attributes(previous)

          expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
          expect(attributes.keys).not_to include("#{prefix}io_read_bytes", "#{prefix}io_write_bytes")
        end

        it 'omits I/O attributes when unreadable', :aggregate_failures do
          io_path = File.join(directory, 'io.stat')
          allow(File).to receive(:open).and_call_original
          allow(File).to receive(:open).with(io_path).and_raise(Errno::EACCES)

          attributes = collector.attributes(Gitlab::Json.generate(collector.snapshot))

          expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
          expect(attributes.keys).not_to include("#{prefix}io_read_bytes", "#{prefix}io_write_bytes")
        end
      end

      context 'when only io.stat is available' do
        before do
          %w[cpu.stat memory.current memory.max memory.events].each do |filename|
            File.unlink(File.join(directory, filename))
          end
        end

        it 'reports the cgroup scope and I/O deltas' do
          previous = Gitlab::Json.generate(collector.snapshot)
          File.write(File.join(directory, 'io.stat'), "8:0 rbytes=120 wbytes=250\n8:16 rbytes=300 wbytes=50\n")

          expect(collector.attributes(previous)).to eq(
            "#{prefix}scope" => 'current_cgroup',
            "#{prefix}source" => 'cgroup_v2',
            "#{prefix}io_read_bytes" => 20,
            "#{prefix}io_write_bytes" => 50
          )
        end
      end

      context 'when io.stat is malformed' do
        where(:malformed) do
          [
            ["\n"],
            ["sda rbytes=1 wbytes=2\n"],
            ["8: rbytes=1 wbytes=2\n"],
            ["8:0 rbytes=1\n"],
            ["8:0 wbytes=2\n"],
            ["8:0 rbytes=1 rbytes=2 wbytes=3\n"],
            ["8:0 rbytes=1 wbytes=2\n8:0 rbytes=3 wbytes=4\n"],
            ["8:0 rbytes=1 wbytes=2 garbage\n"],
            ["8:0 rbytes=1 wbytes=2 =1\n"],
            ["8:0 rbytes=1 wbytes=2 foo=\n"],
            ["8:0 rbytes=-1 wbytes=2\n"],
            ["8:0 rbytes=abc wbytes=2\n"],
            ["8:0 rbytes=#{1 << 63} wbytes=0\n"]
          ]
        end

        with_them do
          it 'omits I/O attributes and keeps other measurements', :aggregate_failures do
            previous = Gitlab::Json.generate(collector.snapshot)
            File.write(File.join(directory, 'io.stat'), malformed)

            attributes = collector.attributes(previous)

            expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
            expect(attributes.keys).not_to include("#{prefix}io_read_bytes", "#{prefix}io_write_bytes")
          end
        end
      end

      context 'when the summed delta exceeds the OTLP integer range' do
        let(:io_stat) { "8:0 rbytes=0 wbytes=0\n8:16 rbytes=0 wbytes=0\n" }

        where(:end_io_stat) do
          max_int64 = described_class::MAX_INT64
          [
            ["8:0 rbytes=#{max_int64} wbytes=0\n8:16 rbytes=1 wbytes=0\n"],
            ["8:0 rbytes=0 wbytes=#{max_int64}\n8:16 rbytes=0 wbytes=1\n"]
          ]
        end

        with_them do
          it 'omits I/O attributes and keeps other measurements', :aggregate_failures do
            previous = Gitlab::Json.generate(collector.snapshot)
            File.write(File.join(directory, 'io.stat'), end_io_stat)

            attributes = collector.attributes(previous)

            expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
            expect(attributes.keys).not_to include("#{prefix}io_read_bytes", "#{prefix}io_write_bytes")
          end
        end
      end
    end

    context 'with invalid snapshot data' do
      where(:previous) { ['invalid', '[]', '{}', 'x' * (described_class::MAX_BYTES + 1)] }

      with_them do
        it 'returns no measurements' do
          expect(collector.attributes(previous)).to be_empty
        end
      end
    end

    context 'with measurements outside the OTLP integer range' do
      def finite_in_range?(attributes)
        attributes.values.all? do |value|
          case value
          when Integer then value.between?(0, described_class::MAX_INT64)
          when Float then value.finite?
          else true
          end
        end
      end

      it 'omits an out-of-range CPU counter and keeps the other measurements' do
        previous = Gitlab::Json.generate(collector.snapshot)
        File.write(File.join(directory, 'cpu.stat'), "usage_usec #{'9' * 400}\n")

        attributes = collector.attributes(previous)

        expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
        expect(attributes.keys).not_to include("#{prefix}cpu_time_seconds")
        expect(finite_in_range?(attributes)).to be(true)
      end

      where(:overrides) do
        [
          [{ 'memory_bytes' => 1 << 63 }],
          [{ 'memory_limit_bytes' => 1 << 64 }],
          [{ 'cpu_usage_usec' => 1 << 64 }],
          [{ 'events' => { 'high' => 1 << 64 } }],
          [{ 'ancestors' => [{ 'memory_bytes' => 1, 'memory_limit_bytes' => 1 << 64 }] }]
        ]
      end

      with_them do
        it 'omits the affected previous measurement and keeps the current ones' do
          previous = Gitlab::Json.generate(collector.snapshot.merge(overrides))

          attributes = collector.attributes(previous)

          expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
          expect(finite_in_range?(attributes)).to be(true)
        end
      end
    end

    context 'with a previous snapshot whose nested values have unexpected types' do
      where(:overrides) do
        [
          [{ 'events' => [] }],
          [{ 'events' => 'high' }],
          [{ 'ancestors' => 5 }],
          [{ 'ancestors' => ['text', nil, 3] }]
        ]
      end

      with_them do
        it 'ignores the malformed values and keeps the valid measurements' do
          previous = Gitlab::Json.generate(collector.snapshot.merge(overrides))

          expect(collector.attributes(previous)).to include("#{prefix}memory_end_bytes" => 200)
        end
      end

      context 'with malformed previous I/O data' do
        before do
          File.write(File.join(directory, 'io.stat'), "8:0 rbytes=100 wbytes=200\n")
        end

        where(:io_override) do
          [
            [[]],
            ['8:0'],
            [{ '8:0' => 'bad' }],
            [{ '8:0' => [1] }],
            [{ '8:0' => [1, 2, 3] }],
            [{ '8:0' => [1.5, 0] }],
            [{ '8:0' => ['1', 0] }],
            [{ '8:0' => [nil, 0] }],
            [{ '8:0' => [-1, 0] }],
            [{ '8:0' => [1 << 63, 0] }],
            [{ 'sda' => [1, 2] }]
          ]
        end

        with_them do
          it 'omits I/O attributes and keeps the valid measurements', :aggregate_failures do
            previous = Gitlab::Json.generate(collector.snapshot.merge('io' => io_override))

            attributes = collector.attributes(previous)

            expect(attributes).to include("#{prefix}memory_end_bytes" => 200)
            expect(attributes.keys).not_to include("#{prefix}io_read_bytes", "#{prefix}io_write_bytes")
          end
        end
      end
    end

    context 'when all cgroup counters are unavailable' do
      before do
        %w[cpu.stat memory.current memory.max memory.events].each do |filename|
          File.unlink(File.join(directory, filename))
        end
      end

      it 'omits the cgroup scope rather than reporting empty measurements' do
        expect(collector.attributes(Gitlab::Json.generate(collector.snapshot))).to be_empty
      end
    end
  end

  describe '#snapshot' do
    it 'maps a mounted subtree to process membership' do
      File.write(cgroup_file, "0::/parent/job\n")
      File.write(mountinfo_file, "1 2 0:1 /parent #{mountpoint} rw - cgroup2 cgroup rw\n")

      expect(collector.snapshot['memory_bytes']).to eq(200)
    end

    it 'handles a cgroup namespace root without traversing above its mount' do
      File.write(cgroup_file, "0::/\n")
      write_counters(mountpoint)

      expect(collector.snapshot).to include('memory_bytes' => 200, 'ancestors' => [])
    end

    it 'decodes escaped mount paths' do
      spaced_mountpoint = File.join(tmp_dir, 'with space')
      FileUtils.mkdir_p(File.join(spaced_mountpoint, 'job'))
      write_counters(File.join(spaced_mountpoint, 'job'))
      escaped = spaced_mountpoint.gsub(' ') { '\\040' }
      File.write(mountinfo_file, "1 2 0:1 / #{escaped} rw - cgroup2 cgroup rw\n")

      expect(collector.snapshot['memory_bytes']).to eq(200)
    end

    it 'does not select an unrelated mounted subtree' do
      File.write(mountinfo_file, "1 2 0:1 /other #{mountpoint} rw - cgroup2 cgroup rw\n")

      expect(collector.snapshot).to be_empty
    end

    it 'does not misattribute namespace-root membership to an unrelated bind mount' do
      File.write(cgroup_file, "0::/\n")
      write_counters(mountpoint, memory: 400)
      File.write(mountinfo_file, <<~MOUNTS)
        1 2 0:1 /other #{directory} rw - cgroup2 cgroup rw
        2 3 0:1 / #{mountpoint} rw - cgroup2 cgroup rw
      MOUNTS

      expect(collector.snapshot['memory_bytes']).to eq(400)
    end

    it 'accepts a namespace-root subtree only with evidence of process membership' do
      File.write(cgroup_file, "0::/\n")
      File.write(mountinfo_file, "1 2 0:1 /parent #{directory} rw - cgroup2 cgroup rw\n")
      File.write(File.join(directory, 'cgroup.procs'), "#{Process.pid}\n")

      expect(collector.snapshot['memory_bytes']).to eq(200)
    end

    context 'with an empty cgroup.procs file' do
      let(:disk) { instance_double(OtelSpanDiskUsage, snapshot: { 'identity' => [1, 'abcd'] }, attributes: {}) }

      before do
        File.write(cgroup_file, "0::/\n")
        File.write(mountinfo_file, "1 2 0:1 /parent #{directory} rw - cgroup2 cgroup rw\n")
        File.write(File.join(directory, 'cgroup.procs'), '')
      end

      it 'omits the cgroup measurements and keeps the disk snapshot' do
        expect(collector.snapshot).to eq('disk' => { 'identity' => [1, 'abcd'] })
      end
    end

    context 'with an empty counter file' do
      where(:filename, :key, :value) do
        [
          ['cpu.stat', 'cpu_usage_usec', nil],
          ['memory.current', 'memory_bytes', nil],
          ['memory.max', 'memory_limit_bytes', nil],
          ['memory.events', 'events', {}]
        ]
      end

      with_them do
        before do
          File.write(File.join(directory, filename), '')
        end

        it 'records that counter as unavailable instead of failing the snapshot' do
          expect(collector.snapshot).to include(key => value, 'identity' => be_present)
        end
      end
    end

    context 'with an empty io.stat file' do
      before do
        File.write(File.join(directory, 'io.stat'), '')
      end

      it 'records an empty device map as a valid zero-I/O observation' do
        expect(collector.snapshot).to include('io' => {}, 'identity' => be_present)
      end
    end

    context 'with device rows without byte counters' do
      before do
        File.write(File.join(directory, 'io.stat'), "8:0 \n8:16 cost.usage=0\n")
      end

      it 'records both devices with zero byte counters' do
        expect(collector.snapshot).to include('io' => { '8:0' => [0, 0], '8:16' => [0, 0] })
      end
    end

    context 'with block I/O snapshot size limits' do
      let(:io_stat) { "8:0 rbytes=100 wbytes=200\n8:16 rbytes=300 wbytes=50\n" }

      before do
        File.write(File.join(directory, 'io.stat'), io_stat)
      end

      context 'with an io.stat file at the size bound' do
        # Pad with valid extra fields so the raw file is larger than the serialized cgroup JSON snapshot.
        let(:io_stat) { "8:0 rbytes=100 wbytes=200 #{Array.new(100) { |i| "extra#{i}=0" }.join(' ')}\n" }

        where(:size_delta, :measured) { [[0, true], [-1, false]] }

        with_them do
          before do
            stub_const('OtelSpanResourceUsage::MAX_BYTES', io_stat.bytesize + size_delta)
          end

          it 'reads only files within the bound while keeping other cgroup measurements', :aggregate_failures do
            snapshot = collector.snapshot

            expect(snapshot).to include('memory_bytes' => 200)
            expect(snapshot.key?('io')).to be(measured)
          end
        end
      end

      context 'when I/O data pushes the cgroup snapshot past the size bound' do
        it 'drops only I/O data and retains CPU and memory measurements', :aggregate_failures do
          base_size = Gitlab::Json.generate(collector.snapshot.except('io')).bytesize
          stub_const('OtelSpanResourceUsage::MAX_BYTES', base_size + 5)

          snapshot = collector.snapshot

          expect(snapshot).to include('memory_bytes' => 200)
          expect(snapshot).not_to have_key('io')
        end
      end

      context 'when I/O data pushes the combined snapshot with disk enrichment past the size bound' do
        let(:disk_snapshot) do
          {
            'identity' => [1, 'abcdef0123456789'],
            'space_total_bytes' => 10_000_000_000,
            'space_available_bytes' => 5_000_000_000,
            'inodes_available' => 100_000
          }
        end

        let(:disk) { instance_double(OtelSpanDiskUsage, snapshot: disk_snapshot, attributes: {}) }

        it 'drops only I/O data and retains cgroup and disk measurements', :aggregate_failures do
          full_snapshot = collector.snapshot
          base_size = Gitlab::Json.generate(full_snapshot.except('io')).bytesize
          cgroup_with_io_size = Gitlab::Json.generate(full_snapshot.except('disk')).bytesize
          max_bytes = [base_size, cgroup_with_io_size].max + 5
          expect(max_bytes).to be < Gitlab::Json.generate(full_snapshot).bytesize
          stub_const('OtelSpanResourceUsage::MAX_BYTES', max_bytes)

          snapshot = collector.snapshot

          expect(snapshot).to include('memory_bytes' => 200, 'disk' => disk_snapshot)
          expect(snapshot).not_to have_key('io')
        end
      end
    end

    context 'when the disk snapshot times out' do
      let(:disk) { OtelSpanDiskUsage.new(project_dir: tmp_dir) }

      before do
        stub_const('RUBY_PLATFORM', 'x86_64-linux')
        allow(disk).to receive(:filesystem_stat).and_raise(OtelSpanDiskUsage::StatTimeout)
      end

      it 'keeps the cgroup measurements' do
        snapshot = collector.snapshot

        expect(snapshot).to include('memory_bytes' => 200)
        expect(snapshot).not_to have_key('disk')
      end
    end

    it 'does not guess host counters when membership contains parent traversal' do
      File.write(cgroup_file, "0::/../job\n")

      expect(collector.snapshot).to be_empty
    end

    it 'returns no snapshot for cgroup v1' do
      File.write(cgroup_file, "1:memory:/job\n")

      expect(collector.snapshot).to be_empty
    end

    it 'returns no snapshot when proc files are unavailable' do
      File.unlink(cgroup_file)

      expect(collector.snapshot).to be_empty
    end

    context 'with a missing cgroup directory' do
      before do
        File.write(cgroup_file, "0::/missing\n")
      end

      it 'returns no snapshot' do
        expect(collector.snapshot).to be_empty
      end
    end

    context 'with malformed or unrelated mount information' do
      where(:mountinfo) do
        ["malformed\n", "1 2 0:1 / /other rw - ext4 device rw\n",
          "1 2 0:1 - cgroup2 cgroup rw\n", "1 2 0:1 / - cgroup2 cgroup rw\n",
          "1 2 0:1 / /other rw - \n"]
      end

      with_them do
        before do
          File.write(mountinfo_file, mountinfo)
        end

        it 'returns no snapshot' do
          expect(collector.snapshot).to be_empty
        end
      end
    end

    context 'with a counter missing its value' do
      before do
        File.write(File.join(directory, 'cpu.stat'), "usage_usec\nuser_usec 50\n")
      end

      it 'retains independent measurements without guessing the CPU counter' do
        expect(collector.snapshot).to include('cpu_usage_usec' => nil, 'memory_bytes' => 200)
      end
    end

    context 'when an ancestor becomes unreadable' do
      before do
        allow(File).to receive(:stat).and_call_original
        allow(File).to receive(:stat).with(mountpoint).and_raise(Errno::EACCES)
      end

      it 'retains current-cgroup measurements' do
        expect(collector.snapshot).to include('memory_bytes' => 200, 'ancestors' => [])
      end
    end

    context 'when the cgroup disappears after discovery' do
      before do
        allow(File).to receive(:stat).and_call_original
        allow(File).to receive(:stat).with(directory).and_raise(Errno::ENOENT)
      end

      it 'returns no snapshot' do
        expect(collector.snapshot).to be_empty
      end
    end

    context 'when disk enrichment exceeds the snapshot bound' do
      before do
        allow(disk).to receive(:snapshot).and_return('oversized' => 'x' * described_class::MAX_BYTES)
      end

      it 'returns no snapshot' do
        expect(collector.snapshot).to be_empty
      end

      context 'with block I/O counters' do
        before do
          File.write(File.join(directory, 'io.stat'), "8:0 rbytes=100 wbytes=200\n")
        end

        it 'still returns no snapshot after dropping the I/O counters' do
          expect(collector.snapshot).to be_empty
        end
      end
    end

    context 'when cgroup measurements exceed the snapshot bound' do
      before do
        stub_const('OtelSpanResourceUsage::MAX_BYTES', 128)
      end

      it 'returns no snapshot' do
        expect(collector.snapshot).to be_empty
      end
    end
  end
end
