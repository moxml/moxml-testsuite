#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the DTD validation corpus derived from the pinned XMLTS invalid
# tests against moxml-ruby's DTD validator.
#
# Usage: ruby ruby_dtd.rb <manifest.json> <out.json>

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

manifest_path, out_path = ARGV
abort "usage: ruby_dtd.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
context = Moxml.new
results = manifest.fetch("tests").map do |test|
  path = test["path"]
  unless path && File.file?(path)
    next { "id" => test["id"], "status" => "missing",
           "reason" => "file not found" }
  end

  begin
    doc = context.parse(
      File.binread(path),
      base_uri: path,
      resolve_external: true,
    )
    actual_valid = doc.dtd_valid?
    expected_valid = test["expected"] == "valid"
    if actual_valid == expected_valid
      { "id" => test["id"], "status" => "pass" }
    else
      reason = expected_valid ? "expected valid, got invalid" : "expected invalid, got valid"
      { "id" => test["id"], "status" => "fail",
        "bucket" => test["type"] == "valid" ? "valid rejected" : "invalid accepted",
        "reason" => reason }
    end
  rescue StandardError => e
    { "id" => test["id"], "status" => "fail",
      "bucket" => "parse error",
      "reason" => "#{e.class}: #{e.message.lines.first.to_s.strip}"[0, 240] }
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
