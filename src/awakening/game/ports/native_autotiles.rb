# mkxp-z has an eight-frame XP autotile shader. Keep the complete strips in its
# atlas instead of replacing a bitmap every 15 frames and rebuilding a mega
# tileset atlas each time. Longer cosmetic strips are sampled to eight frames
# so the native shader can animate them without repeating a full atlas upload.
module AwakeningNativeAutotiles
  def []=(index, value)
    valid = value && !value.disposed?
    frame_width = valid && value.height == 32 ? 32 : 96
    frames = valid ? value.width / frame_width : 1
    native = !valid || value.height == 32 || value.height == 128
    @awakening_native_slots ||= {}
    @awakening_native_slots[index] = native
    return super unless native
    prepared = value
    if valid && frames > 8
      prepared = Bitmap.new(frame_width * 8, value.height)
      8.times do |frame|
        source_frame = (frame * (frames - 1) / 7.0).round
        prepared.blt(frame * frame_width, 0, value, Rect.new(source_frame * frame_width, 0, frame_width, value.height))
      end
      STDOUT.puts("[awakening/autotiles] slot #{index}: #{frames} cosmetic frames sampled to 8")
    end
    @oldat[index] = prepared
    @atdisposables[index].each { |frame| frame.dispose unless frame.disposed? }
    @atdisposables[index].clear
    @atdisposables[index] << prepared if prepared && !prepared.equal?(value)
    @atframes[index].clear
    @atframe[index] = -1
    @autotiles[index] = value
    value
  end

  def sync
    return super unless @awakening_native_slots
    7.times do |index|
      next if @awakening_native_slots[index]
      frames = [1, @atframes[index].length].max
      frame = (Graphics.frame_count / 15) % frames
      if frames > 1 && @atframe[index] != frame
        @oldat[index] = @atframes[index][frame]
        @atframe[index] = frame
      end
    end
  end
end
SynchronizedTilemapAutotilesInternal.prepend(AwakeningNativeAutotiles) unless SynchronizedTilemapAutotilesInternal.ancestors.include?(AwakeningNativeAutotiles)
count = 0
ObjectSpace.each_object(SynchronizedTilemapAutotilesInternal) do |autotiles|
  native_proxy = autotiles.instance_variable_get(:@oldat)
  next unless native_proxy
  begin
    7.times { |index| autotiles[index] = autotiles[index] }
    count += 1
  rescue RGSSError
    # A disposed map can still be awaiting Ruby collection.
  end
end
STDOUT.puts("[awakening/autotiles] migrated #{count} maps; complete strips animate in native shader")
