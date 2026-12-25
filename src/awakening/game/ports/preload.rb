$stdout.sync = true
$stderr.sync = true
$MKXP = true
$TEST = $DEBUG = false
ENV['TEMP'] ||= '/tmp'
module AwakeningNative
  BYTESIZE = String.instance_method(:bytesize)
  ARRAY_FIRST = Array.instance_method(:first)
  ARRAY_LAST = Array.instance_method(:last)
  INPUT = [:update, :press?, :trigger?, :repeat?, :dir4, :dir8, :pressex?, :triggerex?, :repeatex?, :releaseex?, :release?].each_with_object({}) do |name, out|
    out[name] = Input.method(name) if Input.respond_to?(name)
  end
  SNAPSHOT = Graphics.method(:snap_to_bitmap)
  RESIZE = Graphics.method(:resize_screen)
end
load 'ports/ruby_classic_wrap.rb'
load 'ports/win32_wrap.rb'
unless Thread.respond_to?(:critical)
  class << Thread
    attr_accessor :critical
  end
  Thread.critical = false
end
class Array
  def nitems; count { |entry| !entry.nil? }; end unless method_defined?(:nitems)
end
class String
  alias each each_line unless method_defined?(:each)
end
STDOUT.puts("[awakening/runtime] Ruby #{RUBY_VERSION}; native input captured")
if ENV['AWAKENING_SYNTAX_AUDIT'] == '1'
  errors = []
  load_data('Data/Scripts.rxdata').each do |row|
    begin
      RubyVM::InstructionSequence.compile(Zlib::Inflate.inflate(row[2]).force_encoding('UTF-8'), row[1])
    rescue SyntaxError => error
      errors << "#{row[1]}: #{error.message}"
    end
  end
  errors.each { |line| STDERR.puts('[awakening/syntax] ' + line) }
  STDOUT.puts("[awakening/syntax] checked all scripts; errors=#{errors.length}")
  exit(errors.empty? ? 0 : 1)
end
at_exit do
  if $! && !$!.is_a?(SystemExit)
    STDERR.puts("[awakening/error] #{$!.class}: #{$!.message}")
    STDERR.puts($!.backtrace)
  end
end
