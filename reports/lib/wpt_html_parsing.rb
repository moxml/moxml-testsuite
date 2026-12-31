# frozen_string_literal: true

module Reports
  # Parses the web-platform-tests HTML parsing tree-construction
  # resources (html/syntax/parsing/resources/*.dat). The `.dat` syntax
  # is the html5lib tree-construction format with one notable extension:
  # a test may start with `#description` before `#data`.
  #
  # The tree-construction resources are the canonical continuation of the
  # frozen html5lib-tests tree-construction corpus. They are kept in a
  # separate suite (wpt-html-parsing) from the legacy html5lib snapshot so
  # historical trend numbers and the current upstream suite are not
  # conflated.
  module WptHtmlParsing
    DEFAULT_CATEGORY = "tree-construction"
    SOURCE_PREFIX = "html/syntax/parsing/resources"

    module_function

    def manifest(resources_dir)
      tests = []
      Dir.glob(File.join(resources_dir, "*.dat")).sort.each do |path|
        file = File.basename(path)
        parse_dat(path).each_with_index do |test, index|
          next unless test.key?("data")

          tests << {
            "id" => format("wpt/%s#%04d", file, index + 1),
            "category" => DEFAULT_CATEGORY,
            "source" => "#{SOURCE_PREFIX}/#{file}",
            "description" => Html5lib.present(test["description"]),
            "data" => test.fetch("data", ""),
            "expected" => Html5lib.normalize_expected(test.fetch("document", "")).sub(/\n+\z/, ""),
            "fragment" => Html5lib.present(test["document-fragment"]),
            "script_on" => test.key?("script-on"),
            "script_off" => test.key?("script-off")
          }
        end
      end
      tests
    end

    # WPT .dat reader. Same section semantics as Html5lib.parse_dat, but
    # a new `#description` also starts a test: WPT files may begin a test
    # with `#description` immediately before `#data`. A `#data` heading
    # after a description belongs to the same test.
    def parse_dat(path)
      tests = []
      data = nil
      key = nil
      File.foreach(path, encoding: "UTF-8") do |line|
        if line.start_with?("#")
          heading = line[1..].strip
          starts_new_test = data &&
                            (heading == "data" ? data.key?("data") : heading == "description")
          if starts_new_test
            data[key] = data[key][0...-1].to_s if key
            tests << normalise(data)
            data = nil
          end
          data ||= {}
          key = heading
          data[key] = +""
        elsif key
          data[key] << line
        end
      end
      tests << normalise(data) if data
      tests
    end

    def normalise(data)
      data.transform_values { |value| value.end_with?("\n") ? value[0...-1] : value }
    end

    def file_count(tests)
      tests.map { |test| test["source"].to_s.split("/").last }.uniq.length
    end

    def info(entry, tests)
      categories = tests.group_by { |test| test["category"] || DEFAULT_CATEGORY }
                        .transform_values(&:length)
      {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["content_sha256"] || entry["sha256"],
        "commit" => entry["commit"],
        "path" => entry.dig("fetch", "paths")&.first || entry.dig("extract", "dir"),
        "role" => entry["role"],
        "note" => entry["note"],
        "status" => "wired",
        "total" => tests.length,
        "files" => file_count(tests),
        "categories" => categories,
        "fragment" => tests.count { |test| test["fragment"] },
        "script_on" => tests.count { |test| test["script_on"] },
        "script_off" => tests.count { |test| test["script_off"] }
      }.compact
    end
  end
end
