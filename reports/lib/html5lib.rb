# frozen_string_literal: true

module Reports
  # Parses html5lib tree-construction `.dat` files into test records.
  # Section parsing follows html5lib's TestData reader (#data starts a
  # test; every #heading starts a section; each section keeps one
  # trailing newline removed).
  module Html5lib
    module_function

    def manifest(suite_dir)
      tests = []
      Dir.glob(File.join(suite_dir, "*.dat")).sort.each do |path|
        file = File.basename(path)
        parse_dat(path).each_with_index do |test, index|
          tests << {
            "id" => format("%s#%04d", file, index + 1),
            "data" => test.fetch("data", ""),
            "expected" => normalize_expected(test.fetch("document", "")),
            "fragment" => present(test["document-fragment"]),
            "script_on" => test.key?("script-on"),
            "script_off" => test.key?("script-off")
          }
        end
      end
      tests
    end

    def parse_dat(path)
      tests = []
      data = nil
      key = nil
      File.foreach(path, encoding: "UTF-8") do |line|
        if line.start_with?("#")
          heading = line[1..].strip
          if data && heading == "data"
            # html5lib's TestData drops one newline from the current
            # (last) section, then normaliseOutput drops one more from
            # every section: the blank line before the next #data ends
            # up removed exactly once from the document value.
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

    def present(value)
      return nil if value.nil?

      text = value.strip
      text.empty? ? nil : text
    end

    # html5lib's convertExpected: lines in the .dat start with "| ";
    # the canonical comparison form is the line without that prefix.
    def normalize_expected(document)
      document.lines.map do |line|
        line.start_with?("|") ? line[2..].to_s : line
      end.join
    end
  end
end
