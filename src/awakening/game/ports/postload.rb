# Run after Awakening has defined its Win32 input, graphics and screen wrappers.
String.define_method(:bytesize, AwakeningNative::BYTESIZE)
Array.define_method(:first, AwakeningNative::ARRAY_FIRST)
Array.define_method(:last, AwakeningNative::ARRAY_LAST)
AwakeningNative::INPUT.each do |name, original|
  Input.singleton_class.define_method(name) { |*args| original.call(*args) }
end
{DOWN: 2, LEFT: 4, RIGHT: 6, UP: 8, A: 11, B: 12, C: 13,
 X: 14, Y: 15, Z: 16, L: 17, R: 18, SHIFT: 21, CTRL: 22, ALT: 23}.each do |name, value|
  Input.send(:remove_const, name) if Input.const_defined?(name, false)
  Input.const_set(name, value)
end
Graphics.singleton_class.define_method(:snap_to_bitmap) { AwakeningNative::SNAPSHOT.call }
def pbSameThread(*_args); true; end
def pbTurbo; end
Graphics.frame_rate = (ENV['POKEMON_TARGET_FPS'] || '60').to_i
pbSetResizeFactor
class Tilemap
  attr_accessor :terrain_tags unless method_defined?(:terrain_tags)
end
module AwakeningNativeTilemap
  def updateClass
    setClass(SynchronizedTilemap) unless @tilemap.is_a?(SynchronizedTilemap)
  end
end
TilemapLoader.prepend(AwakeningNativeTilemap)
load 'ports/native_autotiles.rb'
load 'ports/font_setup.rb' if defined?(FontInstaller)
load 'ports/text_cache.rb'
load 'ports/text_batch.rb'
load 'ports/formatted_batch.rb'
load 'ports/options_cache.rb'
load 'ports/command_cache.rb'
load 'ports/fps_hud.rb'
load 'ports/frame_opt.rb'
load 'ports/fast_dialogue.rb'
load 'ports/pad_names.rb'
load 'ports/audio_route.rb'
STDOUT.puts('[awakening/console] native SDL controls; native XP tilemap; fullscreen 4:3; measured FPS; saves in userdata/saves')
load 'ports/live.rb' if ENV['AWAKENING_DIAGNOSTIC'] == '1' || ENV['PORT_DIAGNOSTIC'] == '1'