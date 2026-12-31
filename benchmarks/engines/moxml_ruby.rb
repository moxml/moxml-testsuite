#!/usr/bin/env ruby
# frozen_string_literal: true

# Benchmark engine: moxml-ruby (XML parse/serialize/xpath/walk).
#
# Usage: ruby benchmarks/engines/moxml_ruby.rb --workload PATH --mode bench|memory \
#   --ops parse,serialize,xpath,walk --reps N --warmup N
#
# Emits one engine result object as JSON on stdout.

require "json"
require "optparse"

$LOAD_PATH.unshift(File.expand_path("../../lib", ENV["MOXML_PATH"])) if ENV["MOXML_PATH"]

require "moxml"

options = { mode: "bench", ops: %w[parse serialize xpath walk], reps: 7, warmup: 2 }
OptionParser.new do |o|
  o.on("--workload PATH") { |v| options[:workload] = v }
  o.on("--mode MODE") { |v| options[:mode] = v }
  o.on("--ops LIST") { |v| options[:ops] = v.split(",") }
  o.on("--reps N", Integer) { |v| options[:reps] = v }
  o.on("--warmup N", Integer) { |v| options[:warmup] = v }
end.parse!

xml = File.read(options[:workload])
ctx = Moxml.new(:leptris)
clock = Process::CLOCK_PROCESS_CPUTIME_ID

def rss_bytes
  kb = `ps -o rss= -p #{Process.pid}`.to_i
  kb * 1024
end

def walk(doc)
  elements = 0
  chars = 0
  stack = [doc]
  until stack.empty?
    node = stack.pop
    case node.node_type
    when :document, :element
      elements += 1 if node.node_type == :element
      node.children.each { |child| stack << child }
    when :text, :cdata
      chars += node.text.to_s.length
    end
  end
  [elements, chars]
end

if options[:mode] == "memory"
  doc = ctx.parse(xml)
  xpath_hits = doc.xpath("//field[@unit=\"u2\"]").to_a.length
  elements, chars = walk(doc)
  puts JSON.generate(
    schema: "moxml-bench-engine/1",
    engine: "moxml-ruby",
    mode: "memory",
    memory: { "peak_rss_bytes" => rss_bytes, "rss_after_parse_bytes" => rss_bytes },
    checks: { "elements" => elements, "text_chars" => chars, "xpath_matches" => xpath_hits }
  )
  exit 0
end

doc = ctx.parse(xml)
checks = { "elements" => walk(doc)[0] }
samples = {}
options[:ops].each do |op|
  next if op == "walk" && false

  samples[op] = []
  (options[:warmup] + options[:reps]).times do |i|
    GC.start
    t0 = Process.clock_gettime(clock)
    value = case op
            when "parse"
              d = ctx.parse(xml)
              raise "parse check failed" unless d.root && d.root.name == "catalog"

              d
            when "serialize"
              doc.to_xml
            when "xpath"
              doc.xpath("//field[@unit=\"u2\"]").to_a.length
            when "walk"
              walk(doc)[0]
            else
              next
            end
    t1 = Process.clock_gettime(clock)
    samples[op] << ((t1 - t0) * 1_000_000) if i >= options[:warmup]
    checks["xpath_matches"] = value if op == "xpath"
    checks["walk_elements"] = value if op == "walk"
    checks["serialized_bytes"] = value.bytesize if op == "serialize" && value.is_a?(String)
  end
  samples.delete(op) if samples[op].empty?
end

puts JSON.generate(
  schema: "moxml-bench-engine/1",
  engine: "moxml-ruby",
  mode: "bench",
  language: "ruby",
  runtime: { "ruby" => RUBY_VERSION, "adapter" => Moxml::Config.default.adapter_name.to_s },
  library: {
    "name" => "moxml",
    "version" => Moxml::VERSION,
    "engines" => Gem.loaded_specs.slice("leptris").transform_values { |s| s.version.to_s }
  },
  samples: samples,
  checks: checks
)
