# Command labels do not change when the selector moves. Keep their bitmap and
# repaint only its reserved 16-pixel cursor column on selection changes.
module AwakeningStaticCommands
  def drawCursor(index, rect)
    return Rect.new(rect.x+16,rect.y,rect.width-16,rect.height) if @awakening_build_commands
    super
  end
  def refresh
    plain = self.class == Window_CommandPokemon || (defined?(Window_CommandPokemonEx) && self.class == Window_CommandPokemonEx)
    arrow = @selarrow && @selarrow.bitmap
    if ENV['AWAKENING_COMMAND_CACHE'] == '0' || @starting || !plain || !arrow || arrow.width > 16 || !contents || contents.disposed?
      @awakening_command_layout = nil
      return super
    end
    font = contents.font
    layout = [self.width,self.height,self.top_item,self.rowHeight,self.columns,
              font.name,font.size,font.bold,font.italic,
              AwakeningColors.key(baseColor),AwakeningColors.key(shadowColor),
              (@commands || []).map { |text| text.to_s.dup }]
    if @awakening_command_layout == layout && @awakening_command_bitmap.equal?(contents)
      if @awakening_command_index != self.index
        if @awakening_command_index && @awakening_command_index >= self.top_item
          old = itemRect(@awakening_command_index)
          contents.clear_rect(old.x,old.y,16,[self.rowHeight,arrow.height].max)
        end
        drawCursor(self.index,itemRect(self.index)) if self.index >= 0
      end
    else
      @awakening_build_commands = true
      begin
        super
      ensure
        @awakening_build_commands = false
      end
      @awakening_command_layout = layout
      @awakening_command_bitmap = contents
      drawCursor(self.index,itemRect(self.index)) if self.index >= 0
    end
    @awakening_command_index = self.index
    nil
  end
end
Window_CommandPokemon.prepend(AwakeningStaticCommands)
STDOUT.puts('[awakening/menu] command labels retained; only selector column redrawn')
