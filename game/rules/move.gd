# A single Blobs! move: from (sr,sc) to (dr,dc). Kind is derived from the
# Chebyshev distance — 1 = clone (source stays), 2 = jump (source vacates).
extends RefCounted

var sr: int
var sc: int
var dr: int
var dc: int

func _init(p_sr: int, p_sc: int, p_dr: int, p_dc: int) -> void:
	sr = p_sr
	sc = p_sc
	dr = p_dr
	dc = p_dc

func kind() -> String:
	var d := maxi(abs(sr - dr), abs(sc - dc))
	return "clone" if d == 1 else "jump"

func _to_string() -> String:
	return "(%d,%d)->(%d,%d) %s" % [sr, sc, dr, dc, kind()]
