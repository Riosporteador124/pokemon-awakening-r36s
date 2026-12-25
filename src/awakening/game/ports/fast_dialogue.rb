module AwakeningFastDialogue
  class << self
    attr_accessor :window, :auto_advance, :next_pulse
  end
  self.next_pulse ||= 0
  def self.poll
    unless @ioctl
      api = Win32API.allocate
      api.send(:mkxp_native_initialize, ([ENV['POKEMON_PORT_DIR'] && File.join(ENV['POKEMON_PORT_DIR'], 'runtime/libc.so.6'), '/lib/arm-linux-gnueabihf/libc.so.6', '/usr/lib/arm-linux-gnueabihf/libc.so.6', '/usr/lib32/libc.so.6', '/lib32/libc.so.6', '/lib/libc.so.6'].compact.find { |p| File.file?(p) } || '/lib/arm-linux-gnueabihf/libc.so.6'), 'ioctl', 'ilp', 'i')
      @ioctl = api
      @pads = []
      Dir.glob('/dev/input/event*').each do |path|
        file = File.open(path, 'rb')
        keys = "\0".b * 96
        ret = @ioctl.mkxp_native_call(file.fileno, 0x80604521 - 0x100000000, keys)
        if ret >= 0 && (keys.getbyte(311 / 8) & (1 << (311 % 8))) != 0
          @pads << file
        else
          file.close
        end
      rescue SystemCallError
      end
      STDOUT.puts("[awakening/r1] native evdev reader: #{@pads.length} pads")
    end
    @held = @pads.any? do |file|
      @keys ||= "\0".b * 96
      keys = @keys
      @ioctl.mkxp_native_call(file.fileno, 0x80604518 - 0x100000000, keys) >= 0 &&
        (keys.getbyte(311 / 8) & (1 << (311 % 8))) != 0
    end
    @held ||= AwakeningProbe.press?(18) if ENV['AWAKENING_PROBE'] == '1' && defined?(AwakeningProbe)
    if ENV['AWAKENING_DIAGNOSTIC'] == '1' && @held != @previous_held
      STDOUT.puts('[awakening/r1] held=' + @held.to_s)
      @previous_held = @held
    end
  rescue StandardError => error
    STDOUT.puts("[awakening/r1] reader fallback: #{error.class}: #{error.message}") unless @reported_error
    @reported_error = true
    @held = Input.press?(18)
  end
  def self.held?; !!@held; end
end
module AwakeningFastMessages
  def pbBatteryLow?
    AwakeningPowerMonitor.low?
  end
  def pbMessageDisplay(window, message, letterbyletter = true, command = nil, &block)
    previous = [AwakeningFastDialogue.window, AwakeningFastDialogue.auto_advance]
    AwakeningFastDialogue.window = window
    AwakeningFastDialogue.auto_advance = command.nil? && !message.to_s.match?(/\\ch\[/i)
    super(window, message, letterbyletter, command, &block)
  ensure
    AwakeningFastDialogue.window, AwakeningFastDialogue.auto_advance = previous if previous
  end
end
module AwakeningPowerMonitor
  def self.low?
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    return @low if @next_check && now < @next_check
    @next_check = now + 15
    @battery ||= Dir.glob('/sys/class/power_supply/*').find do |folder|
      File.file?(folder + '/type') && File.read(folder + '/type').strip == 'Battery'
    end
    @low = false
    if @battery && File.file?(@battery + '/capacity')
      capacity = Integer(File.read(@battery + '/capacity').strip) rescue nil
      status = File.file?(@battery + '/status') ? File.read(@battery + '/status').strip : ''
      @low = capacity && capacity < 3 && status != 'Charging' && status != 'Full'
    end
    !!@low
  rescue SystemCallError
    false
  end
end
module AwakeningFastTextWindow
  def update
    if AwakeningFastDialogue.window.equal?(self) && AwakeningFastDialogue.held?
      @awakening_restore_speed = textspeed if !@awakening_fast_text || textspeed != -8
      @awakening_fast_text = true
      self.textspeed = -8 if textspeed != -8
      self.waitcount = 0
    elsif @awakening_fast_text
      self.textspeed = @awakening_restore_speed
      @awakening_fast_text = false
    end
    super
  end
end
module AwakeningFastConfirm
  def update
    result = super
    AwakeningFastDialogue.poll
    result
  end
  def trigger?(button)
    window = AwakeningFastDialogue.window
    if button == Input::C && window && AwakeningFastDialogue.auto_advance && AwakeningFastDialogue.held? &&
       (!window.busy? || window.pausing?)
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      if now >= AwakeningFastDialogue.next_pulse
        AwakeningFastDialogue.next_pulse = now + 0.18
        return true
      end
    end
    super
  end
end
module AwakeningFastMovement
  def update_move
    return super unless AwakeningFastDialogue.held?
    return super if @move_route_forcing || ($game_temp && ($game_temp.in_menu || $game_temp.message_window_showing))
    return super if defined?(pbMapInterpreterRunning?) && pbMapInterpreterRunning?
    previous_speed = @move_speed
    @move_speed = [previous_speed + 1, 8].min
    begin
      super
    ensure
      @move_speed = previous_speed
    end
  end
end
Kernel.singleton_class.prepend(AwakeningFastMessages)
Object.prepend(AwakeningFastMessages)
Window_AdvancedTextPokemon.prepend(AwakeningFastTextWindow)
Input.singleton_class.prepend(AwakeningFastConfirm)
Game_Player.prepend(AwakeningFastMovement)
STDOUT.puts('[awakening/fast-text] hold R1 for fast dialogue and 2x walking; choices use normal confirmation')
