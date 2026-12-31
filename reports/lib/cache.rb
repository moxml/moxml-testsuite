# frozen_string_literal: true

require "digest"
require "fileutils"
require "open3"

module Reports
  # Downloads, verifies and extracts the pinned external suites into a
  # git-ignored cache directory. Suite files are never committed.
  #
  # Two fetch modes are supported:
  #   - tarball (default): `url` + `sha256`, extracted at
  #     `extract.strip_components`;
  #   - sparse git clone (`fetch.type == "git"`): `url` + `commit` +
  #     `fetch.paths`, verified by the pinned commit and (when present)
  #     a `content_sha256` digest over the checked-out files.
  #
  # Network, verification and extraction failures raise UnavailableError
  # so the harness can record the suite as skipped with a reason instead
  # of aborting the whole report.
  class Cache
    class UnavailableError < StandardError; end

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
      pin = pin_string(entry)

      return suite_dir if cached?(marker, pin, suite_dir)

      FileUtils.mkdir_p(@cache_dir)
      if git_fetch?(entry)
        fetch_git(entry, dir)
      else
        archive = File.join(@cache_dir, "#{suite_id}.tar.gz")
        fetch_archive(entry["url"], archive, entry["sha256"])
        extract(suite_id, archive, dir, entry.dig("extract", "strip_components").to_i)
      end
      File.write(marker, "#{pin}\n")

      unless File.directory?(suite_dir)
        raise "suite #{suite_id} extracted without expected directory #{suite_dir}"
      end

      suite_dir
    end

    private

    def pin_string(entry)
      if git_fetch?(entry)
        "#{entry.fetch("commit")}:#{entry["content_sha256"]}"
      else
        entry.fetch("sha256")
      end
    end

    def cached?(marker, pin, suite_dir)
      File.file?(marker) &&
        File.read(marker).strip == pin &&
        File.directory?(suite_dir)
    end

    def git_fetch?(entry)
      entry.dig("fetch", "type") == "git"
    end

    def fetch_archive(url, archive, sha256)
      return if File.file?(archive) && Digest::SHA256.file(archive).hexdigest == sha256

      FileUtils.rm_f(archive)
      _out, err, status = Open3.capture3(
        "curl", "-fsSL", "--retry", "3", "-o", archive, url
      )
      unless status.success?
        raise UnavailableError, "failed to download #{url}: #{err.strip}"
      end

      actual = Digest::SHA256.file(archive).hexdigest
      return if actual == sha256

      FileUtils.rm_f(archive)
      raise UnavailableError,
            "sha256 mismatch for #{url}: expected #{sha256}, got #{actual}"
    end

    def extract(suite_id, archive, dir, strip_components)
      FileUtils.rm_rf(dir)
      FileUtils.mkdir_p(dir)
      cmd = ["tar", "-xzf", archive, "-C", dir]
      cmd += ["--strip-components", strip_components.to_s] if strip_components.positive?
      _out, err, status = Open3.capture3(*cmd)
      unless status.success?
        raise UnavailableError, "failed to extract #{suite_id} archive: #{err.strip}"
      end
    end

    def fetch_git(entry, dir)
      commit = entry.fetch("commit")
      paths = Array(entry.dig("fetch", "paths"))
      FileUtils.rm_rf(dir)
      FileUtils.mkdir_p(dir)
      if entry.dig("fetch", "depth")
        fetch_git_shallow(entry, dir, commit, paths)
      else
        run_git(entry, nil, "clone", "--quiet", "--no-checkout", "--filter=blob:none",
                entry.fetch("url"), dir)
        run_git(entry, dir, "sparse-checkout", "set", "--cone", *paths) unless paths.empty?
        run_git(entry, dir, "checkout", "--quiet", commit)
      end
      verify_content!(entry, dir, paths)
    end

    # Shallow fetch of one exact commit, for very large repositories
    # (web-platform-tests) where a history clone is impractical.
    def fetch_git_shallow(entry, dir, commit, paths)
      depth = entry.dig("fetch", "depth").to_s
      run_git(entry, nil, "init", "--quiet", dir)
      run_git(entry, dir, "remote", "add", "origin", entry.fetch("url"))
      run_git(entry, dir, "fetch", "--quiet", "--depth", depth,
              "--filter=blob:none", "origin", commit)
      run_git(entry, dir, "sparse-checkout", "set", "--cone", *paths) unless paths.empty?
      run_git(entry, dir, "checkout", "--quiet", "FETCH_HEAD")
    end

    def run_git(entry, dir, *args)
      cmd = ["git"]
      cmd += ["-C", dir] if dir
      cmd += args
      _out, err, status = Open3.capture3(*cmd)
      return if status.success?

      raise UnavailableError,
            "git #{args.first} failed for #{entry["url"]}: #{err.strip}"
    end

    def verify_content!(entry, dir, paths)
      expected = entry["content_sha256"]
      return if expected.nil?

      actual = content_digest(dir, paths)
      return if actual == expected

      raise UnavailableError,
            "content sha256 mismatch for #{entry["url"]}@#{entry["commit"]}: " \
            "expected #{expected}, got #{actual}"
    end

    # Digest of the checked-out files under the configured paths:
    # sha256 over sorted "relative-path NUL file-sha256 newline" lines,
    # paths taken relative to each configured root.
    def content_digest(dir, paths)
      entries = []
      paths.each do |root_rel|
        root = File.join(dir, root_rel)
        Dir.glob(File.join(root, "**", "*"), File::FNM_DOTMATCH).each do |path|
          next unless File.file?(path)

          entries << [path.delete_prefix("#{root}/"), Digest::SHA256.file(path).hexdigest]
        end
      end
      digest = Digest::SHA256.new
      entries.sort.each { |rel, sha| digest.update("#{rel}\0#{sha}\n") }
      digest.hexdigest
    end
  end
end
