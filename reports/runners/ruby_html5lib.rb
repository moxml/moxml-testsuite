#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs html5lib tree-construction tests against moxml-ruby's HTML face.
#
# Usage: ruby reports/runners/ruby_html5lib.rb <manifest.json> <out.json>
#
# Set MOXML_PATH to a moxml-ruby checkout to load it instead of the
# installed gem.

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

NAMESPACE_PREFIXES = {
  "http://www.w3.org/1999/xhtml" => "html",
  "http://www.w3.org/2000/svg" => "svg",
  "http://www.w3.org/1998/Math/MathML" => "math",
  "http://www.w3.org/1999/xlink" => "xlink",
  "http://www.w3.org/XML/1998/namespace" => "xml",
  "http://www.w3.org/2000/xmlns/" => "xmlns"
}.freeze

def namespace_prefix(namespace)
  return nil if namespace.nil?

  uri = namespace.respond_to?(:uri) ? namespace.uri : namespace.to_s
  NAMESPACE_PREFIXES[uri]
end

XML_ADJUSTED_ATTRS = %w[lang space].freeze
XLINK_ADJUSTED_ATTRS = %w[actuate arcrole href role show title type].freeze

def adjusted_foreign_attr_name(attr, qualified)
  local = attr.name.to_s
  attr_prefix = namespace_prefix(attr.namespace)
  if attr_prefix == "xml"
    return XML_ADJUSTED_ATTRS.include?(local) ? "xml #{local}" : qualified
  elsif attr_prefix == "xlink"
    return XLINK_ADJUSTED_ATTRS.include?(local) ? "xlink #{local}" : qualified
  elsif attr_prefix
    return "#{attr_prefix} #{local}"
  end
  if (m = qualified.match(/\A(xlink|xml|xmlns):(.+)\z/))
    if m[1] == "xml"
      return XML_ADJUSTED_ATTRS.include?(m[2]) ? "xml #{m[2]}" : qualified
    elsif m[1] == "xlink"
      return XLINK_ADJUSTED_ATTRS.include?(m[2]) ? "xlink #{m[2]}" : qualified
    end
    return "#{m[1]} #{m[2]}"
  end
  qualified
end

def serialize_node(node, level, out)
  pad = " " * level
  case node.node_type
  when :doctype
    name = node.name.to_s
    external = node.external_id.to_s
    system = node.system_id.to_s
    line = if !external.empty? || !system.empty?
             "<!DOCTYPE #{name} \"#{external}\" \"#{system}\">"
           else
             "<!DOCTYPE #{name}>"
           end
    out << line
  when :element
    prefix = namespace_prefix(node.namespace)
    tag = prefix ? "#{prefix} #{node.name}" : node.name.to_s
    out << "#{pad}<#{tag}>"
    foreign = node.namespace && namespace_prefix(node.namespace)
    attributes = node.attributes.map do |attr|
      qualified = attr.qualified_name.to_s
      attr_name = if foreign
                    adjusted_foreign_attr_name(attr, qualified)
                  else
                    qualified
                  end
      [attr_name, attr.value.to_s]
    end
    attributes.sort.each do |attr_name, value|
      out << "#{" " * (level + 2)}#{attr_name}=\"#{value}\""
    end
    if node.name.to_s == "template" && (prefix.nil? || prefix == "html")
      out << "#{" " * (level + 2)}content"
      node.children.each { |child| serialize_node(child, level + 4, out) }
    else
      node.children.each { |child| serialize_node(child, level + 2, out) }
    end
  when :text, :cdata
    out << "#{pad}\"#{node.text}\""
  when :comment
    out << "#{pad}<!-- #{node.text} -->"
  when :processing_instruction
    target = node.respond_to?(:target) ? node.target.to_s : ""
    data = node.respond_to?(:content) ? node.content.to_s : node.text.to_s
    out << "#{pad}<?#{target} #{data}?>"
  else
    out << "#{pad}\"#{node.text}\""
  end
end

def first_diff(expected, actual)
  expected_lines = expected.split("\n", -1)
  actual_lines = actual.split("\n", -1)
  count = [expected_lines.length, actual_lines.length].max
  (0...count).each do |index|
    want = expected_lines[index]
    got = actual_lines[index]
    next if want == got

    line = "line #{index + 1}: expected #{want.inspect}, got #{got.inspect}"
    return line.length > 300 ? "#{line[0, 300]}..." : line
  end
  "trees differ in trailing whitespace"
end

manifest_path, out_path = ARGV
abort "usage: ruby_html5lib.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
context = Moxml.new
LEGACY_PI_DIVERGENCE_IDS = %w[
  html5test-com.dat#0012
  tests1.dat#0040
  tests1.dat#0044
  tests1.dat#0047
].freeze

results = manifest.fetch("tests").map do |test|
  if LEGACY_PI_DIVERGENCE_IDS.include?(test["id"])
    next {
      "id" => test["id"],
      "status" => "unsupported",
      "reason" => "legacy html5lib-tests snapshot predates WHATWG XML-processing-instruction-in-HTML parsing; covered by wpt-html-parsing/processing-instructions.dat"
    }
  end
  if test["id"].start_with?("wpt/scripted_")
    next {
      "id" => test["id"],
      "status" => "unsupported",
      "reason" => "script-on: requires host JavaScript execution (document.write/DOM mutation)"
    }
  end
  fragment_context = test["fragment"]
  scripting = test["script_on"] ? true : false
  out = []
  begin
    if fragment_context
      fragment = context.parse_html_fragment(
        test["data"], context_tag: fragment_context, scripting: scripting
      )
      fragment.children.each { |node| serialize_node(node, 0, out) }
    else
      document = context.parse_html(test["data"], scripting: scripting)
      document.children.each { |node| serialize_node(node, 0, out) }
    end
  rescue StandardError => e
    reason = "parse error: #{e.class}: #{e.message}"
    reason = "#{reason[0, 240]}..." if reason.length > 240
    next {
      "id" => test["id"],
      "status" => "fail",
      "reason" => reason
    }
  end

  actual = out.join("\n")
  if actual == test["expected"]
    { "id" => test["id"], "status" => "pass" }
  else
    {
      "id" => test["id"],
      "status" => "fail",
      "first_diff" => first_diff(test["expected"], actual)
    }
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
