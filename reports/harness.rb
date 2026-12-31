#!/usr/bin/env ruby
# frozen_string_literal: true

# Downloads the pinned external conformance suites, runs the wired
# implementations against them, and writes:
#   - reports/latest.json       machine-readable report (schema 1)
#   - reports/README.md         generated human-readable summary
#   - reports/.cache/run/latest-full.json  full failing-case sets for
#                               the regression gate (git-ignored)
#   - reports/history.json      dated snapshots (unless --no-history)
#
# Usage: ruby reports/harness.rb [options]
#   --out PATH       latest.json path (default reports/latest.json)
#   --summary PATH   summary markdown path (default reports/README.md)
#   --cache DIR      suite cache directory (default reports/.cache)
#   --full-out PATH  full failing-case file (default <cache>/run/latest-full.json)
#   --history PATH   history.json path (default reports/history.json)
#   --no-history     do not record a history snapshot
#   --thresholds PATH  thresholds.json embedded in the report
#                      (default reports/thresholds.json)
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
require_relative "lib/dtd"
require_relative "lib/html5lib"
require_relative "lib/html_encoding"
require_relative "lib/html_serializer"
require_relative "lib/html_tokenizer"
require_relative "lib/wpt_html_parsing"
require_relative "lib/xsd"
require_relative "lib/schematron"
require_relative "lib/qt3"
require_relative "lib/xslt"
require_relative "lib/toml"
require_relative "lib/yaml"
require_relative "lib/json_tests"
require_relative "lib/c14n"
require_relative "lib/relaxng"
require_relative "lib/scoring"
require_relative "lib/summary"
require_relative "lib/history"

module Reports
  # Raised when a runner script reports that its optional runtime
  # engine is not installed (exit status 3): the suite degrades to a
  # skipped entry with the runner's reason.
  class RunnerUnavailable < StandardError; end

  RUNNERS = {
    %w[xmlts moxml-ruby] => { type: :ruby, script: "runners/ruby_xmlts.rb" },
    %w[dtd-validation moxml-ruby] => { type: :ruby, script: "runners/ruby_dtd.rb" },
    %w[xmlts moxml-rs] => { type: :cargo, bin: "rust-xmlts" },
    %w[html5lib-tree-construction moxml-ruby] => { type: :ruby, script: "runners/ruby_html5lib.rb" },
    %w[html5lib-tree-construction moxml-rs] => { type: :cargo, bin: "rust-html5lib" },
    %w[wpt-html-parsing moxml-ruby] => { type: :ruby, script: "runners/ruby_html5lib.rb" },
    %w[wpt-html-parsing moxml-rs] => { type: :cargo, bin: "rust-html5lib" },
    %w[html5lib-encoding moxml-ruby] => { type: :ruby, script: "runners/ruby_html_encoding.rb" },
    %w[html5lib-encoding moxml-rs] => { type: :cargo, bin: "rust-html-encoding" },
    %w[html5lib-serializer moxml-ruby] => { type: :ruby, script: "runners/ruby_html_serializer.rb" },
    %w[html5lib-serializer moxml-rs] => { type: :cargo, bin: "rust-html-serializer" },
    %w[html5lib-tokenizer moxml-ruby] => { type: :ruby, script: "runners/ruby_html_tokenizer.rb" },
    %w[html5lib-tokenizer moxml-rs] => { type: :cargo, bin: "rust-tokenizer" },
    %w[xsd moxml-ruby] => { type: :ruby, script: "runners/ruby_xsd.rb" },
    %w[xsd moxml-rs] => { type: :cargo, bin: "rust-xsd" },
    %w[xsd-1.1 moxml-ruby] => { type: :ruby, script: "runners/ruby_xsd.rb" },
    %w[schematron moxml-ruby] => { type: :ruby, script: "runners/ruby_schematron.rb" },
    %w[xpath-qt3 moxml-ruby] => { type: :ruby, script: "runners/ruby_qt3.rb" },
    %w[xslt moxml-ruby] => { type: :ruby, script: "runners/ruby_xslt.rb" },
    %w[toml moxml-ruby] => { type: :ruby, script: "runners/ruby_toml.rb" },
    %w[toml moxml-rs] => { type: :cargo, bin: "rust-toml" },
    %w[yaml moxml-ruby] => { type: :ruby, script: "runners/ruby_yaml.rb" },
    %w[yaml moxml-rs] => { type: :cargo, bin: "rust-yaml" },
    %w[json moxml-ruby] => { type: :ruby, script: "runners/ruby_json.rb" },
    %w[json moxml-rs] => { type: :cargo, bin: "rust-json" },
    %w[json-jcs moxml-ruby] => { type: :ruby, script: "runners/ruby_json_jcs.rb" },
    %w[json-jcs moxml-rs] => { type: :cargo, bin: "rust-json-jcs" },
    %w[c14n moxml-ruby] => { type: :ruby, script: "runners/ruby_c14n.rb" },
    %w[c14n moxml-rs] => { type: :cargo, bin: "rust-c14n" },
    %w[relaxng moxml-ruby] => { type: :ruby, script: "runners/ruby_relaxng.rb" },
    %w[relaxng moxml-rs] => { type: :cargo, bin: "rust-relaxng" }
  }.freeze

  WIRED_SUITES = %w[
    xmlts html5lib-tree-construction wpt-html-parsing xsd toml yaml json json-jcs
    c14n relaxng dtd-validation
  ].freeze

  # Suites wired and measured on demand while the default report pins
  # the released runtimes that do not yet expose the required face
  # (native Schematron lands in the next moxml-ruby release; XSD 1.1
  # with schema_version lands with the same release). Once the pins
  # advance they can move into WIRED_SUITES with committed baseline and
  # thresholds entries.
  OPTIONAL_SUITES = %w[xsd-1.1 schematron xpath-qt3 xslt html5lib-encoding html5lib-serializer html5lib-tokenizer].freeze
  SELECTABLE_SUITES = (WIRED_SUITES + OPTIONAL_SUITES).freeze

  module_function

  def main(argv)
    options = parse_options(argv)
    config = JSON.parse(File.read(File.join(REPORTS_DIR, "suites.json")))
    thresholds = load_thresholds(options[:thresholds])
    selected = options[:suites]

    run_dir = File.join(options[:cache], "run")
    FileUtils.mkdir_p(run_dir)
    cache = Cache.new(config, options[:cache])
    pin_prelude = write_pin_prelude(config, run_dir)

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
      if suite[:skipped]
        $stderr.puts "reports: skipping suite #{suite_id}: #{suite[:reason]}"
        next
      end

      $stderr.puts "reports: running suite #{suite_id}"
      suite_results = {}
      run_impls = {}
      skip_reason = nil
      config.fetch("implementations").each_key do |impl_id|
        runner = RUNNERS[[suite_id, impl_id]]
        next unless runner

        out_path = File.join(run_dir, "#{suite_id}-#{impl_id}.json")
        begin
          payload = invoke_runner(runner, suite[:runner_manifest], out_path,
                                  suite_id, impl_id, pin_prelude)
        rescue RunnerUnavailable => e
          skip_reason = e.message
          break
        end
        run_impl = payload.fetch("implementation")
        unless run_impl["name"] == impl_id
          raise "#{suite_id}/#{impl_id}: runner reported implementation #{run_impl["name"].inspect}"
        end

        scored = score_suite(suite_id, suite, payload.fetch("results"))
        suite_results[impl_id] = scored
        run_impls[impl_id] = run_impl
      end

      if skip_reason
        suite[:info]["status"] = "skipped"
        suite[:info]["reason"] = skip_reason
        full["implementations"].each_value do |entry|
          entry["suites"].delete(suite_id)
        end
        next
      end

      suite_results.each do |impl_id, scored|
        run_impl = run_impls[impl_id]
        entry = implementations.fetch(impl_id)
        entry["version"] ||= run_impl["version"]
        if run_impl["runtime"].is_a?(Hash)
          deep_merge!(entry["runtime"], run_impl["runtime"])
        end
        entry["suites"][suite_id] = scored.reject { |key, _| key == "failing_ids" }

        full.fetch("implementations")[impl_id] ||= { "suites" => {} }
        full["implementations"][impl_id]["suites"][suite_id] = {
          "failing_ids" => scored.fetch("failing_ids")
        }
      end
    end

    implementations.each do |impl_id, entry|
      impl_config = config["implementations"][impl_id]
      entry["runtime"]["language"] = impl_config["language"]
      entry["pin_match"] = entry["version"] == entry["pin"]
      if impl_config["engines"]
        entry["engine_pins"] = impl_config["engines"]
        entry["engine_pin_match"] = engine_pin_match(impl_config["engines"],
                                                     entry["runtime"])
      end
      entry["crate_pins"] = impl_config["crates"] if impl_config["crates"]
    end

    now = Time.now.utc.iso8601
    latest = {
      "schema" => 1,
      "generated_at" => now,
      "commit" => current_commit,
      "environment" => environment,
      "suites" => suite_data.transform_values { |data| data[:info] },
      "implementations" => implementations,
      "thresholds" => thresholds ? thresholds["suites"] : {},
      "not_wired" => config.fetch("not_wired", [])
    }
    full["generated_at"] = now

    write_json(options[:out], latest)
    File.write(options[:summary], Summary.render(latest))
    write_json(options[:full_out], full)
    record_history(options, latest)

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
      history: File.join(REPORTS_DIR, "history.json"),
      thresholds: File.join(REPORTS_DIR, "thresholds.json"),
      suites: WIRED_SUITES.dup,
      record_history: true,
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
      opts.on("--history PATH", "history.json path") do |v|
        options[:history] = File.expand_path(v)
      end
      opts.on("--no-history", "do not record a history snapshot") do
        options[:record_history] = false
      end
      opts.on("--thresholds PATH", "thresholds.json path") do |v|
        options[:thresholds] = File.expand_path(v)
      end
      opts.on("--suites LIST", "comma-separated suites (default: all wired)") do |v|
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
    unknown = options[:suites] - SELECTABLE_SUITES
    raise "unknown suite(s): #{unknown.join(", ")}" unless unknown.empty?

    # Partial runs (--suites) do not record a history snapshot: a
    # snapshot must cover every wired suite to be comparable.
    options[:record_history] = false if options[:suites] != WIRED_SUITES
    options
  end

  def load_thresholds(path)
    return nil if path.nil? || !File.file?(path)

    JSON.parse(File.read(path))
  end

  def record_history(options, latest)
    return unless options[:record_history]

    history, appended = History.record(options[:history], latest)
    if appended
      write_json(options[:history], history)
      $stderr.puts "reports: recorded snapshot in #{relative(options[:history])}"
    else
      $stderr.puts "reports: history unchanged (#{relative(options[:history])})"
    end
  end

  # Activates the pinned Ruby engine gems from suites.json before any
  # runner loads them, so local runs measure the same versions as CI.
  def write_pin_prelude(config, run_dir)
    path = File.join(run_dir, "pins.rb")
    lines = [
      "# frozen_string_literal: true",
      "",
      "# Generated from reports/suites.json by reports/harness.rb:",
      "# activate the pinned Ruby gems before the runner loads them.",
      "pins = {"
    ]
    config.fetch("implementations").each do |_impl_id, impl|
      next unless impl["language"] == "ruby"

      lines << "  #{impl["package"].inspect} => #{impl["pin"].inspect},"
      impl.fetch("engines", {}).each do |name, version|
        lines << "  #{name.inspect} => #{version.inspect},"
      end
    end
    lines << "}"
    lines << "pins.each do |name, version|"
    lines << "  begin"
    lines << "    gem name, \"= \#{version}\""
    lines << "  rescue Gem::LoadError"
    lines << "    # pinned gem not installed: the runner reports what it loads"
    lines << "  end"
    lines << "end"
    File.write(path, "#{lines.join("\n")}\n")
    path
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
    when "dtd-validation"
      tests = Dtd.manifest(suite_dir)
      {
        info: Dtd.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "html5lib-tree-construction"
      tests = Html5lib.manifest(suite_dir)
      {
        info: html5lib_info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "wpt-html-parsing"
      tests = WptHtmlParsing.manifest(suite_dir)
      {
        info: WptHtmlParsing.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "html5lib-encoding"
      tests = HtmlEncoding.manifest(suite_dir)
      {
        info: HtmlEncoding.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "html5lib-serializer"
      tests = HtmlSerializer.manifest(suite_dir)
      {
        info: HtmlSerializer.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "html5lib-tokenizer"
      tests = HtmlTokenizer.manifest(suite_dir)
      {
        info: HtmlTokenizer.info(entry, tests),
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
    when "xsd-1.1"
      manifest = Xsd.manifest(suite_dir, entry.fetch("test_sets"), version: "1.1")
      {
        info: xsd_info(entry, manifest),
        runner_manifest: manifest,
        payload: manifest
      }
    when "schematron"
      tests = Schematron.manifest(suite_dir)
      {
        info: Schematron.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "xpath-qt3"
      tests = Qt3.manifest(suite_dir)
      {
        info: Qt3.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "xslt"
      tests = Xslt.manifest(suite_dir)
      {
        info: Xslt.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "toml"
      tests = Toml.manifest(suite_dir, entry)
      {
        info: Toml.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "yaml"
      tests = Yaml.manifest(suite_dir)
      {
        info: Yaml.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "json"
      tests = JsonTests.manifest(suite_dir)
      {
        info: JsonTests.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "json-jcs"
      tests = JsonJcs.manifest(suite_dir)
      {
        info: JsonJcs.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "c14n"
      tests = C14n.manifest(suite_dir)
      {
        info: C14n.info(entry, tests),
        runner_manifest: { "tests" => tests },
        payload: tests
      }
    when "relaxng"
      groups = Relaxng.manifest(suite_dir)
      {
        info: Relaxng.info(entry, groups),
        runner_manifest: { "groups" => groups },
        payload: groups
      }
    else
      raise "no manifest builder for suite #{suite_id}"
    end.tap do |data|
      manifest_path = File.join(run_dir, "#{suite_id}-manifest.json")
      write_json(manifest_path, data[:runner_manifest])
    end
  rescue Cache::UnavailableError => e
    {
      skipped: true,
      reason: e.message,
      info: skipped_info(entry, e.message)
    }
  end

  def skipped_info(entry, reason)
    info = {
      "title" => entry["title"],
      "version" => entry["version"],
      "source_url" => entry["url"],
      "sha256" => entry["sha256"] || entry["content_sha256"],
      "status" => "skipped",
      "reason" => reason,
      "total" => 0
    }
    info["commit"] = entry["commit"] if entry["commit"]
    info["role"] = entry["role"] if entry["role"]
    info["note"] = entry["note"] if entry["note"]
    info
  end

  def invoke_runner(runner, runner_manifest, out_path, suite_id, impl_id, pin_prelude)
    manifest_path = File.join(File.dirname(out_path), "#{suite_id}-manifest.json")
    write_json(manifest_path, runner_manifest) unless File.file?(manifest_path)
    case runner[:type]
    when :ruby
      script = File.join(REPORTS_DIR, runner.fetch(:script))
      env = {}
      env["MOXML_PATH"] = ENV["MOXML_PATH"] if ENV["MOXML_PATH"]
      out, err, status = Open3.capture3(env, "ruby", "-r", pin_prelude, script,
                                        manifest_path, out_path)
    when :cargo
      binary = File.join(REPORTS_DIR, "runners", "target", "release", runner.fetch(:bin))
      unless File.executable?(binary)
        raise "rust runner #{runner[:bin]} not built; run without --no-build"
      end
      out, err, status = Open3.capture3(binary, manifest_path, out_path)
    else
      raise "unknown runner type #{runner[:type].inspect}"
    end
    if status.exitstatus == 3
      reason = err.lines.map(&:strip).reject(&:empty?).find { |line| line.start_with?("unavailable:") }
      raise RunnerUnavailable, (reason || "runner reports unavailable").sub(/\Aunavailable:\s*/, "")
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
    when "dtd-validation"
      Scoring.dtd(suite[:payload], results)
    when "html5lib-tree-construction", "wpt-html-parsing"
      Scoring.html5lib(suite[:payload], results)
    when "html5lib-encoding"
      Scoring.html_encoding(suite[:payload], results)
    when "html5lib-serializer"
      Scoring.html_serializer(suite[:payload], results)
    when "html5lib-tokenizer"
      Scoring.html_tokenizer(suite[:payload], results)
    when "xsd", "xsd-1.1"
      Scoring.xsd(suite[:payload]["groups"], results)
    when "schematron"
      Scoring.schematron(suite[:payload], results)
    when "xpath-qt3"
      Scoring.qt3(suite[:payload], results)
    when "xslt"
      Scoring.xslt(suite[:payload], results)
    when "toml"
      Scoring.toml(suite[:payload], results)
    when "yaml"
      Scoring.yaml(suite[:payload], results)
    when "json"
      Scoring.json(suite[:payload], results)
    when "json-jcs"
      Scoring.json_jcs(suite[:payload], results)
    when "c14n"
      Scoring.c14n(suite[:payload], results)
    when "relaxng"
      Scoring.relaxng(suite[:payload], results)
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
    categories = tests.group_by { |test| test["category"] || "tree-construction" }
                      .transform_values(&:length)
    {
      "title" => entry["title"],
      "version" => entry["version"],
      "source_url" => entry["url"],
      "sha256" => entry["sha256"],
      "role" => entry["role"],
      "note" => entry["note"],
      "status" => "wired",
      "total" => tests.length,
      "files" => files.length,
      "categories" => categories,
      "fragment" => tests.count { |test| test["fragment"] },
      "script_on" => tests.count { |test| test["script_on"] },
      "script_off" => tests.count { |test| test["script_off"] }
    }.compact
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
    }.tap do |info|
      info["schema_version"] = manifest["schema_version"] if manifest["schema_version"] == "1.1"
    end
  end

  # Deep merge for runtime metadata: successive runners report engine
  # versions under the same `engines` hash.
  def deep_merge!(target, source)
    source.each do |key, value|
      if value.is_a?(Hash) && target[key].is_a?(Hash)
        deep_merge!(target[key], value)
      else
        target[key] = value
      end
    end
    target
  end

  def engine_pin_match(pins, runtime)
    measured = runtime["engines"] || {}
    pins.keys.sort.each_with_object({}) do |name, match|
      match[name] = measured[name] == pins[name] if measured.key?(name)
    end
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
