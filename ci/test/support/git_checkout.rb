# frozen_string_literal: true

require "fileutils"
require "open3"

# Real git repositories for the tests of the line's scripts: a `work` clone where the test commits, a
# bare `origin` it pushes to, and the shallow checkout CI makes of a branch of it. The including
# test sets @dir (a temporary directory) and removes it.
module GitCheckout
  IDENTITY = %w[-c user.email=ci@example.com -c user.name=CI].freeze

  def git(dir, *args)
    out, status = Open3.capture2e("git", *IDENTITY, *args, chdir: dir)
    raise "git #{args.join(' ')}: #{out}" unless status.success?

    out.strip
  end

  def work = File.join(@dir, "work")
  def origin = File.join(@dir, "origin.git")

  # `work` on the default branch release/3 with these files uncommitted, and an empty `origin`.
  def init_work(files = {})
    git(@dir, "init", "--quiet", "-b", "release/3", work)
    git(@dir, "init", "--quiet", "--bare", "-b", "release/3", origin)
    files.each { |name, content| File.write(File.join(work, name), content) }
  end

  # Commits the coverage floor (nil: no floor file) on the branch `work` is on and pushes the
  # branch; returns the commit.
  def push_floor(floor)
    path = File.join(work, ".coverage-floor.yml")
    floor ? File.write(path, floor) : FileUtils.rm_f(path)
    File.write(File.join(work, "app-#{rand}.rb"), "")
    git(work, "add", "-A")
    git(work, "commit", "--quiet", "-m", "change")
    git(work, "push", "--quiet", "--force", origin, "HEAD")
    git(work, "rev-parse", "HEAD")
  end

  # A depth-1 clone of a branch's tip, as GitHub's checkout and a shallow GitLab clone leave it.
  def ci_checkout(branch: "release/3")
    ci = File.join(@dir, "ci")
    FileUtils.rm_rf(ci)
    git(@dir, "clone", "--quiet", "--depth", "1", "--branch", branch, "file://#{origin}", ci)
    ci
  end
end
