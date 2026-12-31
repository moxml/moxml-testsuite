# frozen_string_literal: true

require "json"

module Reports
  # Parses html5lib-tests `serializer/*.test` JSON vectors: token stream
  # inputs with serializer options and one or more accepted expected
  # outputs. Categories are the source file name (core, options,
  # optionaltags, injectmeta, whitespace).
  module HtmlSerializer
    module_function

    def manifest(suite_dir)
      tests = []
      Dir.glob(File.join(suite_dir, "*.test")).sort.each do |path|
        file = File.basename(path)
        category = File.basename(file, ".test")
        parsed = JSON.parse(File.read(path))
        parsed.fetch("tests").each_with_index do |test, index|
          tests << {
            "id" => format("%s#%04d", file, index + 1),
            "category" => category,
            "source" => file,
            "description" => test["description"].to_s,
            "options" => test["options"] || {},
            "input" => test.fetch("input"),
            "expected" => Array(test.fetch("expected"))
          }
        end
      end
      tests
    end

    def file_count(tests)
      tests.map { |test| test["source"] }.uniq.length
    end

    def info(entry, tests)
      categories = tests.group_by { |test| test["category"] }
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
        "files" => file_count(tests),
        "categories" => categories
      }.compact
    end
  end
end
