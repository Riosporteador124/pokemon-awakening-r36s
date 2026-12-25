# Actual presented frame deltas, updated once a second only while visible.
# Session state is never saved. R3 starts hidden on every fresh process.
module PortFpsHud
  @visible = false unless instance_variable_defined?(:@visible)
  @held = nil unless instance_variable_defined?(:@held)
  @last_text = nil unless instance_variable_defined?(:@last_text)
  def self.tick
    down = defined?(Input::Controller) && Input::Controller.respond_to?(:pressex?) &&
           Input::Controller.pressex?(8)
    if @held == false && down
      @visible = !@visible
      @last = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @frame = Graphics.frame_count
      @last_text = nil
    end
    @held = !!down
    if @sprite && !@sprite.disposed?
      @sprite.visible = @visible
    end
    return unless @visible
    unless @sprite && !@sprite.disposed?
      @viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
      @viewport.z = 1_000_000
      @sprite = Sprite.new(@viewport)
      @sprite.bitmap = Bitmap.new(136, 26)
      @sprite.x = Graphics.width - 140
      @sprite.y = 4
      @sprite.z = 1
      @sprite.bitmap.font.name = 'DejaVu Sans'
      @sprite.bitmap.font.size = 16
      @sprite.bitmap.font.bold = true
      @sprite.bitmap.font.color = Color.new(128, 255, 144)
      @sprite.bitmap.fill_rect(0, 0, 136, 26, Color.new(0, 0, 0, 210))
      draw_label("FPS .../#{Graphics.frame_rate}")
    end
    @sprite.x = Graphics.width - 140
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    elapsed = now - @last
    return if elapsed < 1
    frames = Graphics.frame_count
    delta = frames - @frame
    fps = delta >= 0 ? delta / elapsed : 0.0
    label = format('FPS %.1f/%d', fps, Graphics.frame_rate)
    if label != @last_text
      @last_text = label
      @sprite.bitmap.clear
      @sprite.bitmap.fill_rect(0, 0, 136, 26, Color.new(0, 0, 0, 210))
      draw_label(label)
    end
    @frame, @last = frames, now
  end
  def self.draw_label(text)
    method = Bitmap.instance_methods.include?(:mkxp_draw_text) ? :mkxp_draw_text : :draw_text
    @sprite.bitmap.send(method, 4, 0, 128, 26, text, 0)
  end
end
module PortFpsGraphics
  def update
    PortFpsHud.tick
    super
  end
end
Graphics.singleton_class.prepend(PortFpsGraphics) unless Graphics.singleton_class.ancestors.include?(PortFpsGraphics)
STDOUT.puts('[ports/fps-hud] initially hidden; R3 toggles measured FPS/limit')
