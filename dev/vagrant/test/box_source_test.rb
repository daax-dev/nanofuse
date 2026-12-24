# Checks which box the Vagrantfile selects. Loads it against a stub of the
# Vagrant DSL, so it needs neither Vagrant, a VM nor network access.
#
#   ruby dev/vagrant/test/box_source_test.rb

VAGRANTFILE = File.expand_path("../Vagrantfile", __dir__)
BOX_VARS = %w[VM_BOX VM_BOX_URL VM_BOX_VERSION].freeze
DEFAULT_BOX = "bento/ubuntu-24.04".freeze
LIBVIRT_VERSION = "202508.03.0".freeze

# Records assignments (`x.name = value`) and ignores every other call.
class Settings
  attr_reader :values

  def initialize
    @values = {}
  end

  def method_missing(name, *args)
    @values[name.to_s.chomp("=")] = args.first if name.to_s.end_with?("=")
  end

  def respond_to_missing?(*)
    true
  end
end

class VMSettings < Settings
  attr_reader :overrides

  def initialize
    super
    @overrides = {}
  end

  def provider(name)
    override = StubConfig.new
    yield Settings.new, override
    @overrides[name] = override.vm.values
  end
end

class StubConfig
  attr_reader :vm

  def initialize
    @vm = VMSettings.new
  end
end

module Vagrant
  class << self
    attr_reader :config

    def configure(_version)
      @config = StubConfig.new
      yield @config
    end
  end
end

# Returns the box settings each provider ends up with, for the given variables.
def box_settings(vars)
  (BOX_VARS + %w[NANOFUSE_SRC NANOFUSE_PARALLELS_NESTED NANOFUSE_API_HOST_PORT]).each { |name| ENV.delete(name) }
  vars.each { |name, value| ENV[name] = value }

  stdout = $stdout
  stderr = $stderr
  begin
    $stdout = $stderr = File.open(File::NULL, "w")
    load VAGRANTFILE, true # wrapped, so constants do not leak between cases
  ensure
    $stdout = stdout
    $stderr = stderr
  end

  vm = Vagrant.config.vm
  %w[libvirt parallels].map do |provider|
    effective = vm.values.merge(vm.overrides.fetch(provider))
    [provider, effective.select { |key, _| %w[box box_url box_version].include?(key) }]
  end.to_h
end

failures = 0
check = lambda do |description, vars, expected|
  actual = box_settings(vars)
  if actual == expected
    puts "ok - #{description}"
  else
    failures += 1
    puts "not ok - #{description}\n  expected: #{expected}\n  actual:   #{actual}"
  end
end
both = ->(settings) { { "libvirt" => settings, "parallels" => settings } }
default = {
  "libvirt" => { "box" => DEFAULT_BOX, "box_version" => LIBVIRT_VERSION },
  "parallels" => { "box" => DEFAULT_BOX }
}

check.call("defaults: public box, no URL, version pinned for libvirt only", {}, default)

check.call("empty variables count as unset",
           { "VM_BOX" => "", "VM_BOX_URL" => "", "VM_BOX_VERSION" => "" }, default)

check.call("all three variables are used as given",
           { "VM_BOX" => "x/y", "VM_BOX_URL" => "file:///b.json", "VM_BOX_VERSION" => "1.2.3" },
           both.call("box" => "x/y", "box_url" => "file:///b.json", "box_version" => "1.2.3"))

check.call("VM_BOX_VERSION replaces the libvirt default",
           { "VM_BOX_VERSION" => "1.2.3" },
           both.call("box" => DEFAULT_BOX, "box_version" => "1.2.3"))

# Vagrant rejects a version for a bare .box file, and another box has its own
# version numbers, so the default version must not apply to either.
check.call("no default version with VM_BOX_URL",
           { "VM_BOX_URL" => "file:///b.box" },
           both.call("box" => DEFAULT_BOX, "box_url" => "file:///b.box"))

check.call("no default version with another VM_BOX",
           { "VM_BOX" => "x/y" }, both.call("box" => "x/y"))

abort "#{failures} failed" if failures > 0
