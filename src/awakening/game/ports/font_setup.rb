# mkxp-z loads Fonts/ locally. Check its native font registry instead of the
# original Windows installer, which looks for files under Windows\Fonts.
module AwakeningLocalFontInstaller
  def install
    missing = FontInstaller::Names.reject { |name| Font.exist?(name) }
    if missing.empty?
      STDOUT.puts('[awakening/fonts] all six game font families loaded from Fonts/')
      return true
    end

    STDERR.puts('[awakening/fonts] unavailable font families: ' + missing.join(', '))
    pbMessage('Faltan fuentes del port: ' + missing.join(', ') + '. Copia de nuevo la carpeta awakening/game/Fonts desde el ZIP del juego.')
    false
  end
end

FontInstaller.singleton_class.prepend(AwakeningLocalFontInstaller) unless FontInstaller.singleton_class.ancestors.include?(AwakeningLocalFontInstaller)
