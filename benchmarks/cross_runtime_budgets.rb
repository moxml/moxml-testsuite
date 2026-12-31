#!/usr/bin/env ruby
# frozen_string_literal: true

# Cross-runtime performance and memory budget corpus (moxml-testsuite#20,
# moxml-ruby#970). Runs the same generated XML workloads across available
# moxml runtimes (Ruby, Rust, Python, TypeScript/Node) and checks the
# documented ceilings. This is the testsuite-side home of the budget
# contract authored in moxml-ruby's benchmark/cross_runtime_budgets.rb;
# schema `moxml-cross-runtime-budgets/1`.
#
# Usage:
#   ruby benchmarks/cross_runtime_budgets.rb
#   ruby benchmarks/cross_runtime_budgets.rb --check --json --out benchmarks/cross-runtime-budgets-latest.json
#   ruby benchmarks/cross_runtime_budgets.rb --runtimes ruby,rust,python,typescript
#
# Environment overrides:
#   MOXML_RUBY_PATH   moxml-ruby checkout whose lib/ provides the Ruby runtime
#   MOXML_PYTHON      Python interpreter with moxml installed (default python3)
#   MOXML_NODE_BIN    Node executable (default node)
#   MOXML_NODE_DIR    directory containing node_modules/@moxml/moxml
#   MOXML_RS_BENCH    compiled moxml-rs cross_runtime_bench example
#   MOXML_RS_DIR      moxml-rs checkout (built via cargo run --example)
#   MOXML_WASM_PATH   path to a moxml_bg.wasm bundle for size measurement
#   BENCH_FORCE=1     enforce budgets even when the load gate is overloaded
#                     (the report's `publishable` flag stays false)

require "etc"
require "json"
require "open3"
require "optparse"
require "rbconfig"
require "tmpdir"
require "time"

ROOT = __dir__
BUDGETS_PATH = File.join(ROOT, "cross_runtime_budgets.json")
OPERATIONS = %w[parse serialize xpath].freeze
KNOWN_RUNTIMES = %w[ruby python typescript rust].freeze
RUBY_LIB = ENV["MOXML_RUBY_PATH"] ? File.join(File.expand_path(ENV["MOXML_RUBY_PATH"]), "lib") : nil
PYTHON_BIN = ENV.fetch("MOXML_PYTHON", "python3")
NODE_BIN = ENV.fetch("MOXML_NODE_BIN", "node")
NODE_DIR = ENV.fetch("MOXML_NODE_DIR", nil)

module BudgetBench
  module_function

  def monotonic_ns
    Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
  end

  def percentile(samples, pct)
    sorted = samples.sort
    return 0 if sorted.empty?

    sorted[[(sorted.length * pct / 100.0).ceil - 1, 0].max]
  end

  def median(samples)
    percentile(samples, 50)
  end

  def rss_bytes
    out, status = Open3.capture2e("ps", "-o", "rss=", "-p", Process.pid.to_s)
    status.success? ? out.to_i * 1024 : nil
  rescue StandardError
    nil
  end

  def capture(*cmd)
    out, _err, status = Open3.capture3(*cmd)
    status.success? ? out.strip : nil
  rescue StandardError
    nil
  end

  def ensure_moxml_ruby!
    $LOAD_PATH.unshift(RUBY_LIB) if RUBY_LIB && !$LOAD_PATH.include?(RUBY_LIB)
    require "moxml"
    true
  rescue LoadError
    false
  end

  def generate_workload(records)
    out = +"<?xml version=\"1.0\"?>\n<catalog xmlns=\"urn:bench\" xmlns:m=\"urn:meta\">\n"
    records.times do |i|
      out << %(  <record id="r#{i}" m:seq="#{i}"><name>Item #{i}</name>) <<
        %(<value>#{(i * 17) % 1000}</value>) <<
        %(<note>Lorem ipsum dolor sit amet &amp; consectetur</note></record>\n)
    end
    out << "</catalog>\n"
    out
  end

  def workload_paths(dir, budgets)
    budgets.fetch("workloads").transform_values do |cfg|
      path = File.join(dir, "workload-#{cfg.fetch('records')}.xml")
      File.write(path, generate_workload(cfg.fetch("records"))) unless File.exist?(path)
      path
    end
  end

  # ---- runners ---------------------------------------------------------------

  def ruby_samples(operation, path, iterations)
    ctx = Moxml.new(:leptris)
    xml = File.read(path)
    doc = ctx.parse(xml)
    samples = []
    alloc_before = GC.stat(:total_allocated_objects)
    GC.start
    iterations.times do
      start = monotonic_ns
      case operation
      when "parse" then ctx.parse(xml)
      when "serialize" then doc.to_xml
      when "xpath" then doc.xpath("count(//record)").to_s
      end
      samples << (monotonic_ns - start)
    end
    allocs = GC.stat(:total_allocated_objects) - alloc_before
    { "runtime" => "ruby", "op" => operation, "samples_ns" => samples,
      "peak_alloc_bytes" => nil, "allocations" => allocs, "rss_bytes" => rss_bytes }
  end

  def python_runner_available?
    _, status = Open3.capture2e(PYTHON_BIN, "-c", "import moxml")
    status.success?
  rescue StandardError
    false
  end

  PYTHON_RUNNER = <<~PY
    import json, sys, time, tracemalloc
    import moxml
    op, path, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
    xml = open(path, encoding="utf-8").read()
    doc = moxml.parse(xml)
    samples = []
    tracemalloc.start()
    for _ in range(n):
        t0 = time.perf_counter_ns()
        if op == "parse":
            moxml.parse(xml)
        elif op == "serialize":
            doc.to_xml()
        else:
            doc.xpath("count(//record)").number
        samples.append(time.perf_counter_ns() - t0)
    _, peak = tracemalloc.get_traced_memory()
    print(json.dumps({"runtime": "python", "op": op, "samples_ns": samples, "peak_alloc_bytes": peak}))
  PY

  def python_samples(operation, path, iterations)
    out, status = Open3.capture2(PYTHON_BIN, "-c", PYTHON_RUNNER, operation, path, iterations.to_s)
    return nil unless status.success?

    JSON.parse(out)
  rescue StandardError
    nil
  end

  def node_options
    NODE_DIR && Dir.exist?(NODE_DIR) ? { chdir: NODE_DIR } : {}
  end

  def node_runner_available?
    _, status = Open3.capture2e(NODE_BIN, "--input-type=module", "-e",
                                "await import('@moxml/moxml')", **node_options)
    status.success?
  rescue StandardError
    false
  end

  NODE_RUNNER = <<~JS
    const [op, path, nRaw] = process.argv.slice(1);
    const fs = await import("node:fs");
    const { initEngine, initModel, parse } = await import("@moxml/moxml");
    await initEngine();
    await initModel();
    const n = Number(nRaw);
    const xml = fs.readFileSync(path, "utf8");
    const doc = await parse(xml);
    const samples = [];
    for (let i = 0; i < n; i++) {
      const t0 = process.hrtime.bigint();
      if (op === "parse") await parse(xml);
      else if (op === "serialize") doc.toXml();
      else doc.xpathCount("//record");
      samples.push(Number(process.hrtime.bigint() - t0));
    }
    console.log(JSON.stringify({ runtime: "typescript", op, samples_ns: samples, peak_alloc_bytes: null }));
  JS

  def node_samples(operation, path, iterations)
    out, _err, status = Open3.capture3(
      NODE_BIN, "--input-type=module", "-e", NODE_RUNNER,
      operation, path, iterations.to_s, **node_options
    )
    return nil unless status.success?

    JSON.parse(out.lines.reverse.find { |line| line.start_with?("{") } || "{}")
  rescue StandardError
    nil
  end

  def rust_samples(operation, path, iterations)
    bench = ENV.fetch("MOXML_RS_BENCH", nil)
    command =
      if bench && File.executable?(bench)
        [bench]
      elsif ENV["MOXML_RS_DIR"]
        ["cargo", "run", "--quiet", "--release", "--manifest-path",
         File.join(ENV.fetch("MOXML_RS_DIR"), "Cargo.toml"),
         "--example", "cross_runtime_bench", "--"]
      end
    return nil unless command

    out, status = Open3.capture2(*command, operation, path, iterations.to_s)
    return nil unless status.success?

    JSON.parse(out.lines.reverse.find { |line| line.start_with?("{") } || "{}")
  rescue StandardError
    nil
  end

  def startup_ms(cmd, chdir: nil)
    samples = []
    opts = chdir && Dir.exist?(chdir) ? { chdir: chdir } : {}
    3.times do
      start = monotonic_ns
      _, status = Open3.capture2e(*cmd, **opts)
      break unless status.success?

      samples << ((monotonic_ns - start) / 1_000_000.0)
    end
    samples.empty? ? nil : median(samples).round(2)
  end

  def startup_commands(requested, ruby_ok:, python_ok:, node_ok:)
    commands = {}
    if requested.include?("ruby") && ruby_ok
      cmd = [RbConfig.ruby]
      cmd += ["-I#{RUBY_LIB}"] if RUBY_LIB
      commands["ruby"] = cmd + ["-rmoxml", "-e", "exit 0"]
    end
    commands["python"] = [PYTHON_BIN, "-c", "import moxml"] if requested.include?("python") && python_ok
    if requested.include?("typescript") && node_ok
      commands["typescript"] = [NODE_BIN, "--input-type=module", "-e", "await import('@moxml/moxml')"]
    end
    commands["rust"] = [ENV["MOXML_RS_BENCH"], "--version"] if requested.include?("rust") && ENV["MOXML_RS_BENCH"]
    commands
  end

  def wasm_bytes
    candidates = [ENV.fetch("MOXML_WASM_PATH", nil),
                  File.join(ROOT, "..", "moxml-ts", "pkg", "moxml_bg.wasm"),
                  File.join(ROOT, "..", "moxml-rs", "pkg", "moxml_bg.wasm")].compact
    path = candidates.find { |p| File.file?(p) }
    path ? File.size(path) : nil
  end

  def main(argv)
    budgets_path = BUDGETS_PATH
    out_path = nil
    run_only = %w[ruby rust python typescript]
    check = argv.include?("--check")
    as_json = argv.include?("--json")
    OptionParser.new do |opts|
      opts.banner = "Usage: ruby benchmarks/cross_runtime_budgets.rb [options]"
      opts.on("--runtimes LIST", "Comma-separated runtimes (default ruby,rust,python,typescript)") do |v|
        run_only = v.split(",").map(&:strip).reject(&:empty?)
      end
      opts.on("--budgets PATH", "Budget JSON (default benchmarks/cross_runtime_budgets.json)") { |v| budgets_path = v }
      opts.on("--out PATH", "Write JSON report to PATH") { |v| out_path = v }
      opts.on("--check", "Exit non-zero when a budget is violated") { check = true }
      opts.on("--json", "Print JSON report") { as_json = true }
      opts.on("-h", "--help", "Show help") { puts opts; exit 0 }
    end.parse!(argv)
    unknown = run_only - KNOWN_RUNTIMES
    abort "unknown runtime(s): #{unknown.join(', ')}" unless unknown.empty?

    budgets = JSON.parse(File.read(budgets_path))
    ruby_ok = run_only.include?("ruby") && ensure_moxml_ruby!
    python_ok = run_only.include?("python") && python_runner_available?
    node_ok = run_only.include?("typescript") && node_runner_available?

    results = []
    skipped = []
    Dir.mktmpdir("moxml-perf") do |dir|
      paths = workload_paths(dir, budgets)
      budgets.fetch("workloads").each do |size, cfg|
        path = paths.fetch(size)
        iterations = cfg.fetch("iterations")
        OPERATIONS.each do |operation|
          next if operation != "parse" && size != "medium"

          run_only.each do |runtime|
            data =
              case runtime
              when "ruby" then ruby_ok ? ruby_samples(operation, path, iterations) : nil
              when "python" then python_ok ? python_samples(operation, path, iterations) : nil
              when "typescript" then node_ok ? node_samples(operation, path, iterations) : nil
              when "rust" then rust_samples(operation, path, iterations)
              end
            if data.nil?
              skipped << { "runtime" => runtime, "op" => operation, "size" => size,
                           "reason" => "runner or package unavailable" }
              next
            end
            samples = data.fetch("samples_ns")
            med = median(samples)
            results << {
              "runtime" => data.fetch("runtime"),
              "size" => size,
              "input_bytes" => File.size(path),
              "op" => operation,
              "iterations" => samples.length,
              "median_ms" => (med / 1_000_000.0).round(3),
              "p99_ms" => (percentile(samples, 99) / 1_000_000.0).round(3),
              "peak_alloc_bytes" => data["peak_alloc_bytes"],
              "allocations" => data["allocations"],
              "rss_bytes" => data["rss_bytes"],
            }
          end
        end
      end
    end

    startups = {}
    startup_commands(run_only, ruby_ok: ruby_ok, python_ok: python_ok, node_ok: node_ok).each do |runtime, cmd|
      ms = startup_ms(cmd, chdir: runtime == "typescript" ? NODE_DIR : nil)
      startups[runtime] = ms if ms
    end

    wasm = wasm_bytes
    limits = budgets.fetch("budgets")
    load1 = if Process.respond_to?(:getloadavg)
              Process.getloadavg[0].to_f
            elsif File.readable?("/proc/loadavg")
              File.read("/proc/loadavg").split.first.to_f
            else
              `uptime`.scan(/load averages?: ([\d.]+)/).flatten.first.to_f
            end
    cpus = Etc.nprocessors
    overloaded = load1 > cpus * 0.5
    enforce = !overloaded || ENV["BENCH_FORCE"] == "1"
    violations = []
    results.each do |row|
      key = "#{row['op']}_#{row['size']}_median_ms"
      limit = limits[key] || limits["#{row['op']}_median_ms"]
      if limit && row["median_ms"] > limit
        violations << "#{row['runtime']} #{key}=#{row['median_ms']}ms > #{limit}ms"
      end
      if row["peak_alloc_bytes"] && row["peak_alloc_bytes"] > limits.fetch("peak_alloc_bytes")
        violations << "#{row['runtime']} peak_alloc_bytes=#{row['peak_alloc_bytes']} > #{limits['peak_alloc_bytes']}"
      end
    end
    startups.each do |runtime, ms|
      violations << "#{runtime} startup=#{ms}ms > #{limits['startup_median_ms']}ms" if ms > limits["startup_median_ms"]
    end
    if wasm && wasm > limits.fetch("wasm_bytes")
      violations << "wasm_bytes=#{wasm} > #{limits['wasm_bytes']}"
    end
    observed_violations = violations.dup
    violations = [] unless enforce

    report = {
      "schema" => "moxml-cross-runtime-budgets/1",
      "measured_at" => Time.now.utc.iso8601,
      "publishable" => !overloaded,
      "environment" => {
        "platform" => RbConfig::CONFIG["host_os"],
        "machine" => RbConfig::CONFIG["host_cpu"],
        "cpus" => cpus,
        "loadavg_1m" => load1.round(2),
        "ruby" => RUBY_VERSION,
        "python" => capture(PYTHON_BIN, "--version"),
        "node" => capture(NODE_BIN, "--version"),
        "rustc" => capture("rustc", "--version"),
      },
      "budgets" => limits,
      "results" => results,
      "startup_ms" => startups,
      "wasm_bytes" => wasm,
      "load_1m" => load1.round(2),
      "cpu_count" => cpus,
      "load_gate" => (overloaded ? "overloaded: measurements informational (set BENCH_FORCE=1 to enforce)" : "ok"),
      "skipped" => skipped,
      "observed_violations" => observed_violations,
      "violations" => violations,
    }

    File.write(out_path, "#{JSON.pretty_generate(report)}\n") if out_path
    if as_json
      puts JSON.pretty_generate(report)
    else
      puts "| Runtime | Size | Op | Input bytes | median ms | p99 ms | Peak alloc bytes | Allocs |"
      puts "| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |"
      results.each do |r|
        puts format(
          "| %<runtime>s | %<size>s | %<op>s | %<bytes>s | %<median>.3f | %<p99>.3f | %<peak>s | %<allocs>s |",
          runtime: r["runtime"], size: r["size"], op: r["op"], bytes: r["input_bytes"],
          median: r["median_ms"], p99: r["p99_ms"], peak: r["peak_alloc_bytes"] || "—",
          allocs: r["allocations"] || "—"
        )
      end
      puts
      puts "Publishable: #{report['publishable']} (load #{load1.round(2)} on #{cpus} CPUs)"
      puts "Startup (median ms): #{startups.map { |k, v| "#{k}=#{v}" }.join(', ')}" unless startups.empty?
      puts "WASM bytes: #{wasm || 'not found'}"
      unless skipped.empty?
        puts "Skipped: #{skipped.map { |s| "#{s['runtime']}/#{s['op']}/#{s['size']} (#{s['reason']})" }.join('; ')}"
      end
      if enforce
        puts violations.empty? ? "Budgets: PASS" : "Budgets: FAIL — #{violations.join('; ')}"
      else
        puts "Budgets: SKIPPED — load #{load1.round(2)} on #{cpus} CPUs exceeds 50% gate"
      end
    end
    exit(1) if check && !violations.empty?
  end
end

BudgetBench.main(ARGV) if $PROGRAM_NAME == __FILE__
