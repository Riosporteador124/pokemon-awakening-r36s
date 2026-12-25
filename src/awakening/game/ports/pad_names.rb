module AwakeningPadNames
  def pbEnterText(helptext,minlength,maxlength,initialText='',mode=0,pokemon=nil,nofadeout=false)
    result=''
    pbFadeOutIn(99999,nofadeout) do
      scene=PokemonEntryScene2.new
      screen=PokemonEntry.new(scene)
      result=screen.pbStartScreen(helptext,minlength,maxlength,initialText,mode,pokemon)
    end
    result
  end
end
Object.prepend(AwakeningPadNames) unless Object.ancestors.include?(AwakeningPadNames)
module AwakeningKeyboardReturn
  class << self
    attr_accessor :pending
  end
  def triggerex?(key)
    if key==13 && AwakeningKeyboardReturn.pending
      AwakeningKeyboardReturn.pending=false
      return true
    end
    super
  end
end
Input.singleton_class.prepend(AwakeningKeyboardReturn) unless Input.singleton_class.ancestors.include?(AwakeningKeyboardReturn)
$PokemonSystem.textinput=1 if $PokemonSystem
STDOUT.puts('[awakening/naming] native letter grid selected for controller input')
