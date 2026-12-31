#!/usr/bin/env ruby
# frozen_string_literal: true

# Generates the cross-runtime capability matrix (moxml-ruby#965) from
# the runtimes themselves. Every cell is a boolean reported by that
# runtime's own capability API — never a hand-maintained claim.
#
# Default environment (each may be overridden):
#   MOXML_RUBY_PATH  ../moxml-ruby  (Ruby runtime checkout; probed via
#                                    `ruby -Ilib`, needs Moxml.capabilities)
#   MOXML_RS_PATH    ../moxml-rs    (Rust checkout; probed via
#                                    `cargo run --example capabilities`)
#   MOXML_PYTHON     python3        (interpreter with moxml-py installed)
#   MOXML_TS_PATH    ../moxml-ts    (TypeScript checkout with dist/ built)
#
# Usage:
#   ruby tools/capability_matrix.rb --out tests/capability-matrix.json
#   ruby tools/capability_matrix.rb --markdown
#   ruby tools/capability_matrix.rb --check
#   ruby tools/capability_matrix.rb --probes-dir /tmp/probes --out ...
#
# A false cell (capability not served by that runtime) must have a
# rationale and issue link in GAP_NOTES; the generator fails closed on
# an unexplained false or a stale note.

require "json"
require "open3"
require "optparse"

module CapabilityMatrix
  REPO = File.expand_path("..", __dir__)
  DATA = File.join(REPO, "tests", "capability-matrix.json")
  GENERATOR = "tools/capability_matrix.rb"
  RUNTIMES = %w[ruby rust python typescript].freeze

  KEYS = %w[
    parse dom xpath xpath2 css xsd xsd_set relaxng schematron xslt
    c14n streaming digest html signature source_spans
    parse_error_positions recover_diagnostics untrusted_profile
    data_plane_rows unified yaml json toml
  ].freeze

  FEATURES = {
    "parse" => "Parse an XML document (strict or recovering)",
    "dom" => "Mutable document tree: traversal, nodes, namespaces",
    "xpath" => "XPath 1.0 evaluation over the model",
    "xpath2" => "XPath 2.0/3.1 lane",
    "css" => "CSS selector evaluation",
    "xsd" => "XSD 1.0/1.1 schema compilation and validation",
    "xsd_set" => "XSD schema sets (include/import composition)",
    "relaxng" => "RELAX NG schema compilation and validation",
    "schematron" => "ISO/IEC 19757-3 Schematron validation",
    "xslt" => "XSLT transformation",
    "c14n" => "Canonical XML (C14N 1.0/1.1 and exclusive)",
    "streaming" => "Bounded-memory streaming C14N/digest",
    "digest" => "SHA-256 canonical digest",
    "html" => "WHATWG HTML5 parse and serialization",
    "signature" => "XML Signature (XMLDSig/XAdES) processing",
    "source_spans" => "Full node/attribute byte spans",
    "parse_error_positions" => "1-based line/column and byte offset on parse errors",
    "recover_diagnostics" => "Recovered-document diagnostics with positions",
    "untrusted_profile" => "Safe parser policy: DOCTYPE/entity/depth limits",
    "data_plane_rows" => "Element-rows batch contract",
    "unified" => "Unified XML/HTML/JSON/YAML/TOML document model",
    "yaml" => "YAML 1.2 format face",
    "json" => "JSON format face",
    "toml" => "TOML 1.1 format face",
  }.freeze

  ISSUE = "https://github.com/moxml/moxml-ruby/issues/965"

  # Every false cell must be explained here. Keys are "runtime.key".
  # The generator rejects missing notes and stale notes alike.
  GAP_NOTES = {
    "ruby.schematron" => {
      "reason" => "Ruby runtime has no ISO Schematron validator; Rust and Python serve the native schema validator.",
      "issue" => ISSUE,
    },
    "ruby.source_spans" => {
      "reason" => "Ruby exposes Node#byte_offset on leptris but no complete node/attribute byte-span API (Node#source_span is nil).",
      "issue" => ISSUE,
    },
    "ruby.data_plane_rows" => {
      "reason" => "Ruby exposes per-node access and lazy bulk XPath rows, not the element-rows batch contract.",
      "issue" => ISSUE,
    },
    "ruby.unified" => {
      "reason" => "Unified five-format document model is Rust-only.",
      "issue" => ISSUE,
    },
    "rust.xpath2" => {
      "reason" => "XPath 2.0/3.1 reference lane is Ruby-only (#897).",
      "issue" => ISSUE,
    },
    "python.xpath2" => {
      "reason" => "XPath 2.0/3.1 reference lane is Ruby-only (#897).",
      "issue" => ISSUE,
    },
    "python.recover_diagnostics" => {
      "reason" => "Python runtime does not expose recover-mode diagnostics.",
      "issue" => ISSUE,
    },
    "python.unified" => {
      "reason" => "Unified five-format document model is Rust-only.",
      "issue" => ISSUE,
    },
    "typescript.xpath2" => {
      "reason" => "XPath 2.0/3.1 reference lane is Ruby-only (#897).",
      "issue" => ISSUE,
    },
    "typescript.relaxng" => {
      "reason" => "TypeScript binding does not expose the RELAX NG lane (engine/WASM export gap).",
      "issue" => ISSUE,
    },
    "typescript.schematron" => {
      "reason" => "TypeScript binding does not expose the Schematron lane.",
      "issue" => ISSUE,
    },
    "typescript.xslt" => {
      "reason" => "TypeScript binding does not expose the XSLT lane.",
      "issue" => ISSUE,
    },
    "typescript.streaming" => {
      "reason" => "TypeScript binding has no bounded-memory streaming C14N/digest lane.",
      "issue" => ISSUE,
    },
    "typescript.signature" => {
      "reason" => "TypeScript binding does not expose XML Signature processing.",
      "issue" => ISSUE,
    },
    "typescript.source_spans" => {
      "reason" => "TypeScript binding does not expose node/attribute byte spans.",
      "issue" => ISSUE,
    },
    "typescript.recover_diagnostics" => {
      "reason" => "TypeScript binding does not expose recover-mode diagnostics.",
      "issue" => ISSUE,
    },
    "typescript.unified" => {
      "reason" => "Unified five-format document model is Rust-only.",
      "issue" => ISSUE,
    },
  }.freeze

  EVIDENCE = {
    "capability_reports" => {
      "ruby" => "Moxml.capabilities (moxml-ruby spec/moxml/capabilities_spec.rb)",
      "rust" => "moxml::capabilities() via examples/capabilities.rs (moxml-rs tests/capabilities.rs)",
      "python" => "moxml.capabilities() (moxml-py tests/test_moxml.py)",
      "typescript" => "capabilities() (moxml-ts test/parity.test.ts)",
    },
    "identity_corpus" => "tests/identity-corpus.json",
    "conformance_reports" => "https://www.moxml.org/reports",
    "benchmarks" => "https://www.moxml.org/benchmarks",
    "roadmap" => "https://github.com/moxml/moxml-ruby/issues/968",
  }.freeze

  class Error < StandardError; end

  module_function

  def repo_path(env, key, default)
    value = env[key]
    value ? File.expand_path(value) : File.expand_path(default, REPO)
  end

  def probe_specs(env = ENV)
    ruby_path = repo_path(env, "MOXML_RUBY_PATH", "../moxml-ruby")
    rs_path = repo_path(env, "MOXML_RS_PATH", "../moxml-rs")
    ts_path = repo_path(env, "MOXML_TS_PATH", "../moxml-ts")
    python = env.fetch("MOXML_PYTHON", "python3")
    {
      "ruby" => {
        cwd: ruby_path,
        cmd: [
          "ruby", "-Ilib", "-rjson", "-e",
          'require "moxml"; puts JSON.generate({version: Moxml::VERSION, capabilities: Moxml.capabilities})',
        ],
      },
      "rust" => {
        cwd: rs_path,
        cmd: [
          "cargo", "run", "--quiet", "--example", "capabilities",
          "--manifest-path", File.join(rs_path, "Cargo.toml"),
        ],
      },
      "python" => {
        cwd: nil,
        cmd: [
          python, "-c",
          'import json, moxml; print(json.dumps({"version": moxml.__version__, "capabilities": moxml.capabilities()}))',
        ],
      },
      "typescript" => {
        cwd: ts_path,
        cmd: [
          "node", "--input-type=module", "-e",
          'import { readFileSync } from "node:fs"; ' \
          'import { capabilities } from "./dist/index.js"; ' \
          'const pkg = JSON.parse(readFileSync("./package.json", "utf8")); ' \
          'console.log(JSON.stringify({version: pkg.version, capabilities: await capabilities()}));',
        ],
      },
    }
  end

  def run_probe(runtime, spec)
    opts = {}
    opts[:chdir] = spec[:cwd] if spec[:cwd]
    out, err, status = Open3.capture3(*spec[:cmd], **opts)
    unless status.success?
      raise Error,
            "#{runtime} capability probe failed (exit #{status.exitstatus}): " \
            "#{err.to_s.strip.lines.last(3).join(" ")}"
    end
    normalize_probe(runtime, out)
  end

  def normalize_probe(runtime, raw)
    data = JSON.parse(raw)
    unless data.is_a?(Hash)
      raise Error, "#{runtime} probe did not answer a JSON object"
    end

    version = data["version"]
    caps = data["capabilities"]
    unless version.is_a?(String) && !version.strip.empty?
      raise Error, "#{runtime} probe missing version"
    end
    unless caps.is_a?(Hash)
      raise Error, "#{runtime} probe missing capabilities object"
    end

    missing = KEYS - caps.keys
    extra = caps.keys - KEYS
    unless missing.empty? && extra.empty?
      raise Error,
            "#{runtime} capability key set mismatch (missing=#{missing.inspect}, extra=#{extra.inspect})"
    end

    ordered = KEYS.to_h do |key|
      value = caps[key]
      unless value == true || value == false
        raise Error, "#{runtime} capability #{key.inspect} is not boolean"
      end

      [key, value]
    end
    { "version" => version.strip, "capabilities" => ordered }
  rescue JSON::ParserError => e
    raise Error, "#{runtime} probe output is not JSON: #{e.message}"
  end

  def build(runtimes)
    gaps = []
    RUNTIMES.each do |runtime|
      runtimes.fetch(runtime).fetch("capabilities").each do |key, served|
        next if served

        note = GAP_NOTES["#{runtime}.#{key}"]
        unless note
          raise Error,
                "unexplained false capability #{runtime}.#{key}: add a gap note to GAP_NOTES"
        end

        gaps << {
          "runtime" => runtime,
          "capability" => key,
          "reason" => note.fetch("reason"),
          "issue" => note.fetch("issue"),
        }
      end
    end

    false_cells = gaps.map { |gap| "#{gap['runtime']}.#{gap['capability']}" }.sort
    stale = GAP_NOTES.keys - false_cells
    unless stale.empty?
      raise Error, "stale gap note(s) for served capabilities: #{stale.sort.join(', ')}"
    end

    {
      "schema" => 1,
      "generator" => GENERATOR,
      "keys" => KEYS.dup,
      "features" => KEYS.map do |key|
        { "key" => key, "description" => FEATURES.fetch(key) }
      end,
      "runtimes" => RUNTIMES.each_with_object({}) do |runtime, out|
        out[runtime] = runtimes.fetch(runtime)
      end,
      "gaps" => gaps,
      "evidence" => EVIDENCE,
    }
  end

  def render_json(matrix)
    "#{JSON.pretty_generate(matrix)}\n"
  end

  def render_markdown(matrix)
    lines = []
    lines << "# Cross-runtime capability matrix"
    lines << ""
    lines << "Generated by `#{GENERATOR}` from the runtimes' own capability"
    lines << "reports (do not edit by hand). `yes` means the installed binding"
    lines << "and engine serve the face; each `no` has a rationale and issue"
    lines << "link below the table."
    lines << ""
    versions = matrix["runtimes"].map do |runtime, data|
      "#{runtime} #{data['version']}"
    end.join(" · ")
    lines << "Snapshot: #{versions}."
    lines << ""
    lines << "| Capability | Description | Ruby | Rust | Python | TypeScript |"
    lines << "|---|---|---|---|---|---|"
    matrix["features"].each do |feature|
      key = feature["key"]
      cells = RUNTIMES.map do |runtime|
        matrix["runtimes"][runtime]["capabilities"][key] ? "yes" : "no"
      end
      lines << "| `#{key}` | #{feature['description']} | #{cells.join(' | ')} |"
    end
    lines << ""
    lines << "## Gaps"
    lines << ""
    if matrix["gaps"].empty?
      lines << "None."
    else
      matrix["gaps"].each do |gap|
        lines << "- **#{gap['runtime']} / `#{gap['capability']}`** — " \
                 "#{gap['reason']} ([tracking](#{gap['issue']}))"
      end
    end
    lines << ""
    lines << "## Evidence"
    lines << ""
    matrix["evidence"].each do |name, value|
      if value.is_a?(Hash)
        value.each { |runtime, ref| lines << "- #{name}/#{runtime}: #{ref}" }
      else
        lines << "- #{name}: #{value}"
      end
    end
    lines << ""
    "#{lines.join("\n")}\n"
  end

  def load_probes_dir(dir)
    RUNTIMES.each_with_object({}) do |runtime, out|
      path = File.join(dir, "#{runtime}.json")
      unless File.file?(path)
        raise Error, "missing probe file #{path}"
      end

      out[runtime] = normalize_probe(runtime, File.read(path))
    end
  end

  def collect(env = ENV, probes_dir: nil)
    runtimes = if probes_dir
                 load_probes_dir(probes_dir)
               else
                 specs = probe_specs(env)
                 RUNTIMES.each_with_object({}) do |runtime, out|
                   out[runtime] = run_probe(runtime, specs.fetch(runtime))
                 end
               end
    build(runtimes)
  end

  def main(argv)
    options = { markdown: false, check: false, out: nil, probes_dir: nil }
    parser = OptionParser.new do |opts|
      opts.banner = "Usage: ruby tools/capability_matrix.rb [options]"
      opts.on("--out PATH", "Write the JSON (or markdown with --markdown) to PATH") do |v|
        options[:out] = v
      end
      opts.on("--markdown", "Render the matrix as Markdown") { options[:markdown] = true }
      opts.on("--check", "Exit 1 if tests/capability-matrix.json differs from the generated matrix") do
        options[:check] = true
      end
      opts.on("--probes-dir DIR", "Read saved probe JSON (<runtime>.json) instead of running runtimes") do |v|
        options[:probes_dir] = v
      end
      opts.on("-h", "--help", "Show help") do
        puts opts
        exit 0
      end
    end
    parser.parse!(argv)

    matrix = collect(ENV, probes_dir: options[:probes_dir])
    rendered = options[:markdown] ? render_markdown(matrix) : render_json(matrix)

    if options[:check]
      current = File.exist?(DATA) ? File.read(DATA) : ""
      if current == rendered
        puts "capability matrix up to date"
        return 0
      end
      warn "capability matrix differs from #{DATA}; regenerate with tools/capability_matrix.rb --out tests/capability-matrix.json"
      return 1
    end

    if options[:out]
      File.write(options[:out], rendered)
      puts "wrote #{options[:out]}"
    else
      print rendered
    end
    0
  rescue CapabilityMatrix::Error => e
    warn "capability matrix: #{e.message}"
    1
  end
end

if $PROGRAM_NAME == __FILE__
  exit CapabilityMatrix.main(ARGV)
end
