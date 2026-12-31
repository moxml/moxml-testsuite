# frozen_string_literal: true

module Reports
  # Parses html5lib-tests `encoding/*.dat` blocks. Each block is
  # `#data\n<raw bytes>\n#encoding\n<label>`; the suite checks the
  # byte-oriented HTML encoding-sniffing result (BOM > transport >
  # first-1024-byte meta prescan > windows-1252 default).
  module HtmlEncoding
    DEFAULT_CATEGORY = "encoding-sniff"

    module_function

    def manifest(suite_dir)
      tests = []
      Dir.glob(File.join(suite_dir, "*.dat")).sort.each do |path|
        file = File.basename(path)
        parse_dat(path).each_with_index do |test, index|
          tests << {
            "id" => format("%s#%04d", file, index + 1),
            "category" => DEFAULT_CATEGORY,
            "source" => file,
            "data_hex" => test.fetch("data").unpack1("H*"),
            "expected" => test.fetch("encoding").strip.downcase
          }
        end
      end
      tests
    end

    # Binary-safe block reader. Data is the exact bytes between
    # `#data\n` and the `\n#encoding\n` terminator.
    def parse_dat(path)
      raw = File.binread(path)
      tests = []
      raw.scan(/^#data\n(.*?)\n#encoding\n([^\n]+)/mn) do |data, encoding|
        tests << { "data" => data.b, "encoding" => encoding.b }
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
