# frozen_string_literal: true

require "json"

module Reports
  # Parses html5lib-tests `tokenizer/*.test` JSON vectors into the
  # flat per-state-run manifest used by the report harness. Each test is
  # run once per entry in `initialStates` (default ["data"]); the
  # xmlViolation.test file carries xmlViolationTests and is scored with
  # the spec's optional XML infoset coercion tweaks.
  module HtmlTokenizer
    module_function

    def manifest(suite_dir)
      tests = []
      Dir.glob(File.join(suite_dir, "*.test")).sort.each do |path|
        file = File.basename(path)
        category = File.basename(file, ".test")
        parsed = JSON.parse(File.read(path))
        xml_coercion = parsed.key?("xmlViolationTests")
        raw_tests = parsed["tests"] || parsed["xmlViolationTests"] || []
        raw_tests.each_with_index do |test, index|
          states = Array(test["initialStates"] || ["data"])
          states.each do |state|
            slug = state.to_s.downcase.gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "")
            tests << {
              "id" => format("%s#%04d:%s", file, index + 1, slug),
              "category" => category,
              "source" => file,
              "description" => test["description"].to_s,
              "state" => state.to_s,
              "input" => test.fetch("input"),
              "expected" => Array(test.fetch("output")),
              "last_start_tag" => test["lastStartTag"],
              "double_escaped" => test["doubleEscaped"] == true,
              "xml_coercion" => xml_coercion
            }.compact
          end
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
