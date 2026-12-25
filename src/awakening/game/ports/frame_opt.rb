# Shared 60 FPS unlock, cursor suppression, safe off-screen event/sprite/shadow
# culling, and Ruby 3.1 anti-stutter transition GC pacing across all 12 mkxp-z
# Pokemon/Poketale ports. Keeps all caches in module-level state so saves contain
# zero extra ivars.
module PortFrameOpt
  @last_gc = 0.0
  def self.target_fps
    val = (ENV['POKEMON_TARGET_FPS'] || '60').to_i
    val = 60 if val < 20 || val > 120
    val
  end
  def self.apply_rate
    t = target_fps
    Graphics.frame_rate = t if Graphics.frame_rate != t
  end
  def self.hide_cursor!
    return if ENV['POKEMON_SHOW_CURSOR'] == '1'
    Graphics.show_cursor = false if Graphics.respond_to?(:show_cursor=)
  rescue StandardError
  end
  def self.maybe_transition_gc
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    return if now - @last_gc < 4.0
    @last_gc = now
    GC.start(full_mark: false, immediate_sweep: true)
  rescue StandardError
  end
end

module PortCursorGuard
  def show_cursor=(val)
    return super(false) unless ENV['POKEMON_SHOW_CURSOR'] == '1'
    super(val)
  end
end

module PortTransitionGc
  def transition(*args)
    PortFrameOpt.hide_cursor!
    PortFrameOpt.maybe_transition_gc
    super
  end
end

# External culling state (zero extra ivars on Game_Map / Game_Event so Marshal
# save files across PE v16-v21 remain 100% clean).
module PortCullState
  @always = {}.compare_by_identity
  @active = {}.compare_by_identity
  @bounds = {}.compare_by_identity
  @sub_x = nil
  @sub_y = nil

  def self.update_bounds(map)
    sx = (@sub_x ||= (defined?(Game_Map::X_SUBPIXELS) ? Game_Map::X_SUBPIXELS : 4))
    sy = (@sub_y ||= (defined?(Game_Map::Y_SUBPIXELS) ? Game_Map::Y_SUBPIXELS : 4))
    mx = 128 * sx
    my = 128 * sy
    dx = map.display_x
    dy = map.display_y
    b = @bounds[map]
    unless b
      @bounds.clear if @bounds.length >= 16
      b = @bounds[map] = [0, 0, 0, 0]
    end
    b[0] = dx - mx
    b[1] = dx + Graphics.width * sx + mx
    b[2] = dy - my
    b[3] = dy + Graphics.height * sy + my
    b
  end

  def self.bounds_for(map)
    @bounds[map] || update_bounds(map)
  end

  def self.always_update?(ev)
    val = @always[ev]
    return val unless val.nil?
    @always.clear if @always.length >= 1024
    raw = ev.instance_variable_get(:@event)
    name = raw && raw.name
    @always[ev] = !!(name && name.match?(/update/i))
  end

  def self.mark_active(ev)
    @active.clear if @active.length >= 1024
    @active[ev] = true
  end

  def self.consume_exit_grace?(ev)
    return false unless @active.delete(ev)
    true
  end

  def self.reset_map
    @always.clear
    @active.clear
    @bounds.clear
  end
end

# PE v20/v21: Fix Game_Event#should_update? infinite-stick bug and hoist integer
# viewport bounds once per Game_Map#update (preserves autorun, parallel, moving,
# jumping, scripted, and `update`-named events identically).
if defined?(Game_Map) && defined?(Game_Event) && Game_Event.method_defined?(:should_update?)
  Game_Event.class_eval { attr_reader :to_update } unless Game_Event.method_defined?(:to_update)

  module PortMapBoundsPrecompute
    def setup(*args)
      PortCullState.reset_map
      super
    end
    def update(*args)
      PortCullState.update_bounds(self)
      super
    end
  end
  Game_Map.prepend(PortMapBoundsPrecompute) unless Game_Map.ancestors.include?(PortMapBoundsPrecompute)

  module PortFastEventCulling
    def should_update?(recalc = false)
      return @to_update unless recalc
      if @trigger == 3 || @trigger == 4 || @move_route_forcing || @moveto_happened ||
         @need_refresh || @starting || moving? || jumping? || (@interpreter && @interpreter.running?)
        PortCullState.mark_active(self)
        return true
      end
      if PortCullState.always_update?(self)
        PortCullState.mark_active(self)
        return true
      end
      m = @map
      if m
        b = PortCullState.bounds_for(m)
        rx = @real_x
        ry = @real_y
        if rx >= b[0] && rx <= b[1] && ry >= b[2] && ry <= b[3]
          PortCullState.mark_active(self)
          return true
        end
      end
      return true if PortCullState.consume_exit_grace?(self)
      false
    end
  end
  Game_Event.prepend(PortFastEventCulling) unless Game_Event.ancestors.include?(PortFastEventCulling)

  # Fast culled sprite skip for PE v20/v21 ports without dedicated sprite_performance.rb
  if defined?(Sprite_Character) && !defined?(AnilGroundCache) && !defined?(FronteraGroundCache)
    module PortFastCulledSprites
      def update(*args)
        ch = @character
        if ch.is_a?(Game_Event) && !ch.to_update
          unless @port_culled_hidden
            self.visible = false if self.visible
            @reflection.visible = false if @reflection && @reflection.visible
            @port_culled_hidden = true
          end
          return
        end
        @port_culled_hidden = false
        super
      end
    end
    Sprite_Character.prepend(PortFastCulledSprites) unless Sprite_Character.ancestors.include?(PortFastCulledSprites)
  end
elsif defined?(Game_Event) && defined?(Sprite_Character)
  # Classic PE v16-v18: keep Game_Event#update untouched, skip invisible/off-screen
  # sprite graphic updates when an idle event is > 160 px (5 tiles) outside viewport.
  module PortClassicOffscreenSprites
    def update(*args)
      ch = @character
      if ch.is_a?(Game_Event) && ch.animation_id == 0 &&
         !@reflection && (!@ombrelist || @ombrelist.empty?)
        # Blank event page with no sprite pixels -> skip immediately
        if ch.tile_id == 0 && ch.character_name == '' &&
           @character_name == '' && !@charbitmap
          self.visible = false if self.visible
          return
        end
        if ch.respond_to?(:screen_x) && !ch.moving? && !ch.jumping?
          sx = ch.screen_x
          sy = ch.screen_y
          if sx < -160 || sx > Graphics.width + 160 || sy < -160 || sy > Graphics.height + 160
            unless @port_culled_hidden
              self.visible = false if self.visible
              @port_culled_hidden = true
            end
            return
          end
        end
      end
      @port_culled_hidden = false
      super
    end
  end
  Sprite_Character.prepend(PortClassicOffscreenSprites) unless Sprite_Character.ancestors.include?(PortClassicOffscreenSprites)
end

# Fix KleinStudio Overworld Shadows (ShadowSprite#update) 20+ ms/frame bottleneck
# across classic PE v16-v18 ports (Titan, Iberia, Pokemon Z, Bizarre, Poketale, etc.):
# Original ShadowSprite calls pbEventCommentInput(@event,0,"NoShadow"), bush_depth,
# and 14 C++ sprite setters on ALL events every frame even when invisible/off-screen!
if defined?(ShadowSprite) && ShadowSprite.method_defined?(:update) &&
   !defined?(OpaloShadowPerformance) && !defined?(GadirShadowPerformance)
  module PortFastKleinShadow
    def update
      return if @disposed
      if @rsprite.disposed?
        dispose
        return
      end
      unless @rsprite.visible
        @sprite.visible = false if @sprite.visible
        return
      end
      sx = @rsprite.x
      sy = @rsprite.y
      if @viewport
        sx += @viewport.rect.x - @viewport.ox
        sy += @viewport.rect.y - @viewport.oy
      end
      if sx < -128 || sy < -128 || sx > Graphics.width + 128 || sy > Graphics.height + 128
        @sprite.visible = false if @sprite.visible
        return
      end
      if @event == $game_player
        shown = @event.bush_depth <= 0 && (!@map || @map.id == $game_map.id) && !($PokemonGlobal && $PokemonGlobal.surfing)
      else
        cname = @event.character_name
        if cname == '' || cname == 'nil'
          @sprite.visible = false if @sprite.visible
          return
        end
        name = @deventname.nil? ? @event.name : @deventname
        list = @event.respond_to?(:list) ? @event.list : nil
        if !@port_sh_checked || !@port_sh_list.equal?(list) || @port_sh_name != name
          @port_sh_list = list
          @port_sh_name = name
          no_sh = respond_to?(:checkNoShadowNames) ? checkNoShadowNames(name) : false
          no_sh ||= !!(defined?(pbEventCommentInput) && pbEventCommentInput(@event, 0, 'NoShadow'))
          @port_sh_no = no_sh
          @port_sh_checked = true
        end
        shown = !@port_sh_no && @event.bush_depth <= 0
      end
      @sprite.visible = shown if @sprite.visible != shown
      return unless shown
      character = @rsprite.character
      rect = @rsprite.src_rect
      width = rect.width
      x = (character.real_x - character.map.display_x) / 4
      x -= 18 if width != 32
      y = (character.real_y - character.map.display_y - 10) / 4 + Game_Map::TILEHEIGHT
      nx = x + width / 2
      @sprite.x = nx if @sprite.x != nx
      @sprite.y = y if @sprite.y != y
      unless @port_sh_origin
        bmp = @sprite.bitmap
        if bmp
          @sprite.ox = bmp.width / 2
          @sprite.oy = bmp.height / 2 + bmp.height / 4
          @port_sh_origin = true
        end
      end
      nz = @rsprite.z - 1
      @sprite.z = nz if @sprite.z != nz
      nop = @event.opacity / 2
      @sprite.opacity = nop if @sprite.opacity != nop
    end
  end
  ShadowSprite.prepend(PortFastKleinShadow) unless ShadowSprite.ancestors.include?(PortFastKleinShadow)
  STDOUT.puts('[ports/shadows] KleinStudio ShadowSprite cached & culled; visual parity preserved')
end

# Fix classic PE v16-v18 ReflectedSprite#update 10-14 ms/frame bottleneck across
# all 8 classic Pokemon/Poketale ports: Spriteset_Map runs ReflectedSprite#update
# on ALL map events (zero range culling!), calling map.terrain_tag in a loop on
# every off-screen and dry-land event every frame. Cull invisible/off-screen
# reflections and cache dry-land no-water checks per event position (re-verified
# every 60 frames in case a script modifies tiles dynamically).
if defined?(ReflectedSprite) && ReflectedSprite.method_defined?(:update)
  module PortFastReflectedSprite
    def update
      return if disposed?
      rs = @rsprite
      if !@visible || !rs || rs.disposed? || !rs.visible
        if @sprite
          @sprite.dispose
          @sprite = nil
        end
        return
      end
      rx = rs.x
      ry = rs.y
      if rx < -128 || rx > Graphics.width + 128 || ry < -128 || ry > Graphics.height + 128
        if @sprite
          @sprite.dispose
          @sprite = nil
        end
        return
      end
      ev = @event
      if !@sprite && @port_refl_dry &&
         ev.x == @port_refl_x && ev.y == @port_refl_y &&
         ev.real_y == @port_refl_ry && (Graphics.frame_count & 63) != 0
        return
      end
      super
      if !@sprite
        @port_refl_dry = true
        @port_refl_x = ev.x
        @port_refl_y = ev.y
        @port_refl_ry = ev.real_y
      else
        @port_refl_dry = false
      end
    end
  end
  ReflectedSprite.prepend(PortFastReflectedSprite) unless ReflectedSprite.ancestors.include?(PortFastReflectedSprite)
  STDOUT.puts('[ports/reflections] ReflectedSprite culled & dry-land cached; water reflections preserved')
end

# Cache Lens of Truth (#EOT) event check once per event (Awakening, Anil, etc.)
# instead of running /#EOT/ regex on every event every frame.
if defined?(Game_Event) && Game_Event.method_defined?(:_update_lens) && !defined?(AnilLensIndex)
  module PortLensIndex
    @cache = {}.compare_by_identity
    def self.has_eot?(ev)
      val = @cache[ev]
      return val unless val.nil?
      @cache.clear if @cache.length >= 1024
      raw = ev.instance_variable_get(:@event)
      name = raw && raw.name
      @cache[ev] = !!(name && name.include?('#EOT'))
    end
  end
  module PortFastLensUpdate
    def update
      return _update_lens unless PortLensIndex.has_eot?(self)
      super
    end
  end
  Game_Event.prepend(PortFastLensUpdate) unless Game_Event.ancestors.include?(PortFastLensUpdate)
  STDOUT.puts('[ports/lens] cached #EOT checks; zero per-frame regex scans')
end

# Fix Awakening-style per-frame `$game_map.need_refresh = true` inside
# Events.onMapUpdate (which forced full 144-event + 500-common-event map
# refreshes 60x/sec even when options never changed!). Only refresh on change.
if defined?(Events) && Events.respond_to?(:onMapUpdate) &&
   defined?(FOG_SWITCH) && defined?(SKIN_SWITCH) && defined?(DIFICULTAD_SWITCH)
  cbs = Events.onMapUpdate.instance_variable_get(:@callbacks)
  if cbs.is_a?(Array)
    replaced = 0
    cbs.each_with_index do |cb, idx|
      loc = cb.respond_to?(:source_location) ? cb.source_location : nil
      next unless loc && loc[0].to_s.include?('PScreen_Options') && loc[1].to_i.between?(10, 35)
      cbs[idx] = proc do |_sender, _e|
        next unless $game_switches && $PokemonSystem && $game_map
        v1 = ($PokemonSystem.fogs == 0)
        v2 = ($PokemonSystem.skin == 0)
        v3 = ($PokemonSystem.dificultad == 0)
        if $game_switches[FOG_SWITCH] != v1 ||
           $game_switches[SKIN_SWITCH] != v2 ||
           $game_switches[DIFICULTAD_SWITCH] != v3
          $game_switches[FOG_SWITCH] = v1
          $game_switches[SKIN_SWITCH] = v2
          $game_switches[DIFICULTAD_SWITCH] = v3
          $game_map.need_refresh = true
        end
      end
      replaced += 1
    end
    STDOUT.puts("[ports/options-sync] replaced #{replaced} per-frame need_refresh callback(s); refreshes only on change") if replaced > 0
  end
end

# Fix Awakening-style PokemonGlobalMetadata#loadLogros scanning 124 entries x 22
# calls (2,728 iterations/frame!) even after @logros is already populated.
if defined?(PokemonGlobalMetadata) && PokemonGlobalMetadata.method_defined?(:loadLogros) && defined?(LOGROS)
  module PortFastLogros
    def loadLogros
      return if @logros && @logros.size >= LOGROS.size
      super
    end
  end
  PokemonGlobalMetadata.prepend(PortFastLogros) unless PokemonGlobalMetadata.ancestors.include?(PortFastLogros)
  STDOUT.puts('[ports/logros] cached initialized logros array; zero per-frame rescans')
end

# Cull off-screen PE v17/v18 Sprite_Reflection updates (avoids per-frame Color.new
# and 16 C++ sprite setter calls for invisible/distant events).
if defined?(Sprite_Reflection) && Sprite_Reflection.method_defined?(:update) &&
   !defined?(AnilVisibleCharacters) && !defined?(FronteraVisibleCharacters)
  module PortFastSpriteReflection
    def update
      return if disposed?
      rs = @rsprite
      if !rs || rs.disposed? || !rs.visible ||
         rs.x < -128 || rs.x > Graphics.width + 128 ||
         rs.y < -128 || rs.y > Graphics.height + 128
        if @sprite
          @sprite.dispose
          @sprite = nil
        end
        return
      end
      super
    end
  end
  Sprite_Reflection.prepend(PortFastSpriteReflection) unless Sprite_Reflection.ancestors.include?(PortFastSpriteReflection)
  STDOUT.puts('[ports/reflections] Sprite_Reflection off-screen culled')
end

PortFrameOpt.apply_rate
PortFrameOpt.hide_cursor!
if Graphics.respond_to?(:show_cursor=) && !Graphics.singleton_class.ancestors.include?(PortCursorGuard)
  Graphics.singleton_class.prepend(PortCursorGuard)
end
Graphics.singleton_class.prepend(PortTransitionGc) unless Graphics.singleton_class.ancestors.include?(PortTransitionGc)
STDOUT.puts("[ports/frame-opt] target=#{Graphics.frame_rate} FPS; cursor hidden; event/sprite/shadow culling + transition GC")
