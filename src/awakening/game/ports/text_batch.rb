# Preserve the game's exact glyph positions and ordering. Compose cached glyph
# pixels in RAM and upload once per refresh, avoiding hundreds of GPU blits.
ENV['AWAKENING_TEXT_BATCH'] ||= '1'
module AwakeningCpuText
  @target = nil
  @buffer = nil
  def self.with_bitmap(bitmap, clear: false)
    return yield if @target || ENV['AWAKENING_TEXT_BATCH'] == '0'
    unless @api
      @api = Win32API.allocate
      @api.send(:mkxp_native_initialize, File.expand_path('ports/libawakening_text.so'), 'awakening_rgba_blt', 'piiiiipiii', 'i')
    end
    @target = bitmap
    @width, @height = bitmap.width, bitmap.height
    @buffer = clear ? ("\0".b * (@width*@height*4)) : bitmap.raw_data
    begin
      result = yield
      bitmap.raw_data = @buffer
      result
    ensure
      @target = @buffer = nil
    end
  end
  def self.active_for?(bitmap); @target.equal?(bitmap); end
  def self.supported_char?(ch)
    return false if ch[5] || ch[10] || ch[11]
    text = ch[0]
    return true if text.empty? || text == "\n" || text == "\r" || text == ' ' || isWaitChar(text)
    ch[3] > 0 && ch[3] <= 1024 && ch[13] <= 96
  end
  def self.blit(x,y,raster,entry)
    raw = entry[2] ||= raster.raw_data
    result = @api.mkxp_native_call(@buffer,@width,@height,@buffer.bytesize,x.to_i,y.to_i,raw,raster.width,raster.height,raw.bytesize)
    raise 'Invalid text raster bounds' unless result == 0
  end
end

module AwakeningBatchTextWindow
  def refresh
    return super unless ENV['AWAKENING_TEXT_BATCH'] == '1'
    oldcontents = self.contents
    self.contents = pbDoEnsureBitmap(oldcontents,@bitmapwidth,@bitmapheight)
    self.oy = @scrollY
    numchars = @letterbyletter ? [@curchar,@numtextchars].min : @numtextchars
    return if busy? && @drawncurchar == @curchar && @scrollstate == 0
    if !@letterbyletter || !oldcontents.equal?(self.contents)
      @drawncurchar = -1; @needclear = true
    end
    if @needclear
      self.contents.font = @oldfont if @oldfont
      self.contents.clear; @needclear = false
    end
    if @nodraw
      @nodraw = false
      return
    end
    max_x, max_y = self.width-self.borderX, self.height-self.borderY
    chars = []
    (@drawncurchar+1..numchars).each do |i|
      next if i >= @fmtchars.length
      ch = @fmtchars[i]
      next if !@letterbyletter && (ch[1] >= max_x || ch[2] >= max_y)
      chars << ch; @lastDrawnChar = i
    end
    # Inline pictures and drawn decorations keep their original GPU path.
    draw = proc { chars.each { |ch| drawSingleFormattedChar(self.contents,ch) } }
    if chars.empty?
    elsif !chars.all? { |ch| AwakeningCpuText.supported_char?(ch) }
      draw.call
    else
      AwakeningCpuText.with_bitmap(self.contents,&draw)
    end
    self.contents.font = @oldfont if !@letterbyletter && @oldfont
    if numchars > 0 && numchars != @numtextchars && (ch = @fmtchars[numchars-1])
      rect = Rect.new(ch[1],ch[2],ch[3],ch[4])
      if @textchars[numchars] == "\1"
        @endOfText = rect; allocPause; moveCursor
      else
        @endOfText = Rect.new(rect.x+rect.width,rect.y,8,1)
      end
    end
    @drawncurchar = @curchar
  end
end
Window_AdvancedTextPokemon.prepend(AwakeningBatchTextWindow) unless Window_AdvancedTextPokemon.ancestors.include?(AwakeningBatchTextWindow)
STDOUT.puts('[awakening/text-batch] exact glyph positions; one texture upload per refresh; CPU composition enabled; pixel comparison follows')
