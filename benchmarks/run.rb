#!/usr/bin/env ruby
# frozen_string_literal: true

# Cross-runtime benchmark orchestrator for the moxml SOTA 2027 platform.
#
# Generates deterministic workloads, runs available engines (moxml-ruby,
# Nokogiri, lxml, moxml-rs, quick-xml), checks their answers against the
# workload expectations, and writes:
#   benchmarks/latest.json   machine-readable results (schema moxml-bench/1)
#   benchmarks/RESULTS.md    generated comparison table
#
# Usage: ruby benchmarks/run.rb [--out PATH] [--results-md PATH]
#                               [--force] [--engines LIST] [--reps N]
#                               [--warmup N] [--rounds N]
#
# Honesty gate: when the 1-minute load average exceeds half the CPU count
# the run is marked publishable=false unless --force is given; values are
# still recorded for smoke/debug purposes.

require "etc"
require "json"
require "optparse"
require "open3"
require "rbconfig"
require "time"

require_relative "workload"

module Benchmarks
  module Runner
    ROOT = File.expand_path(__dir__)
    REPO = File.dirname(ROOT)
    RUST_BENCH = File.join(REPO, "reports", "runners", "target", "release", "rust-bench")

    module_function

    def pct(sorted, p)
      return 0.0 if sorted.empty?

      idx = (p * sorted.length).ceil - 1
      clamp = [[idx, 0].max, sorted.length - 1].min
      sorted[clamp]
    end

    def summarize_samples(samples)
      sorted = samples.map(&:to_f).sort
      {
        "p50_us" => pct(sorted, 0.5),
        "p99_us" => pct(sorted, 0.99),
        "n" => sorted.length,
        "samples_us" => sorted
      }
    end

    def engines
      {
        "moxml-ruby" => {
          "family" => "moxml", "kind" => "ruby", "cmd" => ["ruby", File.join(ROOT, "engines", "moxml_ruby.rb")],
          "env" => ENV["MOXML_PATH"] ? { "MOXML_PATH" => ENV["MOXML_PATH"] } : {}
        },
        "nokogiri" => {
          "family" => "baseline", "kind" => "ruby", "cmd" => ["ruby", File.join(ROOT, "engines", "nokogiri.rb")]
        },
        "lxml" => {
          "family" => "baseline", "kind" => "python", "cmd" => ["python3", File.join(ROOT, "engines", "lxml_bench.py")]
        },
        "moxml-rs" => {
          "family" => "moxml", "kind" => "rust", "cmd" => [RUST_BENCH, "--engine", "moxml"]
        },
        "quick-xml" => {
          "family" => "baseline", "kind" => "rust", "cmd" => [RUST_BENCH, "--engine", "quick-xml"]
        }
      }
    end

    def probe(engine_id, cfg, workload_path)
      out, err, status = Open3.capture3(cfg.fetch("env", {}), *cfg.fetch("cmd"),
                                       "--workload", workload_path, "--mode", "memory")
      return nil if status.success?

      "unavailable: #{err.lines.first.to_s.strip} #{out.lines.first.to_s.strip}".strip
    rescue Errno::ENOENT => e
      "unavailable: #{e.message}"
    end

    def run_engine(engine_id, cfg, workloads, reps, warmup)
      first = workloads.fetch("small")
      pre = probe(engine_id, cfg, first.fetch("path"))
      return { "id" => engine_id, "not_measured" => pre } if pre

      results = {}
      checks = {}
      unsupported = {}
      memory = nil
      metadata = nil
      workloads.each do |name, wl|
        ops = %w[parse serialize xpath walk]
        cmd = cfg.fetch("cmd") + ["--workload", wl.fetch("path"), "--mode", "bench",
                                  "--ops", ops.join(","), "--reps", reps.to_s,
                                  "--warmup", warmup.to_s]
        out, err, status = Open3.capture3(cfg.fetch("env", {}), *cmd)
        unless status.success?
          return { "id" => engine_id, "not_measured" => "bench run failed: #{err.lines.first.to_s.strip}" }
        end
        payload = JSON.parse(out)
        metadata ||= {
          "language" => payload["language"],
          "runtime" => payload["runtime"],
          "library" => payload["library"]
        }
        payload.fetch("samples").each do |op, samples|
          samples = samples["samples_us"] if samples.is_a?(Hash)
          results[name] ||= {}
          results[name][op] = summarize_samples(samples)
        end
        checks[name] = payload.fetch("checks", {})
        (payload["unsupported"] || {}).each { |op, reason| unsupported[op] = reason }
        verify_checks!(engine_id, name, wl, checks[name])
      end
      mem = run_memory(engine_id, cfg, workloads.fetch("large"))
      memory = mem if mem
      metadata ||= { "language" => cfg["kind"], "runtime" => {}, "library" => {} }
      {
        "id" => engine_id,
        "family" => cfg.fetch("family"),
        "language" => metadata["language"],
        "runtime" => metadata["runtime"],
        "library" => metadata["library"],
        "clock" => "cpu",
        "results" => results,
        "memory" => memory,
        "checks" => checks,
        "unsupported" => unsupported
      }
    end

    def run_memory(engine_id, cfg, wl)
      cmd = cfg.fetch("cmd") + ["--workload", wl.fetch("path"), "--mode", "memory"]
      out, _err, status = Open3.capture3(cfg.fetch("env", {}), *cmd)
      return nil unless status.success?

      JSON.parse(out).fetch("memory", nil)
    rescue JSON::ParserError
      nil
    end

    def verify_checks!(engine_id, name, wl, checks)
      return if checks.empty?

      expected_elements = wl.fetch("expected_elements")
      expected_hits = wl.fetch("expected_xpath_matches")
      if checks["elements"] && checks["elements"] != expected_elements
        raise "#{engine_id}/#{name}: element check #{checks["elements"]} != #{expected_elements}"
      end
      if checks["walk_elements"] && checks["walk_elements"] != expected_elements
        raise "#{engine_id}/#{name}: walk check #{checks["walk_elements"]} != #{expected_elements}"
      end
      return unless checks["xpath_matches"] && checks["xpath_matches"] != expected_hits

      raise "#{engine_id}/#{name}: xpath check #{checks["xpath_matches"]} != #{expected_hits}"
    end

    def environment(loadavg, ncpu)
      {
        "platform" => RbConfig::CONFIG["host_os"],
        "machine" => RbConfig::CONFIG["host_cpu"],
        "cpus" => ncpu,
        "loadavg_1m" => loadavg,
        "ruby" => RUBY_VERSION,
        "python" => capture("python3", "--version"),
        "rustc" => capture("rustc", "--version"),
        "node" => capture("node", "--version"),
        "cpu_model" => capture("sysctl", "-n", "machdep.cpu.brand_string")
      }
    end

    def capture(*cmd)
      out, _err, status = Open3.capture3(*cmd)
      status.success? ? out.strip : nil
    rescue Errno::ENOENT
      nil
    end

    def render_md(result)
      lines = []
      lines << "# Cross-runtime benchmarks"
      lines << ""
      lines << "<!-- Generated by benchmarks/run.rb from benchmarks/latest.json; do not edit by hand. -->"
      lines << ""
      lines << "Generated at `#{result["generated_at"]}`; publishable: `#{result["publishable"]}`; " \
               "loadavg: #{result.dig("environment", "loadavg_1m")}."
      lines << ""
      lines << "Values are microseconds per operation (p50, CPU clock). " \
               "See [`README.md`](README.md) for methodology and caveats."
      lines << ""
      lines << "| Engine | Workload | Op | p50 µs | p99 µs | n |"
      lines << "| --- | --- | --- | ---: | ---: | ---: |"
      result.fetch("engines").each do |engine|
        next if engine["not_measured"]

        engine.fetch("results").each do |wl, ops|
          ops.each do |op, st|
            lines << "| #{engine["id"]} | #{wl} | #{op} | #{format("%.1f", st["p50_us"])} | " \
                     "#{format("%.1f", st["p99_us"])} | #{st["n"]} |"
          end
        end
      end
      lines << ""
      skipped = result.fetch("engines").select { |e| e["not_measured"] }
      unless skipped.empty?
        lines << "Not measured: " + skipped.map { |e| "#{e["id"]} (#{e["not_measured"]})" }.join("; ")
        lines << ""
      end
      "#{lines.join("\n")}\n"
    end

    def main(argv)
      options = {
        out: File.join(ROOT, "latest.json"),
        results_md: File.join(ROOT, "RESULTS.md"),
        reps: 5,
        warmup: 1,
        force: false
      }
      OptionParser.new do |o|
        o.on("--out PATH") { |v| options[:out] = v }
        o.on("--results-md PATH") { |v| options[:results_md] = v }
        o.on("--engines LIST") { |v| options[:engines] = v.split(",") }
        o.on("--reps N", Integer) { |v| options[:reps] = v }
        o.on("--warmup N", Integer) { |v| options[:warmup] = v }
        o.on("--force") { options[:force] = true }
      end.parse!(argv)
      ncpu = Etc.nprocessors
      loadavg = File.read("/proc/loadavg").split.first.to_f rescue `uptime`.scan(/load averages?: ([\d.]+)/).flatten.first.to_f
      publishable = loadavg <= ncpu * 0.5
      unless publishable || options[:force]
        abort "benchmarks: load average #{loadavg} exceeds half of #{ncpu} CPUs; " \
              "re-run later or pass --force for a non-publishable smoke run"
      end
      workloads = Workload.ensure(File.join(ROOT, ".cache", "workloads"))
      selected = options[:engines] || engines.keys
      rows = selected.map do |engine_id|
        cfg = engines.fetch(engine_id)
        $stderr.puts "benchmarks: running #{engine_id}"
        begin
          run_engine(engine_id, cfg, workloads, options[:reps], options[:warmup])
        rescue StandardError => e
          { "id" => engine_id, "not_measured" => "error: #{e.message}" }
        end
      end
      result = {
        "schema" => "moxml-bench/1",
        "generated_at" => Time.now.utc.iso8601,
        "publishable" => publishable,
        "environment" => environment(loadavg, ncpu),
        "workloads" => workloads.transform_values { |w| w.reject { |k, _| k == "path" } },
        "operations" => {
          "parse" => "parse the workload XML into the engine document model",
          "serialize" => "serialize the parsed document back to XML",
          "xpath" => "evaluate //field[@unit=\"u2\"] and count nodes",
          "walk" => "traverse every element in document order and count elements"
        },
        "engines" => rows
      }
      File.write(options[:out], "#{JSON.pretty_generate(result)}\n")
      File.write(options[:results_md], render_md(result))
      puts "wrote #{options[:out]} and #{options[:results_md]} " \
           "(publishable=#{publishable}, loadavg=#{loadavg})"
    end
  end
end

Benchmarks::Runner.main(ARGV) if $PROGRAM_NAME == __FILE__
