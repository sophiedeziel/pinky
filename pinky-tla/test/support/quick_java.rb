# frozen_string_literal: true

require "fileutils"
require "shellwords"
require "tmpdir"
require "pinky-tla"

# The Java of this machine, started in about half the time. A test's spec is small, so most of its check is Java that loads
# TLC's classes and compiles them. It runs the same program with the same arguments, and answers the same. SANYTest,
# ExportExampleTest and the broken rules of TLCTest run Java as Pinky does, without this.
#
# Each process that runs tests has one of its own, in a folder that goes with it: nothing is kept for the next one.
module QuickJava
  TLA = Pinky::Internal::TLA

  # The fast compiler only, and one thread to collect garbage: Java has one for each core, and other tests run on these.
  OPTIONS = %w[-XX:TieredStopAtLevel=1 -XX:ParallelGCThreads=1].freeze
  # The first Java that can keep the classes of a run, already read, for the next ones (JEP 350).
  KEEPS_CLASSES = 13

  # Raises NoAnswer when there is no Java, as Java.find does.
  def self.find = @find ||= quick(TLA::Java.find)

  def self.quick(java)
    folder = Dir.mktmpdir("pinky-java")
    mine = Process.pid
    Minitest.after_run { FileUtils.remove_entry(folder) if Process.pid == mine }
    kept = keep_classes(java, folder) if java.version >= KEEPS_CLASSES
    started(java, folder, "java", *kept)
  end

  # A program that starts this Java with these options before its arguments.
  def self.started(java, folder, name, *options)
    file = File.join(folder, name)
    File.write(file, "#!/bin/sh\nexec #{[java.program, *OPTIONS, *options].shelljoin} \"$@\"\n")
    File.chmod(0o755, file)
    java.with(program: file)
  end

  # Checks a small spec once, and keeps the classes that TLC used. Without them, Java only starts slower, so a TLC that doesn't
  # work is left for the tests to report: NoAnswer from here would look like a machine without Java, whose tests are skipped. It is said in one line,
  # as a warning, since rake test shows only those of a file that passes.
  def self.keep_classes(java, folder)
    kept = File.join(folder, "classes.jsa")
    spec = File.join(folder, "Kept.tla")
    config = File.join(folder, "Kept.cfg")
    File.write(spec, "---- MODULE Kept ----\nEXTENDS Integers, Sequences, FiniteSets, TLC\nVARIABLE x\nInit == x = 1\nNext == x' = 3 - x\n====\n")
    File.write(config, "INIT Init\nNEXT Next\n")
    TLA::TLC.new(started(java, folder, "keeping", "-XX:ArchiveClassesAtExit=#{kept}")).check(spec, config:, timeout: 120)
    return "-XX:SharedArchiveFile=#{kept}" if File.file?(kept)

    slow("Java made no file")
  rescue TLA::NoAnswer => e
    slow(e.message.lines(chomp: true).grep_v(/\ANext: /).map(&:strip).join(" "))
  end

  def self.slow(why)
    warn "warning: QuickJava: TLC didn't keep its classes (#{why}), so the tests start Java the slow way."
  end
  private_class_method :started, :keep_classes, :slow
end
