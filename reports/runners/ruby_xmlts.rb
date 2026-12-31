#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the W3C XML Conformance Test Suite manifest against the
# moxml-ruby reference implementation.
#
# Usage: ruby reports/runners/ruby_xmlts.rb <manifest.json> <out.json>
#
# Set MOXML_PATH to a moxml-ruby checkout to load it instead of the
# installed gem.

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

manifest_path, out_path = ARGV
abort "usage: ruby_xmlts.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))

# require_declared_entities is the opt-in XML 1.0 WFC used for
# conformance fixtures; older pinned releases do not accept the keyword.
strict_entities =
  defined?(Moxml::StrictWF) &&
  Moxml::StrictWF.instance_method(:initialize).parameters.any? do |_kind, name|
    name == :require_declared_entities
  end
results = manifest.fetch("tests").map do |test|
  path = test["path"]
  unless path && File.file?(path)
    next {
      "id" => test["id"],
      "outcome" => "missing",
      "reason" => "file not found"
    }
  end

  begin
    options = { strict: true, base_uri: path }
    options[:require_declared_entities] = true if strict_entities
    Moxml.parse(File.binread(path), **options)
    { "id" => test["id"], "outcome" => "accepted" }
  rescue StandardError => e
    reason = "#{e.class}: #{e.message}"
    reason = "#{reason[0, 240]}..." if reason.length > 240
    { "id" => test["id"], "outcome" => "rejected", "reason" => reason }
  end
end

payload = {
  "implementation" => {
    "name" => "moxml-ruby",
    "version" => Moxml::VERSION,
    "runtime" => {
      "ruby" => RUBY_VERSION,
      "adapter" => Moxml::Config.default.adapter_name.to_s,
      "engines" => Gem.loaded_specs
        .slice("leptris", "yeptris", "teptris", "canon")
        .transform_values { |spec| spec.version.to_s }
    }
  },
  "results" => results
}

File.write(out_path, "#{JSON.pretty_generate(payload)}\n")
