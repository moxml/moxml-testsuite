# frozen_string_literal: true

require "digest"
require "fileutils"
require "open3"

module Reports
  # Downloads, verifies and extracts the pinned external suites into a
  # git-ignored cache directory. Suite files are never committed.
  class Cache
    def initialize(config, cache_dir)
      @config = config
      @cache_dir = cache_dir
    end

    # Returns the absolute path of the suite's extracted root directory.
    def ensure(suite_id)
      entry = @config.fetch("suites").fetch(suite_id)
      dir = File.join(@cache_dir, suite_id)
      suite_dir = File.expand_path(entry.dig("extract", "dir") || ".", dir)
      marker = File.join(dir, ".source.sha256")

      return suite_dir if cached?(marker, entry["sha256"], suite_dir)

      FileUtils.mkdir_p(@cache_dir)
      archive = File.join(@cache_dir, "#{suite_id}.tar.gz")
      fetch_archive(entry["url"], archive, entry["sha256"])
      extract(archive, dir, entry.dig("extract", "strip_components").to_i)
      File.write(marker, "#{entry["sha256"]}\n")

      unless File.directory?(suite_dir)
        raise "suite #{suite_id} extracted without expected directory #{suite_dir}"
      end

      suite_dir
    end

    private

    def cached?(marker, sha256, suite_dir)
      File.file?(marker) &&
        File.read(marker).strip == sha256 &&
        File.directory?(suite_dir)
    end

    def fetch_archive(url, archive, sha256)
      return if File.file?(archive) && Digest::SHA256.file(archive).hexdigest == sha256

      FileUtils.rm_f(archive)
      _out, err, status = Open3.capture3(
        "curl", "-fsSL", "--retry", "3", "-o", archive, url
      )
      unless status.success?
        raise "failed to download #{url}: #{err.strip}"
      end

      actual = Digest::SHA256.file(archive).hexdigest
      return if actual == sha256

      FileUtils.rm_f(archive)
      raise "sha256 mismatch for #{url}: expected #{sha256}, got #{actual}"
    end

    def extract(archive, dir, strip_components)
      FileUtils.rm_rf(dir)
      FileUtils.mkdir_p(dir)
      cmd = ["tar", "-xzf", archive, "-C", dir]
      cmd += ["--strip-components", strip_components.to_s] if strip_components.positive?
      _out, err, status = Open3.capture3(*cmd)
      raise "failed to extract #{archive}: #{err.strip}" unless status.success?
    end
  end
end
