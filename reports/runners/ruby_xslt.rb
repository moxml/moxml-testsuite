#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the pinned XSLT 3.0 test-set subset (assert-xml cases from
# w3c/xslt30-test tests/insn/choose and tests/insn/element) against
# moxml-ruby's XSLT 2.0/3.0 lane.
#
# Usage: ruby ruby_xslt.rb <manifest.json> <out.json>
#
# Set MOXML_PATH to a moxml-ruby checkout to load it instead of the
# installed gem.

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

unless defined?(Moxml::XSLT)
  warn "unavailable: moxml-ruby #{Moxml::VERSION} has no XSLT lane"
  exit 3
end

def truncate(text, max = 240)
  text = text.to_s
  text.length > max ? "#{text[0, max]}..." : text
end

def row(id, status, reason = nil, bucket = nil)
  entry = { "id" => id, "status" => status }
  entry["reason"] = truncate(reason) if reason
  entry["bucket"] = bucket if bucket
  entry
end

def wrapped_canonical(context, xml)
  body = xml.to_s.sub(/\A\s*<\?xml[^>]*\?>\s*/m, "")
  doc = context.parse("<xslt-compare>#{body}</xslt-compare>")
  canonical =
    if defined?(Moxml::C14n) && Moxml::C14n.respond_to?(:canonicalize)
      Moxml::C14n.canonicalize(doc)
    else
      doc.root.to_xml(indent: 0)
    end
  canonical.to_s.strip
end

manifest_path, out_path = ARGV
abort "usage: ruby_xslt.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
context = Moxml.new
stylesheet_cache = {}
results = manifest.fetch("tests").map do |test|
  unless test["exists"]
    next row(test["id"], "missing", "stylesheet/source/expected fixture missing")
  end

  begin
    source = test["source_path"] ?
      File.binread(test["source_path"]) : test["source_xml"].to_s
    document = context.parse(source)
    stylesheet = stylesheet_cache[test["stylesheet"]] ||=
      context.xslt_file(test["stylesheet"])
    actual = stylesheet.apply_to_string(document)
    expected = test["expected"].to_s
    if wrapped_canonical(context, actual) == wrapped_canonical(context, expected)
      row(test["id"], "pass")
    else
      row(test["id"], "fail",
          "assert-xml mismatch: got #{actual.to_s.strip.inspect}",
          "assert-xml mismatch")
    end
  rescue StandardError => e
    row(test["id"], "fail", "#{e.class}: #{e.message}",
        "transform/compile error")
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
