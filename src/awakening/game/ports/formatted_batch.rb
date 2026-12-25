module AwakeningFormattedBatch
  def drawFormattedChars(bitmap,chars)
    return super unless bitmap && !bitmap.disposed? && chars.length >= 2 &&
      chars.all? { |ch| AwakeningCpuText.supported_char?(ch) }
    AwakeningCpuText.with_bitmap(bitmap) { super }
  end
end
Object.prepend(AwakeningFormattedBatch) unless Object.ancestors.include?(AwakeningFormattedBatch)
