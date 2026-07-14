# sfx.gd — procedurally synthesized sound effects.
#
# The original shipped with zero `snd` resources (CLAUDE.md), so there is
# nothing to decode/reuse here -- these are new, generated at runtime from
# raw PCM samples rather than shipped as asset files, so there's nothing to
# source or license. Static methods each return a ready-to-play AudioStreamWAV.
extends RefCounted

const SAMPLE_RATE := 22050

static func _tone(freq: float, duration: float, amp: float = 0.5, wave: String = "sine") -> PackedByteArray:
	var n := int(SAMPLE_RATE * duration)
	var bytes := PackedByteArray()
	bytes.resize(n * 2)  # 16-bit mono
	var fade_start := duration * 0.7  # linear fade-out so tones don't click on cutoff
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var envelope := 1.0
		if t > fade_start:
			envelope = 1.0 - (t - fade_start) / (duration - fade_start)
		var phase: float = freq * t - floor(freq * t)  # 0..1 within the current cycle
		var v := 0.0
		match wave:
			"sine":
				v = sin(TAU * phase)
			"square":
				v = 1.0 if phase < 0.5 else -1.0
			"triangle":
				v = 4.0 * absf(phase - 0.5) - 1.0
		var sample := int(clampf(v * amp * envelope, -1.0, 1.0) * 32767.0)
		bytes.encode_s16(i * 2, sample)
	return bytes

# Like _tone() but glides from freq_start to freq_end over the duration, with
# an optional vibrato wobble (a sine LFO added to the instantaneous
# frequency) -- used for the "funny melt" cue, a cartoon slide-whistle
# descent rather than a flat tone. Frequency is integrated into phase per
# sample (phase_acc += freq*dt) since it changes continuously, unlike
# _tone()'s single fixed freq*t.
static func _sweep(freq_start: float, freq_end: float, duration: float, amp: float = 0.5,
		wave: String = "sine", vibrato_hz: float = 0.0, vibrato_depth: float = 0.0) -> PackedByteArray:
	var n := int(SAMPLE_RATE * duration)
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	var fade_start := duration * 0.8
	var phase_acc := 0.0
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var dt := 1.0 / SAMPLE_RATE
		var progress: float = t / duration
		var freq: float = lerpf(freq_start, freq_end, progress)
		if vibrato_hz > 0.0:
			freq += sin(TAU * vibrato_hz * t) * vibrato_depth
		phase_acc += freq * dt
		var phase: float = phase_acc - floor(phase_acc)
		var envelope := 1.0
		if t > fade_start:
			envelope = 1.0 - (t - fade_start) / (duration - fade_start)
		var v := 0.0
		match wave:
			"sine":
				v = sin(TAU * phase)
			"square":
				v = 1.0 if phase < 0.5 else -1.0
			"triangle":
				v = 4.0 * absf(phase - 0.5) - 1.0
		var sample := int(clampf(v * amp * envelope, -1.0, 1.0) * 32767.0)
		bytes.encode_s16(i * 2, sample)
	return bytes

static func _make_stream(bytes: PackedByteArray) -> AudioStreamWAV:
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = SAMPLE_RATE
	s.stereo = false
	s.data = bytes
	return s

static func clone_move() -> AudioStreamWAV:
	return _make_stream(_tone(520.0, 0.08, 0.4, "sine"))

static func jump_move() -> AudioStreamWAV:
	# two quick ascending blips read as "travelling further" than a clone
	return _make_stream(_tone(440.0, 0.05, 0.4, "sine") + _tone(660.0, 0.07, 0.4, "sine"))

static func capture() -> AudioStreamWAV:
	return _make_stream(_tone(220.0, 0.1, 0.5, "square"))

static func win() -> AudioStreamWAV:
	var bytes := PackedByteArray()
	for f in [523.25, 659.25, 783.99]:  # C5 E5 G5 -- ascending major triad
		bytes += _tone(f, 0.12, 0.45, "sine")
	return _make_stream(bytes)

static func tie() -> AudioStreamWAV:
	return _make_stream(_tone(330.0, 0.25, 0.35, "triangle"))

# A playful ascending "boing" flourish -- three quick upward pitch-bends,
# for the win celebration's colour-matched bounce animation. Replaces the
# earlier melt() now that the celebration bounces instead of melting.
static func celebrate() -> AudioStreamWAV:
	var bytes := PackedByteArray()
	for f in [440.0, 587.33, 783.99]:  # A4 D5 G5 -- ascending, playful
		bytes += _sweep(f, f * 1.6, 0.1, 0.45, "sine")
	return _make_stream(bytes)
