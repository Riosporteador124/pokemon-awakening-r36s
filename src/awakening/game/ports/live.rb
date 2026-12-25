module AwakeningLive
  @ticks = @frames = 0
  @last = @previous = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  @gaps = []
  ALLOWED = %w[performance.rb controls.rb recovery.rb diagnostic.rb].freeze
  def self.tick
    @ticks += 1
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @gaps << (now-@previous)*1000
    @previous = now
    if now-@last >= 5
      sorted = @gaps.sort
      scene = defined?($scene) && $scene ? $scene.class.name : 'startup'
      map = defined?($game_map) && $game_map ? $game_map.map_id : nil
      xy = defined?($game_player) && $game_player ? [$game_player.x,$game_player.y] : nil
      STDOUT.puts('[awakening/performance] fps=%.2f scene=%s map=%s player=%s p95_ms=%.2f max_gap_ms=%.2f over100=%d' %
        [(@ticks-@frames)/(now-@last),scene,map,xy.inspect,sorted[(sorted.length*0.95).floor] || 0,sorted.last || 0,@gaps.count { |gap| gap>100 }])
      @gaps.clear;@last=now;@frames=@ticks
    end
    return unless @ticks % 20 == 0
    if File.file?('ports/capture.req')
      File.delete('ports/capture.req')
      bitmap=Graphics.snap_to_bitmap
      bitmap.to_file('ports/capture.png');bitmap.dispose
    end
    if File.file?('ports/hotreload.request')
      names=File.read('ports/hotreload.request').lines.map(&:strip).reject(&:empty?)
      File.delete('ports/hotreload.request')
      begin
        raise 'Unsupported live patch' unless names.all? { |n| ALLOWED.include?(n) }
        names.each { |n| RubyVM::InstructionSequence.compile(File.read('ports/'+n),n) }
        names.each { |n| load 'ports/'+n }
        File.write('ports/hotreload.status','OK '+names.join(',')+"\n")
      rescue StandardError,SyntaxError,LoadError => error
        File.write('ports/hotreload.status','ERROR '+error.full_message)
        STDERR.puts('[awakening/live] '+error.full_message)
      end
    end
  end
end
module AwakeningMetrics
  def update
    result=super
    AwakeningLive.tick
    result
  end
end
Graphics.singleton_class.prepend(AwakeningMetrics) unless Graphics.singleton_class.ancestors.include?(AwakeningMetrics)
STDOUT.puts('[awakening/live] measured frames, capture and frame-boundary patches enabled')
