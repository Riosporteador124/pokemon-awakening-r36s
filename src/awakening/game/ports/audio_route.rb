# Native effects decoder does not support the supplied MP3 effects. Route every
# MP3 to its decoded PCM copy; keep the original paths available to game checks.
module AwakeningAudioFiles
  @paths={}
  File.foreach('ports/audio-index.txt',encoding:'UTF-8') do |line|
    original,native=line.chomp.split("\t",2)
    @paths[original.downcase]=native
  end
  def self.resolve(path)
    return path unless path.is_a?(String)
    key=path.tr('\\','/').sub(/\A\.\//,'').sub(/\.(mp3|wav|ogg)\z/i,'').downcase
    @paths[key] || path
  end
end
module AwakeningAudioRoute
  [:se_play,:me_play,:bgm_play,:bgs_play].each do |method|
    define_method(method) do |path,*args|
      native=AwakeningAudioFiles.resolve(path)
      begin
        super(native,*args)
      rescue Errno::ENOENT
        raise if native==path
        STDERR.puts('[awakening/audio] new route unavailable in current native path cache: '+native)
        super(path,*args)
      end
    end
  end
end
Audio.singleton_class.prepend(AwakeningAudioRoute) unless Audio.singleton_class.ancestors.include?(AwakeningAudioRoute)
STDOUT.puts('[awakening/audio] MP3 sources routed to native PCM without resampling')
