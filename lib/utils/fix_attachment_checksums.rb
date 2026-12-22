#!/usr/bin/env ruby
# Repairs attachments whose bytes don't match the checksum recorded in their
# YAML file, when the only difference is one trailing newline.
#
# Why: Arquivo once exported attachments with `io.puts content` instead of
# `io.print content`, which appended "\n" to every file it wrote. The YAML next
# to each attachment still records the checksum of the original bytes, so
# importing such a notebook fails with ActiveStorage::IntegrityError.
#
# For every files/file-*.yaml under the notebook folder, this script compares
# the recorded MD5 checksum with the attachment's. On a mismatch it copies the
# attachment into a temporary folder under /tmp, removes the final byte if it
# is "\n", and recomputes the checksum. If that matches, the repaired copy
# replaces the attachment (unless --dry-run). Anything else is reported and
# left alone. It never runs git; review and commit the changes yourself.
#
# Runs with plain Ruby (2.6+), without Rails or ActiveSupport:
#
#   ruby lib/utils/fix_attachment_checksums.rb [--dry-run] NOTEBOOK_FOLDER
#
# Exits with status 1 if any attachment is still mismatched or missing.

require "digest"
require "fileutils"
require "optparse"
require "psych"
require "tmpdir"

class AttachmentChecksumFixer
  CHUNK_SIZE = 5 * 1024 * 1024

  attr_reader :notebook_path, :dry_run, :tmpdir, :counts

  def initialize(notebook_path, dry_run:)
    @notebook_path = File.expand_path(notebook_path)
    @dry_run = dry_run
    @counts = Hash.new(0)
  end

  def run
    yaml_paths = Dir.glob(File.join(notebook_path, "**", "files", "file-*.yaml")).sort
    @tmpdir = Dir.mktmpdir("arquivo-checksums-", "/tmp")

    puts "#{dry_run ? "DRY RUN: " : ""}checking #{yaml_paths.size} attachments under #{notebook_path}"
    puts

    yaml_paths.each { |yaml_path| check(yaml_path) }

    puts
    puts "ok: #{counts[:ok]}, #{dry_run ? "would fix" : "fixed"}: #{counts[:fixed]}, " \
         "still mismatched: #{counts[:mismatched]}, missing: #{counts[:missing]}, " \
         "unreadable yaml: #{counts[:unreadable]}"
    if Dir.empty?(tmpdir)
      Dir.rmdir(tmpdir)
    else
      puts "copies of mismatched attachments are in #{tmpdir}"
    end

    counts[:mismatched] + counts[:missing] + counts[:unreadable] == 0
  end

  private

  def check(yaml_path)
    attributes = scalar_attributes(yaml_path)
    filename = attributes["filename"]
    expected = attributes["checksum"]
    if filename.nil? || expected.nil? || filename.include?("/")
      report(:unreadable, yaml_path, "no usable filename or checksum")
      return
    end

    attachment_path = File.join(File.dirname(yaml_path), filename)
    unless File.file?(attachment_path)
      report(:missing, attachment_path)
      return
    end

    if checksum(attachment_path) == expected
      counts[:ok] += 1
      return
    end

    copy_path = File.join(tmpdir, relative(attachment_path))
    FileUtils.mkdir_p(File.dirname(copy_path))
    FileUtils.cp(attachment_path, copy_path)

    unless last_byte(copy_path) == "\n"
      report(:mismatched, attachment_path, "doesn't end in a newline")
      return
    end

    File.truncate(copy_path, File.size(copy_path) - 1)
    unless checksum(copy_path) == expected
      report(:mismatched, attachment_path, "still mismatched without its trailing newline")
      return
    end

    FileUtils.cp(copy_path, attachment_path) unless dry_run
    report(:fixed, attachment_path, "trailing newline")
  end

  # The YAML files contain Ruby objects tagged with ActiveSupport classes
  # (TimeWithZone, HashWithIndifferentAccess) that plain Ruby can't load.
  # Reading the parse tree instead gets the top-level scalar values without
  # instantiating anything.
  def scalar_attributes(yaml_path)
    mapping = Psych.parse_file(yaml_path).root
    return {} unless mapping.is_a?(Psych::Nodes::Mapping)

    mapping.children.each_slice(2).each_with_object({}) do |(key, value), attributes|
      next unless key.is_a?(Psych::Nodes::Scalar) && value.is_a?(Psych::Nodes::Scalar)

      attributes[key.value] = value.value
    end
  rescue Psych::SyntaxError
    {}
  end

  # The same digest ActiveStorage records: MD5, base64-encoded.
  def checksum(path)
    digest = Digest::MD5.new
    File.open(path, "rb") do |io|
      while (chunk = io.read(CHUNK_SIZE))
        digest << chunk
      end
    end
    digest.base64digest
  end

  def last_byte(path)
    return nil if File.zero?(path)

    File.open(path, "rb") do |io|
      io.seek(-1, IO::SEEK_END)
      io.read(1)
    end
  end

  def relative(path)
    path.delete_prefix(notebook_path).delete_prefix("/")
  end

  def report(kind, path, detail = nil)
    counts[kind] += 1
    label = kind == :fixed && dry_run ? "WOULD FIX" : kind.to_s.upcase
    puts "#{label.ljust(10)} #{relative(path)}#{detail ? " (#{detail})" : ""}"
  end
end

if $PROGRAM_NAME == __FILE__
  dry_run = false
  parser = OptionParser.new do |opts|
    opts.banner = "Usage: ruby #{$PROGRAM_NAME} [--dry-run] NOTEBOOK_FOLDER"
    opts.on("--dry-run", "Report what would change without modifying the notebook") { dry_run = true }
  end
  parser.parse!

  if ARGV.size != 1 || !File.directory?(ARGV.first)
    warn parser.banner
    exit 2
  end

  exit(AttachmentChecksumFixer.new(ARGV.first, dry_run: dry_run).run ? 0 : 1)
end
