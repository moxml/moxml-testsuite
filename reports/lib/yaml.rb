# frozen_string_literal: true

require "json"

module Reports
  # Resolves the official yaml-test-suite (data variant) into a
  # manifest. Each test directory carries `in.yaml`, an empty `error`
  # file when the document must be rejected, and (for the subset of
  # valid documents whose data model is JSON-representable) `in.json`
  # holding the expected JSON value — concatenated JSON documents for a
  # multi-document stream.
  module Yaml
    TOP_LEVEL_SKIP = %w[name tags].freeze
    module_function

    def manifest(suite_dir)
      tests = []
      Dir.children(suite_dir).sort.each do |top|
        next if TOP_LEVEL_SKIP.include?(top)

        path = File.join(suite_dir, top)
        next unless File.directory?(path) && !File.symlink?(path)

        if File.file?(File.join(path, "in.yaml"))
          tests << build_test(top, path)
        else
          Dir.children(path).sort.each do |sub|
            sub_path = File.join(path, sub)
            next unless File.file?(File.join(sub_path, "in.yaml"))

            tests << build_test("#{top}/#{sub}", sub_path)
          end
        end
      end
      duplicates = tests.map { |t| t["id"] }.tally.select { |_, count| count > 1 }
      raise "yaml duplicate test ids: #{duplicates.keys.first(5).join(", ")}" unless duplicates.empty?

      tests.sort_by { |test| test["id"] }
    end

    def build_test(id, dir)
      in_yaml = File.join(dir, "in.yaml")
      in_json = File.join(dir, "in.json")
      invalid = File.file?(File.join(dir, "error"))
      test = {
        "id" => id,
        "kind" => invalid ? "invalid" : "valid",
        "path" => in_yaml,
        "exists" => File.file?(in_yaml)
      }
      test["expected_documents"] = split_json_documents(File.read(in_json)) if File.file?(in_json)
      test
    end

    # The data variant's in.json for a multi-document stream is the
    # concatenation of each document's JSON value (not a JSON array),
    # so split it at top-level value boundaries. An empty in.json
    # denotes a stream with no documents (empty input, comments only,
    # a document-end marker). The slices keep their original text;
    # each is validated with JSON.parse.
    def split_json_documents(text)
      docs = []
      pos = 0
      len = text.length
      while pos < len
        pos += 1 while pos < len && text[pos].match?(/\s/)
        break if pos >= len

        stop = json_value_end(text, pos)
        slice = text[pos...stop]
        ::JSON.parse(slice)
        docs << slice
        pos = stop
      end
      docs
    end

    def json_value_end(text, start)
      first = text[start]
      if first == "{" || first == "["
        container_end(text, start)
      elsif first == '"'
        string_end(text, start)
      else
        stop = start
        stop += 1 while stop < text.length && !text[stop].match?(/\s/)
        stop
      end
    end

    def container_end(text, start)
      depth = 0
      in_string = false
      escape = false
      index = start
      while index < text.length
        char = text[index]
        if in_string
          if escape
            escape = false
          elsif char == "\\"
            escape = true
          elsif char == '"'
            in_string = false
          end
        elsif char == '"'
          in_string = true
        elsif char == "{" || char == "["
          depth += 1
        elsif char == "}" || char == "]"
          depth -= 1
          return index + 1 if depth.zero?
        end
        index += 1
      end
      raise "unterminated JSON container at offset #{start}"
    end

    def string_end(text, start)
      index = start + 1
      escape = false
      while index < text.length
        char = text[index]
        if escape
          escape = false
        elsif char == "\\"
          escape = true
        elsif char == '"'
          return index + 1
        end
        index += 1
      end
      raise "unterminated JSON string at offset #{start}"
    end

    def info(entry, tests)
      counts = Hash.new(0)
      tests.each { |test| counts[test["kind"]] += 1 }
      {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["sha256"],
        "status" => "wired",
        "total" => tests.length,
        "categories" => {
          "valid" => counts["valid"],
          "invalid" => counts["invalid"]
        },
        "with_expected" => tests.count { |test| test["expected_documents"] },
        "missing" => tests.count { |test| !test["exists"] }
      }
    end
  end
end
