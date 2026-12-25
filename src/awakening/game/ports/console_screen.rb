$ResizeFactor = 1.0
$ResizeFactorMul = 100
$ResizeOffsetX = $ResizeOffsetY = 0
$ResizeFactorSet = true
$AwakeningConsoleSized = false
module AwakeningConsoleScreen
  def pbSetResizeFactor(*_args)
    $ResizeFactor = 1.0
    $ResizeFactorMul = 100
    $ResizeOffsetX = $ResizeOffsetY = 0
    unless $AwakeningConsoleSized
      AwakeningNative::RESIZE.call(DEFAULTSCREENWIDTH, DEFAULTSCREENHEIGHT)
      $AwakeningConsoleSized = true
    end
    Graphics.fullscreen = true unless Graphics.fullscreen
  end
  def setScreenBorderName(*_args); end
end
Object.prepend(AwakeningConsoleScreen)
Kernel.singleton_class.prepend(AwakeningConsoleScreen)
module AwakeningSaveFolder
  def getSaveFolder
    folder = File.expand_path('../userdata/saves', Dir.pwd)
    Dir.mkdir(folder) unless File.directory?(folder)
    folder
  end
  def getSaveFileName(name)
    File.join(getSaveFolder, name)
  end
end
RTP.singleton_class.prepend(AwakeningSaveFolder)
Array.define_method(:first, AwakeningNative::ARRAY_FIRST)
Array.define_method(:last, AwakeningNative::ARRAY_LAST)
String.define_method(:bytesize, AwakeningNative::BYTESIZE)
class StringInput
  def getc
    raise IOError, 'closed stream' if @closed
    value = @string.getbyte(@pos)
    @pos += 1
    @pos += 1 if @pos == @string.bytesize
    value
  end
end
load 'ports/resource_lookup.rb'
load 'ports/font_setup.rb' if defined?(FontInstaller)
