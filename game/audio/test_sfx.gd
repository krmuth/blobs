# Headless tests for the procedurally synthesized sound effects.
# Run: godot --headless --path game --script res://audio/test_sfx.gd
extends SceneTree

const Sfx := preload("res://audio/sfx.gd")

var _passed := 0
var _failed := 0

func check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		print("  FAIL: " + msg)

func _check_stream(stream: AudioStreamWAV, expected_duration: float, name: String) -> void:
	check(stream != null, "%s returns a stream" % name)
	check(stream.format == AudioStreamWAV.FORMAT_16_BITS, "%s is 16-bit" % name)
	check(stream.mix_rate == Sfx.SAMPLE_RATE, "%s uses SAMPLE_RATE" % name)
	check(not stream.stereo, "%s is mono" % name)
	check(stream.data.size() > 0, "%s has sample data" % name)
	check(stream.data.size() % 2 == 0, "%s data is whole 16-bit samples" % name)
	var expected_bytes := int(Sfx.SAMPLE_RATE * expected_duration) * 2
	check(absi(stream.data.size() - expected_bytes) <= 2, "%s duration matches (got %d bytes, expected ~%d)" % [name, stream.data.size(), expected_bytes])
	for i in range(stream.data.size() / 2):
		var sample := stream.data.decode_s16(i * 2)
		check(sample >= -32768 and sample <= 32767, "%s sample %d stays in int16 range (got %d)" % [name, i, sample])

func test_clone_move() -> void:
	_check_stream(Sfx.clone_move(), 0.08, "clone_move")

func test_jump_move() -> void:
	# two concatenated tones, 0.05s + 0.07s
	var stream := Sfx.jump_move()
	check(stream.data.size() > 0, "jump_move has sample data")
	var expected_bytes := (int(Sfx.SAMPLE_RATE * 0.05) + int(Sfx.SAMPLE_RATE * 0.07)) * 2
	check(absi(stream.data.size() - expected_bytes) <= 4, "jump_move duration matches (got %d bytes, expected ~%d)" % [stream.data.size(), expected_bytes])

func test_capture() -> void:
	_check_stream(Sfx.capture(), 0.1, "capture")

func test_win() -> void:
	var stream := Sfx.win()
	check(stream.data.size() > 0, "win has sample data")
	var expected_bytes := int(Sfx.SAMPLE_RATE * 0.12) * 2 * 3
	check(absi(stream.data.size() - expected_bytes) <= 6, "win duration matches 3 concatenated tones (got %d bytes, expected ~%d)" % [stream.data.size(), expected_bytes])

func test_tie() -> void:
	_check_stream(Sfx.tie(), 0.25, "tie")

func test_celebrate() -> void:
	# three concatenated 0.1s tones
	var stream := Sfx.celebrate()
	check(stream.data.size() > 0, "celebrate has sample data")
	var expected_bytes := int(Sfx.SAMPLE_RATE * 0.1) * 2 * 3
	check(absi(stream.data.size() - expected_bytes) <= 6, "celebrate duration matches 3 concatenated tones (got %d bytes, expected ~%d)" % [stream.data.size(), expected_bytes])

func test_fade_out_reduces_amplitude() -> void:
	# tie() is one long held tone; the last samples (well past the 70% fade
	# point) should be quieter than a peak sample from earlier in the tone.
	var stream := Sfx.tie()
	var n := stream.data.size() / 2
	var early_peak := 0
	for i in range(int(n * 0.1), int(n * 0.3)):
		early_peak = maxi(early_peak, absi(stream.data.decode_s16(i * 2)))
	var late_peak := 0
	for i in range(int(n * 0.95), n):
		late_peak = maxi(late_peak, absi(stream.data.decode_s16(i * 2)))
	check(late_peak < early_peak, "fade-out makes the tail quieter (early peak %d, late peak %d)" % [early_peak, late_peak])

func _initialize() -> void:
	print("Running sfx synthesis spec (headless)\n")
	test_clone_move()
	test_jump_move()
	test_capture()
	test_win()
	test_tie()
	test_celebrate()
	test_fade_out_reduces_amplitude()
	print("\n%d checks passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
