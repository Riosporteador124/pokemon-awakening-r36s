# Cache the rendered text pixels, including the game's LetrasBien positioning.
# This covers repeated HUD labels and formatted glyphs without changing layout.
module AwakeningTextCache
  RAW_DRAW = Bitmap.instance_method(:draw_text) unless const_defined?(:RAW_DRAW, false)
  PAD = 4 unless const_defined?(:PAD, false)
  LIMIT_BYTES = 16 * 1024 * 1024 unless const_defined?(:LIMIT_BYTES, false)
  LIMIT_ITEMS = 1024 unless const_defined?(:LIMIT_ITEMS, false)
  @cache ||= {}
  @bytes ||= 0
  @hits ||= 0
  @misses ||= 0
  def self.color(color)
    color && [color.red.to_i, color.green.to_i, color.blue.to_i, color.alpha.to_i]
  end
  def self.fetch(key)
    entry = @cache.delete(key)
    if entry
      @cache[key] = entry; @hits += 1
    else
      @misses += 1
    end
    entry
  end
  def self.store(key, bitmap)
    # Bound both the GPU raster and its optional CPU copy to 16 MiB total.
    bytes = bitmap.width * bitmap.height * 8
    while !@cache.empty? && (@bytes + bytes > LIMIT_BYTES || @cache.length >= LIMIT_ITEMS)
      old = @cache.shift[1]
      @bytes -= old[1]; old[0].dispose
    end
    @cache[key] = [bitmap, bytes]; @bytes += bytes
    @cache[key]
  end
  def self.clear
    @cache.each_value { |entry| entry[0].dispose }
    @cache.clear; @bytes = 0
  end
  def self.stats; [@hits, @misses, @cache.length, @bytes]; end
end
module AwakeningCachedNativeText
  def draw_text(*args)
    return super if ENV['AWAKENING_TEXT_CACHE'] == '0'
    if args[0].is_a?(Rect)
      return super if args.length < 2
      rect, text, align = args
      x, y, width, height = rect.x, rect.y, rect.width, rect.height
    else
      return super if args.length < 5
      x, y, width, height, text, align = args
    end
    return super unless width && height && width > 0 && height > 0
    text = text.to_s; align ||= 0
    return super if text.empty? || width > 1024 || font.size > 96
    style = [font.name, font.size, font.bold, font.italic, AwakeningTextCache.color(font.color),
             (font.outline if font.respond_to?(:outline)), (font.shadow if font.respond_to?(:shadow)),
             (AwakeningTextCache.color(font.out_color) if font.respond_to?(:out_color))]
    key = [text, width, height, align, style]
    entry = AwakeningTextCache.fetch(key)
    unless entry
      raster_height = [text_size(text).height, height].max + AwakeningTextCache::PAD * 2 + 8
      return super if width * raster_height * 4 > 1024 * 1024
      raster = Bitmap.new(width + AwakeningTextCache::PAD * 2, raster_height)
      raster.font = font.clone
      AwakeningTextCache::RAW_DRAW.bind(raster).call(AwakeningTextCache::PAD, AwakeningTextCache::PAD, width, height, text, align)
      entry = AwakeningTextCache.store(key, raster)
    end
    raster = entry[0]
    if defined?(AwakeningCpuText) && AwakeningCpuText.active_for?(self)
      AwakeningCpuText.blit(x-AwakeningTextCache::PAD,y-AwakeningTextCache::PAD,raster,entry)
    else
      blt(x - AwakeningTextCache::PAD, y - AwakeningTextCache::PAD, raster, Rect.new(0, 0, raster.width, raster.height))
    end
    nil
  end
end
Bitmap.prepend(AwakeningCachedNativeText)
STDOUT.puts('[awakening/text-cache] rendered labels/glyphs cached; 16 MiB bound')
