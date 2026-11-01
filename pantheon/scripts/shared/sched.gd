class_name Sched
extends Node
## Deferred and repeating work on the physics tick: the Godot stand-in for Roblox's task.delay,
## task.spawn loops and Heartbeat connections, without coroutines (so nothing resumes on a freed node).
##   delay(t, fn)            fn() once, t seconds from now
##   every(interval, fn)     fn() after first_delay (default now), then every interval while it returns true
##   each_frame(fn)          fn(dt) every physics frame while it returns true

var _timers: Array = [] # [{at, fn}]
var _repeats: Array = [] # [{id, at, interval, fn}]
var _frames: Array = [] # [fn]
var _next_id := 0


static func clock() -> float:
	return Time.get_ticks_usec() / 1000000.0


func delay(seconds: float, fn: Callable) -> void:
	_timers.append({"at": clock() + maxf(seconds, 0.0), "fn": fn})


func every(interval: float, fn: Callable, first_delay := 0.0) -> void:
	_next_id += 1
	_repeats.append({"id": _next_id, "at": clock() + first_delay, "interval": maxf(interval, 0.01), "fn": fn})


func each_frame(fn: Callable) -> void:
	_frames.append(fn)


func _physics_process(dt: float) -> void:
	var now := clock()
	if not _timers.is_empty():
		var due := _timers.filter(func(job): return job.at <= now)
		if not due.is_empty():
			_timers = _timers.filter(func(job): return job.at > now)
			due.sort_custom(func(a, b): return a.at < b.at)
			for job in due:
				job.fn.call()
	if not _repeats.is_empty():
		var stopped := {}
		for job in _repeats.duplicate():
			if job.at <= now:
				job.at += job.interval
				if job.fn.call() == false:
					stopped[job.id] = true
		if not stopped.is_empty():
			_repeats = _repeats.filter(func(job): return not stopped.has(job.id))
	if not _frames.is_empty():
		var current := _frames
		_frames = []
		for fn in current:
			if fn.call(dt) != false:
				_frames.append(fn)
