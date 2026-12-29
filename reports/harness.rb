#!/usr/bin/env ruby
# frozen_string_literal: true

# Downloads the pinned external conformance suites, runs the wired
# implementations against them, and writes:
#   - reports/latest.json       machine-readable report (schema 1)
#   - reports/README.md         generated human-readable summary
#   - reports/.cache/run/latest-full.json  full failing-case sets for
#                               the regression gate (git-ignored)
#
# Usage: ruby reports/harness.rb [options]
#   --out PATH       latest.json path (default reports/latest.json)
#   --summary PATH   summary markdown path (default reports/README.md)
#   --cache DIR      suite cache directory (default reports/.cache)
#   --full-out PATH  full failing-case file (default <cache>/run/latest-full.json)
#   --suites LIST    comma-separated suites (default: all wired suites)
#   --no-build       do not run cargo build for the Rust runners
#   --help

require "fileutils"
require "json"
require "optparse"
require "open3"
require "rbconfig"
require "time"

REPORTS_DIR = File.expand_path(__dir__)
REPO_DIR = File.dirname(REPORTS_DIR)

require_relative "lib/cache"
require_relative "lib/xmlts"
require_relative "lib/html5lib"
require_relative "lib/xsd"
require_relative "lib/scoring"
require_relative "lib/summary"

module Reports
  RUNNERS = {
    %w[xmlts moxml-ruby] => { type: :ruby, script: "runners/ruby_xmlts.rb" },
    %w[xmlts moxml-rs] => { type: :cargo, bin: "rust-xmlts" },
    %w[html5lib-tree-construction moxml-ruby] => { type: :ruby, script: "runners/ruby_html5lib.rb" },
    %w[html5lib-tree-construction moxml-rs] => { type: :cargo, bin: "rust-html5lib" },
    %w[xsd moxml-ruby] => { type: :ruby, script: "runners/ruby_xsd.rb" },
    %w[xsd moxml-rs] => { type: :cargo, bin: "rust-xsd" }
  }.freeze

  WIRED_SUITES = %w[xmlts html5lib-tree-construction xsd].freeze

  module_function

  def main(argv)
    options = parse_options(argv)
    config = JSON.parse(File.read(File.join(REPORTS_DIR, "suites.json")))
    selected = options[:suites]

    run_dir = File.join(options[:cache], "run")
    FileUtils.mkdir_p(run_dir)
    cache = Cache.new(config, options[:cache])

    suite_data = {}
    selected.each do |suite_id|
      $stderr.puts "reports: preparing suite #{suite_id}"
      suite_data[suite_id] = build_suite(suite_id, config, cache, run_dir)
    end

    build_rust_runners! unless options[:no_build] || !needs_rust?(selected)

    implementations = {}
    config.fetch("implementations").each_key do |impl_id|
      implementations[impl_id] = {
        "pin" => config["implementations"][impl_id]["pin"],
        "language" => config["implementations"][impl_id]["language"],
        "suites" => {},
        "runtime" => {}
      }
    end
    full = {
      "schema" => 1,
      "implementations" => {}
    }

    selected.each do |suite_id|
      suite = suite_data[suite_id]
      $stderr.puts "reports: running suite #{suite_id}"
      config.fetch("implementations").each_key do |impl_id|
        runner = RUNNERS[[suite_id, impl_id]]
        next unless runner

        out_path = File.join(run_dir, "#{suite_id}-#{impl_id}.json")
        payload = invoke_runner(runner, suite[:runner_manifest], out_path, suite_id, impl_id)
        run_impl = payload.fetch("implementation")
        unless run_impl["name"] == impl_id
          raise "#{suite_id}/#{impl_id}: runner reported implementation #{run_impl["name"].inspect}"
        end

        scored = score_suite(suite_id, suite, payload.fetch("results"))
        entry = implementations.fetch(impl_id)
        entry["version"] ||= run_impl["version"]
        if run_impl["runtime"].is_a?(Hash)
          entry["runtime"].merge!(run_impl["runtime"])
        end
        entry["suites"][suite_id] = scored.reject { |key, _| key == "failing_ids" }

        full.fetch("implementations")[impl_id] ||= { "suites" => {} }
        full["implementations"][impl_id]["suites"][suite_id] = {
          "failing_ids" => scored.fetch("failing_ids")
        }
      end
    end

    implementations.each do |impl_id, entry|
      entry["runtime"]["language"] = config["implementations"][impl_id]["language"]
      entry["pin_match"] = entry["version"] == entry["pin"]
    end

    now = Time.now.utc.iso8601
    latest = {
      "schema" => 1,
      "generated_at" => now,
      "commit" => current_commit,
      "environment" => environment,
      "suites" => suite_data.transform_values { |data| data[:info] },
      "implementations" => implementations,
      "not_wired" => config.fetch("not_wired", [])
    }
    full["generated_at"] = now

    write_json(options[:out], latest)
    File.write(options[:summary], Summary.render(latest))
    write_json(options[:full_out], full)

    $stderr.puts "reports: wrote #{relative(options[:out])}, " \
                 "#{relative(options[:summary])}, #{relative(options[:full_out])}"
    print_summary(latest)
    latest
  end

  def parse_options(argv)
    options = {
      out: File.join(REPORTS_DIR, "latest.json"),
      summary: File.join(REPORTS_DIR, "README.md"),
      cache: File.join(REPORTS_DIR, ".cache"),
      suites: WIRED_SUITES.dup,
      no_build: false
    }
    parser = OptionParser.new do |opts|
      opts.banner = "Usage: ruby reports/harness.rb [options]"
      opts.on("--out PATH", "latest.json path") { |v| options[:out] = File.expand_path(v) }
      opts.on("--summary PATH", "summary markdown path") { |v| options[:summary] = File.expand_path(v) }
      opts.on("--cache DIR", "suite cache directory") { |v| options[:cache] = File.expand_path(v) }
      opts.on("--full-out PATH", "full failing-case output path") do |v|
        options[:full_out] = File.expand_path(v)
      end
      opts.on("--suites LIST", "comma-separated suites") do |v|
        options[:suites] = v.split(",").map(&:strip).reject(&:empty?)
      end
      opts.on("--no-build", "skip cargo build") { options[:no_build] = true }
      opts.on("-h", "--help", "show this help") do
        puts opts
        exit 0
      end
    end
    parser.parse!(argv)
    options[:full_out] ||= File.join(options[:cache], "run", "latest-full.json")
    unknown = options[:suites] - WIRED_SUITES
    raise "unknown suite(s): #{unknown.join(", ")}" unless unknown.empty?

    options
  end

  def needs_rust?(suites)
    RUNNERS.any? do |(suite_id, _impl_id), runner|
      suites.include?(suite_id) && runner[:type] == :cargo
    end
  end

  def build_rust_runners!
    manifest = File.join(REPORTS_DIR, "runners", "Cargo.toml")
    out, err, status = Open3.capture3(
      "cargo", "build", "--release", "--manifest-path", manifest
    )
    unless status.success?
      raise "cargo build failed:\n#{out}\n#{err}"
    end
  end

  def build_suite(suite_id, config, cache, run_dir)
    entry = config.fetch("suites").fetch(suite_id)
    suite_dir = cache.ensure(suite_id)
    case suite_id
    when "xmlts"
      tests = Xmlts.manifest(suite_dir)
      {
        info: xmlts_info(entry, tests),
        runner_manifest: {
          "tests" => tests.map { |t| { "id" => t["id"], "path" => t["path"] } }
        },
        payload: tests
      }
    when "html5lib-tree-construction"
      tests = Html5lib.manifest(suite_dir)
      {
        info: html5lib_info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "xsd"
      manifest = Xsd.manifest(suite_dir, entry.fetch("test_sets"))
      {
        info: xsd_info(entry, manifest),
        runner_manifest: manifest,
        payload: manifest
      }
    else
      raise "no manifest builder for suite #{suite_id}"
    end.tap do |data|
      manifest_path = File.join(run_dir, "#{suite_id}-manifest.json")
      write_json(manifest_path, data[:runner_manifest])
    end
  end

  def invoke_runner(runner, runner_manifest, out_path, suite_id, impl_id)
    manifest_path = File.join(File.dirname(out_path), "#{suite_id}-manifest.json")
    write_json(manifest_path, runner_manifest) unless File.file?(manifest_path)
    case runner[:type]
    when :ruby
      script = File.join(REPORTS_DIR, runner.fetch(:script))
      env = {}
      env["MOXML_PATH"] = ENV["MOXML_PATH"] if ENV["MOXML_PATH"]
      out, err, status = Open3.capture3(env, "ruby", script, manifest_path, out_path)
    when :cargo
      binary = File.join(REPORTS_DIR, "runners", "target", "release", runner.fetch(:bin))
      unless File.executable?(binary)
        raise "rust runner #{runner[:bin]} not built; run without --no-build"
      end
      out, err, status = Open3.capture3(binary, manifest_path, out_path)
    else
      raise "unknown runner type #{runner[:type].inspect}"
    end
    unless status.success?
      raise "#{suite_id}/#{impl_id} runner failed:\n#{out}\n#{err}"
    end
    JSON.parse(File.read(out_path))
  end

  def score_suite(suite_id, suite, results)
    case suite_id
    when "xmlts"
      Scoring.xmlts(suite[:payload], results)
    when "html5lib-tree-construction"
      Scoring.html5lib(suite[:payload], results)
    when "xsd"
      Scoring.xsd(suite[:payload]["groups"], results)
    else
      raise "no scorer for suite #{suite_id}"
    end
  end

  def xmlts_info(entry, tests)
    counts = Hash.new(0)
    tests.each { |test| counts[test["type"]] += 1 }
    order = %w[valid invalid not-wf error]
    categories = order.each_with_object({}) do |type, hash|
      hash[type] = counts[type] if counts.key?(type)
    end
    (counts.keys - order).sort.each { |type| categories[type] = counts[type] }
    missing = tests.reject { |test| test["exists"] }
    {
      "title" => entry["title"],
      "version" => entry["version"],
      "source_url" => entry["url"],
      "sha256" => entry["sha256"],
      "status" => "wired",
      "total" => tests.length,
      "categories" => categories,
      "missing" => missing.length,
      "missing_ids" => missing.map { |test| test["id"] }.sort
    }
  end

  def html5lib_info(entry, tests)
    files = tests.map { |test| test["id"].split("#").first }.uniq
    {
      "title" => entry["title"],
      "version" => entry["version"],
      "source_url" => entry["url"],
      "sha256" => entry["sha256"],
      "status" => "wired",
      "total" => tests.length,
      "files" => files.length,
      "fragment" => tests.count { |test| test["fragment"] },
      "script_on" => tests.count { |test| test["script_on"] },
      "script_off" => tests.count { |test| test["script_off"] }
    }
  end

  def xsd_info(entry, manifest)
    groups = manifest.fetch("groups")
    schema_tests = groups.count { |group| group["schema_test"] }
    instance_tests = groups.sum { |group| group["instances"].length }
    missing_schema = groups.count do |group|
      group["schema_test"] && !group["schema_test"]["exists"]
    end
    missing_instances = groups.sum do |group|
      group["instances"].count { |instance| !instance["exists"] }
    end
    {
      "title" => entry["title"],
      "version" => entry["version"],
      "source_url" => entry["url"],
      "sha256" => entry["sha256"],
      "status" => "wired",
      "test_sets" => manifest.fetch("test_sets"),
      "total" => schema_tests + instance_tests,
      "groups" => groups.length,
      "schema_tests" => schema_tests,
      "instance_tests" => instance_tests,
      "skipped_groups" => manifest.fetch("skipped_groups").length,
      "skipped_group_ids" => manifest.fetch("skipped_groups"),
      "missing_files" => missing_schema + missing_instances
    }
  end

  def environment
    {
      "ruby" => RUBY_VERSION,
      "cargo" => command_version("cargo", "--version"),
      "rustc" => command_version("rustc", "--version"),
      "platform" => RbConfig::CONFIG["host_os"]
    }
  end

  def command_version(*cmd)
    out, _err, status = Open3.capture3(*cmd)
    status.success? ? out.strip : "unavailable"
  rescue StandardError
    "unavailable"
  end

  def current_commit
    env_sha = ENV["GITHUB_SHA"]
    return env_sha if env_sha && !env_sha.empty?

    out, _err, status = Open3.capture3(
      "git", "-C", REPO_DIR, "rev-parse", "--short", "HEAD"
    )
    status.success? ? out.strip : "unknown"
  rescue StandardError
    "unknown"
  end

  def write_json(path, data)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#{JSON.pretty_generate(data)}\n")
  end

  def relative(path)
    path.start_with?("#{REPO_DIR}/") ? path.sub("#{REPO_DIR}/", "") : path
  end

  def print_summary(latest)
    latest.fetch("implementations").each do |impl_id, impl|
      impl.fetch("suites").each do |suite_id, result|
        metrics = result.fetch("metrics")
        puts format(
          "%-28s %-13s %-10s %5d/%-5d %7.2f%%",
          suite_id, impl_id, impl["version"],
          metrics["passed"], metrics["scored"],
          metrics["pass_rate"].to_f * 100
        )
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    Reports.main(ARGV)
  rescue StandardError => e
    warn "reports: #{e.message}"
    warn e.backtrace.first(8).join("\n") if ENV["REPORTS_DEBUG"]
    exit 1
  end
end
