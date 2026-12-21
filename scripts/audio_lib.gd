class_name AudioLib
extends RefCounted
## Loads a sound from res://audio/ (Ogg Vorbis preferred, WAV as fallback) and sets looping.

const DIR := "res://audio/"


static func load_sfx(sfx_name: String, loop := false) -> AudioStream:
	for ext: String in ["ogg", "wav"]:
		var path := DIR + sfx_name + "." + ext
		if not ResourceLoader.exists(path):
			continue
		var s := load(path) as AudioStream
		if s == null:
			continue
		if loop:
			if s is AudioStreamOggVorbis:
				(s as AudioStreamOggVorbis).loop = true
			elif s is AudioStreamWAV:
				var w := s as AudioStreamWAV
				if w.loop_mode == AudioStreamWAV.LOOP_DISABLED:
					w.loop_mode = AudioStreamWAV.LOOP_FORWARD
					w.loop_begin = 0
					w.loop_end = w.data.size() >> 1 # 16-bit mono: samples = bytes / 2
		return s
	return null
