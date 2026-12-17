extends Node2D
## Slowpitch Derby: an arcade slowpitch home run derby.
## Everything is drawn in code from a simple 3D world (metres) projected
## onto the screen from a camera behind home plate.
##
## World axes: +x toward first base (screen right), +y up, +z toward the pitcher.

# ---------------------------------------------------------------- tuning
const G := 9.81
const DRAG := 0.010                 # quadratic air drag constant
const OUTS_PER_GAME := 10
const CONTACT_Z := 0.35             # where the bat meets the ball (just in front of the plate)
const SWING_TO_CONTACT := 0.11      # seconds from tap to bat reaching the zone
const SWING_TIME := 0.32
const HIT_WINDOW := 0.20            # +/- seconds around perfect that still make contact
const PERFECT_WINDOW := 0.035
const FENCE_CENTER := 91.0          # metres (300 ft)
const FENCE_LINES := 82.0           # metres (270 ft)
const FENCE_HEIGHT := 2.6
const FIELDER_SPEED := 5.6
const FIELDER_REACTION := 0.6
const FLIGHT_PLAYBACK := 1.7        # play ball flights faster than real time
const BASE_PATH := 19.8             # 65 ft bases
const GOLDEN_CHANCE := 0.13

# ---------------------------------------------------------------- camera
var cam_pos := Vector3(0, 3.0, -6.0)
var cam_pitch := deg_to_rad(10.0)
var focal := 880.0
var cam_yaw := 0.0
var zoom := 1.0
const BASE_PITCH := 10.0
var screen := Vector2(720, 1280)
var horizon_y := 600.0
var shake := 0.0
var shake_off := Vector2.ZERO

enum State { TITLE, WINDUP, PITCH, FLIGHT, RESULT, GAME_OVER }
var state := State.TITLE
var state_time := 0.0

# ---------------------------------------------------------------- game
var score := 0
var best := 0
var outs := 0
var streak := 0
var homers := 0
var longest_ft := 0
var pitch_count := 0

# pitch
var ball := Vector3.ZERO
var ball_vel := Vector3.ZERO
var pitch_t := 0.0
var pitch_contact_t := 0.0
var pitch_is_strike := true
var pitch_golden := false
var pitch_land := Vector3.ZERO
var swung := false
var swing_t := -1.0
var swing_err := 0.0
var hit_done := false
var ball_visible := false

# flight
var traj: Array = []            # Array of Vector3 samples at FLIGHT_DT
const FLIGHT_DT := 1.0 / 60.0
var flight_t := 0.0
var flight_end_t := 0.0
var outcome := ""               # "HR", "1B", "2B", "3B", "OUT_FLY", "OUT_GROUND", "FOUL", "MISS", "STRIKE", "BALL"
var outcome_dist_ft := 0
var catch_fielder := -1
var catch_point := Vector3.ZERO
var catch_time := 0.0
var trail: Array = []

# fielders: home positions on the ground (x, z)
var fielder_home: Array = []
var fielders: Array = []        # current positions Vector3
var fielder_target: Array = []
var fielder_arrive: Array = []  # time (in flight seconds) to arrive

# feedback
var popups: Array = []          # {text, color, size, t, life, pos}
var particles: Array = []       # {p, v, life, t, color}
var time_scale := 1.0
var slowmo_left := 0.0
var hitstop_left := 0.0
var last_timing := 0.0          # for timing meter, -1..1
var last_timing_show := 0.0
var flash := 0.0

var font: Font
var autoplay := false   # add ?auto to the URL to let the game swing by itself (testing)
var auto_err := 0.0
var sfx := {}
var players: Array = []

func _ready() -> void:
	font = ThemeDB.fallback_font
	randomize()
	for n in ["crack", "thud", "whoosh", "pop", "cheer", "blip", "out"]:
		sfx[n] = load("res://audio/%s.wav" % n)
	for i in 6:
		var p := AudioStreamPlayer.new()
		add_child(p)
		players.append(p)
	_setup_fielders()
	_load_best()
	if OS.has_feature("web"):
		var q = JavaScriptBridge.eval("window.location.search")
		autoplay = q is String and q.contains("auto")

func _setup_fielders() -> void:
	# slowpitch uses 10 fielders, including four outfielders
	var spots := [
		[0.0, 14.0, true],    # pitcher
		[34.0, 24.0, false],  # first
		[14.0, 34.0, false],  # second
		[-14.0, 34.0, false], # short
		[-34.0, 24.0, false], # third
		[-33.0, 66.0, false], # left
		[-11.0, 72.0, false], # left centre
		[11.0, 72.0, false],  # right centre
		[33.0, 66.0, false],  # right
	]
	fielder_home.clear()
	for s in spots:
		if s[2]:
			fielder_home.append(Vector3(0, 0, s[1]))
		else:
			var a := deg_to_rad(s[0])
			fielder_home.append(Vector3(sin(a) * s[1], 0, cos(a) * s[1]))
	_reset_fielders()

func _reset_fielders() -> void:
	fielders = fielder_home.duplicate()
	fielder_target = fielder_home.duplicate()
	fielder_arrive = []
	for i in fielders.size():
		fielder_arrive.append(0.0)

# ---------------------------------------------------------------- persistence
func _load_best() -> void:
	if FileAccess.file_exists("user://best.save"):
		var f := FileAccess.open("user://best.save", FileAccess.READ)
		if f:
			best = int(f.get_line())

func _save_best() -> void:
	var f := FileAccess.open("user://best.save", FileAccess.WRITE)
	if f:
		f.store_line(str(best))

# ---------------------------------------------------------------- audio
func play(name: String, vol_db := 0.0, pitch := 1.0) -> void:
	for p in players:
		if not p.playing:
			p.stream = sfx[name]
			p.volume_db = vol_db
			p.pitch_scale = pitch
			p.play()
			return

# ---------------------------------------------------------------- input
func _unhandled_input(event: InputEvent) -> void:
	var pressed := false
	if event is InputEventScreenTouch and event.pressed:
		pressed = true
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_SPACE, KEY_ENTER]:
		pressed = true
	if pressed:
		_on_tap()

func _on_tap() -> void:
	match state:
		State.TITLE, State.GAME_OVER:
			if state == State.GAME_OVER and state_time < 1.0:
				return
			play("blip")
			_new_game()
		State.WINDUP, State.PITCH:
			if not swung:
				_swing()

func _new_game() -> void:
	score = 0
	outs = 0
	streak = 0
	homers = 0
	longest_ft = 0
	pitch_count = 0
	popups.clear()
	_start_windup()

# ---------------------------------------------------------------- pitch
func _start_windup() -> void:
	_reset_fielders()
	state = State.WINDUP
	state_time = 0.0
	swung = false
	swing_t = -1.0
	hit_done = false
	ball_visible = false
	trail.clear()
	pitch_count += 1
	pitch_golden = randf() < GOLDEN_CHANCE and pitch_count > 1
	auto_err = randf_range(-0.12, 0.12) if randf() < 0.7 else randf_range(-0.03, 0.03)

func _release_pitch() -> void:
	state = State.PITCH
	state_time = 0.0
	pitch_t = 0.0
	ball_visible = true
	var start := Vector3(0.25, 1.35, 14.3)
	# difficulty rises a little with outs used and pitches thrown
	var heat := clampf(pitch_count / 30.0, 0.0, 1.0)
	var apex := randf_range(2.7, 3.9)          # slowpitch arc: 6 to 12 ft is legal
	pitch_is_strike = randf() > 0.2
	var land: Vector3
	if pitch_is_strike:
		land = Vector3(randf_range(-0.2, 0.2), 0, randf_range(-0.55, 0.05))
	else:
		# a ball: short, long, or wide
		var r := randi() % 3
		if r == 0:
			land = Vector3(randf_range(-0.2, 0.2), 0, randf_range(0.9, 1.6))
		elif r == 1:
			land = Vector3(randf_range(-0.2, 0.2), 0, randf_range(-1.6, -1.0))
		else:
			land = Vector3([-1, 1][randi() % 2] * randf_range(0.5, 0.8), 0, randf_range(-0.5, 0.0))
	apex += heat * randf_range(-0.2, 0.4)
	pitch_land = land
	var vy := sqrt(2.0 * G * (apex - start.y))
	# time to fall back to the ground: start.y + vy t - g t^2 / 2 = 0
	var t_total := (vy + sqrt(vy * vy + 2.0 * G * start.y)) / G
	ball = start
	ball_vel = Vector3((land.x - start.x) / t_total, vy, (land.z - start.z) / t_total)
	pitch_contact_t = (CONTACT_Z - start.z) / ball_vel.z

func _ball_at(t: float) -> Vector3:
	var s := Vector3(0.25, 1.35, 14.3)
	return Vector3(s.x + ball_vel.x * t, s.y + ball_vel.y * t - 0.5 * G * t * t, s.z + ball_vel.z * t)

func _swing() -> void:
	swung = true
	swing_t = 0.0
	play("whoosh", -6.0, randf_range(0.95, 1.08))
	if state == State.WINDUP:
		swing_err = -1.0
		return
	swing_err = (pitch_t + SWING_TO_CONTACT) - pitch_contact_t   # < 0 early, > 0 late

func _resolve_contact() -> void:
	hit_done = true
	var bpos := _ball_at(pitch_contact_t)
	var err := swing_err
	var in_zone := bpos.y > 0.25 and bpos.y < 1.6 and absf(bpos.x) < 0.55
	if absf(err) > HIT_WINDOW or not in_zone:
		return # whiff: ball keeps going
	var hp := _hit_params(err, pitch_is_strike)
	var q: float = hp[4]
	var perfect: bool = hp[3]
	last_timing = clampf(err / HIT_WINDOW, -1.0, 1.0)
	last_timing_show = 2.0
	_launch(bpos, hp[0], hp[1], hp[2], perfect)

	# feedback
	hitstop_left = 0.06 + 0.06 * q
	shake = 6.0 + 16.0 * q
	if perfect:
		slowmo_left = 0.55
		flash = 1.0
		play("crack", 2.0)
		_popup("PERFECT!", Color(1.0, 0.86, 0.2), 76)
	elif q > 0.55:
		play("crack", -2.0, randf_range(0.9, 1.0))
		_popup("EARLY" if err < 0 else "LATE", Color(0.9, 0.95, 1.0), 40, Vector2(0, screen.y * 0.5))
	else:
		play("thud", 0.0)
		_popup("WAY EARLY" if err < 0 else "WAY LATE", Color(0.8, 0.85, 0.9), 40, Vector2(0, screen.y * 0.5))
	_burst(project(bpos), 14 + int(q * 26), Color(1, 0.95, 0.7))

## Turns swing timing error (seconds, < 0 early) into [speed, launch, spray, perfect, quality].
func _hit_params(err: float, strike: bool) -> Array:
	var q := 1.0 - absf(err) / HIT_WINDOW
	if not strike:
		q *= 0.75
	var perfect := absf(err) <= PERFECT_WINDOW and strike
	var speed := 21.0 + 30.0 * pow(q, 0.55) + randf_range(-1.5, 1.5)
	var launch: float
	if perfect:
		speed += 4.0
		launch = randf_range(26.0, 34.0)
	else:
		var r := randf()
		if q > 0.6:
			launch = randf_range(18.0, 36.0)
		elif r < 0.45:
			launch = randf_range(-8.0, 9.0)      # grounder
		elif r < 0.8:
			launch = randf_range(12.0, 30.0)     # liner / fly
		else:
			launch = randf_range(48.0, 68.0)     # popup
	var spray := err / HIT_WINDOW * 52.0 + randf_range(-6.0, 6.0)
	if perfect:
		spray *= 0.6
	return [speed, launch, spray, perfect, q]

func _launch(p0: Vector3, speed: float, launch_deg: float, spray_deg: float, perfect: bool) -> void:
	state = State.FLIGHT
	state_time = 0.0
	flight_t = 0.0
	trail.clear()
	var la := deg_to_rad(launch_deg)
	var sp := deg_to_rad(spray_deg)
	var v := Vector3(sin(sp) * cos(la), sin(la), cos(sp) * cos(la)) * speed
	var p := p0
	traj = [p]
	outcome = ""
	catch_fielder = -1
	var foul := absf(spray_deg) > 45.0
	var hit_wall := false
	var bounced := false
	var t := 0.0
	var steps := 0
	while steps < 60 * 12:
		steps += 1
		var s := v.length()
		v += (Vector3(0, -G, 0) - v * s * DRAG) * FLIGHT_DT
		p += v * FLIGHT_DT
		t += FLIGHT_DT
		var horiz := Vector2(p.x, p.z).length()
		var ang := rad_to_deg(atan2(p.x, p.z))
		if not foul and not bounced and horiz >= _fence_at(ang):
			if p.y > FENCE_HEIGHT:
				outcome = "HR"
			else:
				hit_wall = true
				v = Vector3(-v.x * 0.3, absf(v.y) * 0.3, -v.z * 0.3)
				p += v * FLIGHT_DT
				bounced = true
		if p.y <= 0.0:
			p.y = 0.0
			if not bounced:
				bounced = true
				traj.append(p)
				if outcome == "":
					_classify_landing(p, t, launch_deg, foul, hit_wall)
			# roll a little after landing
			v = Vector3(v.x * 0.45, absf(v.y) * 0.28, v.z * 0.45)
			if v.length() < 3.0:
				traj.append(p)
				break
		traj.append(p)
		if outcome == "HR" and horiz > _fence_at(ang) + 25.0:
			break
		if catch_fielder >= 0 and t >= catch_time:
			break
	if outcome == "":
		_classify_landing(p, t, launch_deg, foul, hit_wall)
	flight_end_t = min(t, traj.size() * FLIGHT_DT)
	if outcome == "HR":
		var land := traj[traj.size() - 1] as Vector3
		outcome_dist_ft = int(Vector2(land.x, land.z).length() * 3.281 * 1.0)
		# estimate carry distance for a homer that we stopped simulating early
		outcome_dist_ft = int(_carry_distance(p0, speed, launch_deg) * 3.281)
	_plan_fielders()

func _carry_distance(p0: Vector3, speed: float, launch_deg: float) -> float:
	var la := deg_to_rad(launch_deg)
	var v := Vector2(cos(la), sin(la)) * speed
	var p := Vector2(0, p0.y)
	while p.y > 0:
		var s := v.length()
		v += (Vector2(0, -G) - v * s * DRAG) * FLIGHT_DT
		p += v * FLIGHT_DT
	return p.x

func _fence_at(angle_deg: float) -> float:
	var a := clampf(absf(angle_deg) / 45.0, 0.0, 1.0)
	return lerpf(FENCE_CENTER, FENCE_LINES, a * a)

func _classify_landing(p: Vector3, t: float, launch_deg: float, foul: bool, hit_wall: bool) -> void:
	var dist := Vector2(p.x, p.z).length()
	if foul:
		outcome = "FOUL"
		return
	if hit_wall:
		outcome = "2B"
		return
	if launch_deg > 10.0:
		# fly ball: can somebody get under it?
		var best_i := -1
		var best_margin := -INF
		for i in fielder_home.size():
			var fh := fielder_home[i] as Vector3
			var need := FIELDER_REACTION + fh.distance_to(Vector3(p.x, 0, p.z)) / FIELDER_SPEED
			var margin := t - need
			if margin > best_margin:
				best_margin = margin
				best_i = i
		if best_margin >= 0.0:
			outcome = "OUT_FLY"
			catch_fielder = best_i
			catch_point = Vector3(p.x, 0, p.z)
			catch_time = t
			return
	else:
		# ground ball: does it run through an infielder's range?
		var dir := Vector2(p.x, p.z).normalized()
		var ground_speed := maxf(8.0, Vector2(p.x, p.z).length() / maxf(t, 0.2))
		for i in range(0, 5):
			var fh := fielder_home[i] as Vector3
			var f2 := Vector2(fh.x, fh.z)
			var along := f2.dot(dir)
			if along <= 0.0:
				continue
			var lateral := (f2 - dir * along).length()
			var ball_time := along / ground_speed
			var reach := FIELDER_SPEED * maxf(ball_time - FIELDER_REACTION * 0.6, 0.0) + 1.2
			if lateral <= reach:
				outcome = "OUT_GROUND"
				catch_fielder = i
				var pt := dir * along
				catch_point = Vector3(pt.x, 0, pt.y)
				catch_time = maxf(ball_time, 0.25)
				return
	if dist > 72.0:
		outcome = "3B" if absf(rad_to_deg(atan2(p.x, p.z))) > 22.0 and dist > 78.0 else "2B"
	elif dist > 55.0:
		outcome = "2B" if randf() < 0.45 else "1B"
	else:
		outcome = "1B"

func _plan_fielders() -> void:
	for i in fielders.size():
		fielder_target[i] = fielder_home[i]
		fielder_arrive[i] = 1.0
	if catch_fielder >= 0:
		fielder_target[catch_fielder] = catch_point
		fielder_arrive[catch_fielder] = catch_time
	elif outcome != "HR" and outcome != "FOUL":
		# nearest fielder chases the ball
		var land := traj[traj.size() - 1] as Vector3
		var ni := 0
		var nd := INF
		for i in fielder_home.size():
			var d := (fielder_home[i] as Vector3).distance_to(land)
			if d < nd:
				nd = d
				ni = i
		fielder_target[ni] = Vector3(land.x, 0, land.z)
		fielder_arrive[ni] = FIELDER_REACTION + nd / FIELDER_SPEED

func _finish_play() -> void:
	state = State.RESULT
	state_time = 0.0
	var gained := 0
	match outcome:
		"HR":
			streak += 1
			homers += 1
			longest_ft = max(longest_ft, outcome_dist_ft)
			var mult: int = min(streak, 5)
			gained = outcome_dist_ft * mult
			var title := "HOME RUN!"
			if pitch_golden:
				gained += 500
				outs = max(outs - 1, 0)
				title = "GOLDEN HOMER!"
			_popup(title, Color(1.0, 0.85, 0.25), 84, Vector2(0, -140))
			_popup("%d FT" % outcome_dist_ft + ("   x%d STREAK" % mult if mult > 1 else ""), Color(1, 1, 1), 44, Vector2(0, -60))
			if pitch_golden:
				_popup("+1 OUT BACK", Color(1.0, 0.9, 0.4), 38, Vector2(0, 0))
			play("cheer", 0.0)
			_fireworks()
		"1B", "2B", "3B":
			streak = 0
			gained = {"1B": 25, "2B": 60, "3B": 100}[outcome]
			_popup({"1B": "SINGLE", "2B": "DOUBLE", "3B": "TRIPLE"}[outcome], Color(0.6, 0.95, 1.0), 64, Vector2(0, -120))
			play("cheer", -14.0, 1.1)
		"FOUL":
			_popup("FOUL BALL", Color(0.85, 0.85, 0.9), 54, Vector2(0, -120))
		"OUT_FLY", "OUT_GROUND", "MISS", "STRIKE":
			streak = 0
			outs += 1
			var label: String = {"OUT_FLY": "CAUGHT!", "OUT_GROUND": "GROUNDED OUT", "MISS": "SWING AND A MISS", "STRIKE": "CALLED STRIKE"}[outcome]
			_popup(label, Color(1.0, 0.45, 0.4), 54, Vector2(0, -120))
			play("out", -8.0)
		"BALL":
			_popup("BALL. GOOD EYE", Color(0.8, 0.9, 1.0), 44, Vector2(0, -120))
	if gained > 0:
		score += gained
		_popup("+%d" % gained, Color(1, 1, 1), 50, Vector2(0, 70))

func _end_game() -> void:
	state = State.GAME_OVER
	state_time = 0.0
	if score > best:
		best = score
		_save_best()

# ---------------------------------------------------------------- effects
func _popup(text: String, color: Color, size: int, offset := Vector2.ZERO) -> void:
	popups.append({"text": text, "color": color, "size": size, "t": 0.0, "life": 1.6, "offset": offset})

func _burst(at: Vector2, n: int, color: Color) -> void:
	for i in n:
		var a := randf() * TAU
		particles.append({"p": at, "v": Vector2(cos(a), sin(a)) * randf_range(150, 650), "t": 0.0, "life": randf_range(0.25, 0.6), "color": color, "size": randf_range(2, 5)})

func _fireworks() -> void:
	var colors := [Color(1, 0.3, 0.3), Color(1, 0.85, 0.2), Color(0.4, 0.8, 1), Color(1, 1, 1)]
	for k in 4:
		var c := Vector2(randf_range(120, screen.x - 120), randf_range(150, 380))
		var col: Color = colors[k % colors.size()]
		for i in 36:
			var a := TAU * i / 36.0
			particles.append({"p": c, "v": Vector2(cos(a), sin(a)) * randf_range(180, 300), "t": -k * 0.18, "life": 1.1, "color": col, "size": 3.5, "grav": true})

# ---------------------------------------------------------------- update
func _process(delta: float) -> void:
	screen = get_viewport_rect().size
	horizon_y = screen.y * 0.55
	focal = screen.x * 1.22 * zoom
	var real_delta := delta
	if hitstop_left > 0.0:
		hitstop_left -= real_delta
		delta = 0.0
	elif slowmo_left > 0.0:
		slowmo_left -= real_delta
		delta *= 0.35
	state_time += delta
	shake = maxf(shake - real_delta * 40.0, 0.0)
	shake_off = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * shake
	flash = maxf(flash - real_delta * 3.0, 0.0)
	last_timing_show = maxf(last_timing_show - real_delta, 0.0)

	if swing_t >= 0.0:
		swing_t += delta

	if autoplay and state == State.TITLE and state_time > 1.5:
		_new_game()
	match state:
		State.WINDUP:
			if state_time > 0.9:
				_release_pitch()
		State.PITCH:
			pitch_t += delta
			if autoplay and not swung and pitch_t + SWING_TO_CONTACT >= pitch_contact_t + auto_err:
				_swing()
			ball = _ball_at(pitch_t)
			trail.append(ball)
			if trail.size() > 10:
				trail.pop_front()
			if swung and not hit_done and swing_t >= SWING_TO_CONTACT:
				_resolve_contact()
			if state == State.PITCH and (ball.y <= 0.0 or ball.z < -1.4):
				ball_visible = false
				if swung:
					outcome = "MISS"
				else:
					outcome = "STRIKE" if pitch_is_strike else "BALL"
				play("pop", -4.0)
				_finish_play()
		State.FLIGHT:
			flight_t += delta * FLIGHT_PLAYBACK
			var idx := int(flight_t / FLIGHT_DT)
			if idx >= traj.size() - 1:
				ball = traj[traj.size() - 1]
			else:
				var a := traj[idx] as Vector3
				var b := traj[idx + 1] as Vector3
				ball = a.lerp(b, fmod(flight_t, FLIGHT_DT) / FLIGHT_DT)
			trail.append(ball)
			if trail.size() > 18:
				trail.pop_front()
			_move_fielders()
			if catch_fielder >= 0 and flight_t >= catch_time:
				ball_visible = false
				play("pop", -2.0)
				_finish_play()
			elif flight_t >= flight_end_t + 0.15:
				_finish_play()
		State.RESULT:
			_move_fielders_home(delta)
			if state_time > 1.5:
				if outs >= OUTS_PER_GAME:
					_end_game()
				else:
					_start_windup()

	_update_camera(real_delta)
	# popups and particles
	for p in popups:
		p.t += real_delta
	popups = popups.filter(func(p): return p.t < p.life)
	for p in particles:
		p.t += real_delta
		if p.t > 0.0:
			p.p += p.v * real_delta
			p.v *= 0.92 if not p.has("grav") else 0.985
			if p.has("grav"):
				p.v.y += 160.0 * real_delta
	particles = particles.filter(func(p): return p.t < p.life)
	queue_redraw()

func _update_camera(dt: float) -> void:
	# TV-style follow: pan and zoom toward the ball while it is in flight
	var t_yaw := 0.0
	var t_pitch := deg_to_rad(BASE_PITCH)
	var t_zoom := 1.0
	var following := (state == State.FLIGHT or (state == State.RESULT and state_time < 0.9)) and outcome != "FOUL"
	if following:
		var dz := ball.z - cam_pos.z
		var horiz := Vector2(ball.x, dz).length()
		t_yaw = atan2(ball.x, dz) * 0.8
		var look := -atan2(ball.y - cam_pos.y, horiz)
		t_pitch = lerpf(deg_to_rad(BASE_PITCH), look - deg_to_rad(4.0), 0.9)
		t_zoom = clampf(horiz / 40.0, 1.0, 1.7)
	var k := 1.0 - exp(-(5.0 if following else 3.0) * dt)
	cam_yaw = lerpf(cam_yaw, t_yaw, k)
	cam_pitch = lerpf(cam_pitch, t_pitch, k)
	zoom = lerpf(zoom, t_zoom, k)

func _move_fielders() -> void:
	for i in fielders.size():
		var target := fielder_target[i] as Vector3
		var home := fielder_home[i] as Vector3
		var start_t := FIELDER_REACTION
		var arrive: float = maxf(fielder_arrive[i], start_t + 0.01)
		var k := clampf((flight_t - start_t) / (arrive - start_t), 0.0, 1.0)
		fielders[i] = home.lerp(target, k)

func _move_fielders_home(delta: float) -> void:
	for i in fielders.size():
		var f := fielders[i] as Vector3
		fielders[i] = f.move_toward(fielder_home[i], FIELDER_SPEED * 1.4 * delta)

# ---------------------------------------------------------------- projection
func cam_space(p: Vector3) -> Vector3:
	var d := p - cam_pos
	var cy := cos(cam_yaw)
	var sy := sin(cam_yaw)
	var x1 := d.x * cy - d.z * sy
	var z1 := d.x * sy + d.z * cy
	var c := cos(cam_pitch)
	var s := sin(cam_pitch)
	var zc := z1 * c - d.y * s
	var yc := d.y * c + z1 * s
	return Vector3(x1, yc, zc)

func project(p: Vector3) -> Vector2:
	var q := cam_space(p)
	var z := maxf(q.z, 0.05)
	return Vector2(screen.x * 0.5 + focal * q.x / z, horizon_y - focal * q.y / z) + shake_off

func scale_at(p: Vector3) -> float:
	return focal / maxf(cam_space(p).z, 0.05)

# ---------------------------------------------------------------- drawing
func _draw() -> void:
	_draw_sky()
	_draw_field()
	_draw_fielders()
	_draw_ball()
	_draw_batter()
	_draw_effects()
	_draw_hud()

func _grad_rect(r: Rect2, top: Color, bottom: Color) -> void:
	draw_polygon(PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]),
		PackedColorArray([top, top, bottom, bottom]))

func _draw_sky() -> void:
	var fence_y := project(Vector3(0, 0, FENCE_CENTER)).y
	_grad_rect(Rect2(-50, -50, screen.x + 100, fence_y + 60), Color(0.07, 0.11, 0.27), Color(0.98, 0.55, 0.36))
	# a few stars
	for i in 26:
		var sx := fmod(i * 137.5, screen.x)
		var sy := fmod(i * 53.3, fence_y * 0.5)
		draw_circle(Vector2(sx, sy), 1.2 + (i % 3) * 0.5, Color(1, 1, 1, 0.35 + 0.2 * sin(Time.get_ticks_msec() / 600.0 + i)))
	# distant city skyline silhouette with a tall clock tower
	var base_y := fence_y - project(Vector3(0, FENCE_HEIGHT, FENCE_CENTER)).y + fence_y
	var sky_col := Color(0.16, 0.13, 0.25)
	var x := -20.0
	var i := 0
	while x < screen.x + 20:
		var w := 24.0 + float((i * 37) % 40)
		var h := 30.0 + float((i * 53) % 70)
		draw_rect(Rect2(x, fence_y - 18 - h, w, h + 20), sky_col)
		x += w + 4
		i += 1
	var tx := screen.x * 0.62
	draw_rect(Rect2(tx - 16, fence_y - 175, 32, 160), sky_col)
	draw_colored_polygon(PackedVector2Array([Vector2(tx - 18, fence_y - 175), Vector2(tx + 18, fence_y - 175), Vector2(tx, fence_y - 225)]), sky_col)
	draw_circle(Vector2(tx, fence_y - 150), 7, Color(1.0, 0.85, 0.55, 0.7))
	# light towers
	for side in [-1, 1]:
		var lp := project(Vector3(side * 62, 22, 60))
		var lb := project(Vector3(side * 62, 0, 60))
		draw_line(lb, lp, Color(0.2, 0.2, 0.28), 4)
		draw_rect(Rect2(lp - Vector2(22, 10), Vector2(44, 14)), Color(1, 0.97, 0.85))
		draw_circle(lp, 40, Color(1, 0.95, 0.8, 0.08))

func _draw_field() -> void:
	# ground: everything below the fence line is grass
	var fence_y := project(Vector3(0, 0, FENCE_CENTER)).y
	draw_rect(Rect2(-50, fence_y - 30, screen.x + 100, screen.y - fence_y + 100), Color(0.18, 0.48, 0.22))
	# mowing stripes
	for k in range(1, 9):
		var r0 := k * 10.0
		if k % 2 == 0:
			continue
		var band := PackedVector2Array()
		for j in 21:
			var a := deg_to_rad(lerpf(-45, 45, j / 20.0))
			band.append(project(Vector3(sin(a) * r0, 0, cos(a) * r0)))
		for j in range(20, -1, -1):
			var a := deg_to_rad(lerpf(-45, 45, j / 20.0))
			band.append(project(Vector3(sin(a) * (r0 + 10.0), 0, cos(a) * (r0 + 10.0))))
		draw_colored_polygon(band, Color(0.21, 0.53, 0.25))
	# infield dirt: an arc behind the bases, closed down the foul lines to home
	var dirt := PackedVector2Array()
	for j in 25:
		var a := deg_to_rad(lerpf(-45, 45, j / 24.0))
		dirt.append(project(Vector3(sin(a) * 29.0, 0, cos(a) * 29.0)))
	dirt.append(project(Vector3(1.5, 0, -0.5)))
	dirt.append(project(Vector3(-1.5, 0, -0.5)))
	draw_colored_polygon(dirt, Color(0.72, 0.5, 0.32))
	# infield grass diamond
	var bp := BASE_PATH * 0.707
	var inner := PackedVector2Array([
		project(Vector3(0, 0, 2.5)), project(Vector3(bp - 2.5, 0, bp)),
		project(Vector3(0, 0, 2 * bp - 3.0)), project(Vector3(-bp + 2.5, 0, bp))])
	draw_colored_polygon(inner, Color(0.2, 0.5, 0.24))
	# foul lines
	for side in [-1, 1]:
		var far := Vector3(side * FENCE_LINES * 0.707, 0, FENCE_LINES * 0.707)
		draw_line(project(Vector3(0, 0, 0)), project(far), Color(1, 1, 1, 0.9), 2.0)
		draw_line(project(far), project(far + Vector3(0, 7, 0)), Color(1, 0.9, 0.2), 3.0)
	# bases
	for b in [Vector3(bp, 0, bp), Vector3(0, 0, 2 * bp), Vector3(-bp, 0, bp)]:
		_draw_ground_square(b, 0.4, Color(1, 1, 1))
	# pitcher's rubber area
	_draw_ground_square(Vector3(0, 0, 14.0), 1.2, Color(0.76, 0.55, 0.36))
	# outfield fence
	var top := PackedVector2Array()
	var bot := PackedVector2Array()
	for k in 31:
		var a := lerpf(-45.0, 45.0, k / 30.0)
		var r := _fence_at(a)
		var gp := Vector3(sin(deg_to_rad(a)) * r, 0, cos(deg_to_rad(a)) * r)
		bot.append(project(gp))
		top.append(project(gp + Vector3(0, FENCE_HEIGHT, 0)))
	var wall := PackedVector2Array(top)
	for k in range(bot.size() - 1, -1, -1):
		wall.append(bot[k])
	draw_colored_polygon(wall, Color(0.1, 0.26, 0.45))
	draw_polyline(top, Color(1.0, 0.8, 0.2), 2.0)
	# distance marker in centre
	var mk := project(Vector3(0, FENCE_HEIGHT * 0.5, FENCE_CENTER))
	draw_string(font, mk + Vector2(-20, 6), "300", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.8))
	# home plate area and mat
	var dirt_home := PackedVector2Array()
	for j in 24:
		var a := TAU * j / 24.0
		dirt_home.append(project(Vector3(cos(a) * 3.6, 0, sin(a) * 3.6 - 0.4)))
	draw_colored_polygon(dirt_home, Color(0.72, 0.5, 0.32))
	# strike mat behind the plate (slowpitch)
	var mat := PackedVector2Array([project(Vector3(-0.3, 0, 0.0)), project(Vector3(0.3, 0, 0.0)),
		project(Vector3(0.3, 0, -0.65)), project(Vector3(-0.3, 0, -0.65))])
	draw_colored_polygon(mat, Color(0.25, 0.25, 0.3))
	var plate := PackedVector2Array([project(Vector3(-0.22, 0, 0.22)), project(Vector3(0.22, 0, 0.22)),
		project(Vector3(0.22, 0, 0.0)), project(Vector3(0, 0, -0.22)), project(Vector3(-0.22, 0, 0.0))])
	draw_colored_polygon(plate, Color(0.97, 0.97, 0.97))
	# batter's boxes
	for side in [-1, 1]:
		var bx := PackedVector2Array([project(Vector3(side * 0.4, 0, 0.9)), project(Vector3(side * 1.3, 0, 0.9)),
			project(Vector3(side * 1.3, 0, -0.9)), project(Vector3(side * 0.4, 0, -0.9)), project(Vector3(side * 0.4, 0, 0.9))])
		draw_polyline(bx, Color(1, 1, 1, 0.75), 2.0)

func _draw_ground_square(c: Vector3, s: float, col: Color) -> void:
	draw_colored_polygon(PackedVector2Array([project(c + Vector3(-s, 0, 0)), project(c + Vector3(0, 0, s)),
		project(c + Vector3(s, 0, 0)), project(c + Vector3(0, 0, -s))]), col)

func _draw_person(feet: Vector3, jersey: Color, height := 1.8, glove := false) -> void:
	var sc := scale_at(feet)
	var f := project(feet)
	var h := height * sc
	var w := 0.45 * sc
	draw_circle(f, w * 0.7, Color(0, 0, 0, 0.25))  # shadow
	draw_rect(Rect2(f.x - w * 0.35, f.y - h * 0.48, w * 0.7, h * 0.48), Color(0.9, 0.9, 0.92))   # pants
	draw_rect(Rect2(f.x - w * 0.5, f.y - h * 0.82, w, h * 0.38), jersey)                          # shirt
	draw_circle(Vector2(f.x, f.y - h * 0.9), w * 0.32, Color(0.92, 0.74, 0.6))                      # head
	draw_rect(Rect2(f.x - w * 0.36, f.y - h * 1.0, w * 0.72, h * 0.07), jersey.darkened(0.3))       # cap
	if glove:
		draw_circle(Vector2(f.x + w * 0.6, f.y - h * 0.6), w * 0.25, Color(0.55, 0.33, 0.15))

func _draw_fielders() -> void:
	var order := range(fielders.size())
	order.sort_custom(func(a, b): return (fielders[a] as Vector3).z > (fielders[b] as Vector3).z)
	for i in order:
		var f := fielders[i] as Vector3
		var arms_up: bool = state == State.FLIGHT and i == catch_fielder and flight_t > catch_time - 0.5
		_draw_person(f, Color(0.78, 0.15, 0.2), 1.8, true)
		if arms_up:
			var p := project(f + Vector3(0, 2.1, 0))
			draw_circle(p, maxf(scale_at(f) * 0.15, 2.0), Color(0.55, 0.33, 0.15))

func _draw_ball() -> void:
	if not ball_visible:
		return
	var r := maxf(0.06 * scale_at(ball), 3.5)
	# shadow on the ground
	var sh := project(Vector3(ball.x, 0, ball.z))
	draw_set_transform(sh, 0, Vector2(1, 0.35))
	draw_circle(Vector2.ZERO, r * 1.1, Color(0, 0, 0, 0.3))
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	# trail
	for k in trail.size():
		var tp := project(trail[k])
		var alpha := float(k) / trail.size() * 0.4
		draw_circle(tp, r * (0.4 + 0.6 * float(k) / trail.size()), Color(1, 1, 0.85, alpha))
	var p := project(ball)
	var col := Color(1.0, 0.95, 0.25) if not pitch_golden else Color(1.0, 0.75, 0.1)
	if pitch_golden:
		draw_circle(p, r * 2.4, Color(1, 0.8, 0.2, 0.25 + 0.15 * sin(Time.get_ticks_msec() / 80.0)))
	draw_circle(p, r, col)
	draw_arc(p, r * 0.65, 0.4, 2.6, 8, Color(0.85, 0.2, 0.2), maxf(r * 0.12, 1.0))

func _bat_angle() -> float:
	# yaw of the bat in the horizontal plane, degrees. 0 = pointing across the plate (+x)
	if swing_t < 0.0:
		return -150.0
	var t := swing_t
	if t < SWING_TO_CONTACT:
		var k := t / SWING_TO_CONTACT
		return lerpf(-150.0, 0.0, k * k)
	var k2 := clampf((t - SWING_TO_CONTACT) / (SWING_TIME - SWING_TO_CONTACT), 0.0, 1.0)
	return lerpf(0.0, 175.0, 1.0 - pow(1.0 - k2, 2.0))

func _draw_batter() -> void:
	var bx := -0.95
	var feet_a := Vector3(bx, 0, -0.35)
	var feet_b := Vector3(bx, 0, 0.4)
	var hip := Vector3(bx, 0.95, 0.0)
	var chest := Vector3(bx, 1.4, 0.0)
	var head := Vector3(bx, 1.68, -0.02)
	var sc := scale_at(hip)
	var jersey := Color(0.1, 0.33, 0.7)
	draw_circle(project(Vector3(bx, 0, 0)), sc * 0.35, Color(0, 0, 0, 0.25))
	draw_line(project(feet_a), project(hip), Color(0.92, 0.92, 0.95), sc * 0.16)
	draw_line(project(feet_b), project(hip), Color(0.92, 0.92, 0.95), sc * 0.16)
	draw_circle(project(feet_a), sc * 0.08, Color(0.1, 0.1, 0.1))
	draw_circle(project(feet_b), sc * 0.08, Color(0.1, 0.1, 0.1))
	draw_line(project(hip), project(chest), jersey, sc * 0.36)
	draw_circle(project(chest), sc * 0.2, jersey)
	draw_circle(project(head), sc * 0.13, Color(0.92, 0.74, 0.6))
	draw_circle(project(head + Vector3(0, 0.04, 0)), sc * 0.14, jersey.darkened(0.35))  # helmet
	# hands and bat
	var ang := deg_to_rad(_bat_angle())
	var swinging := swing_t >= 0.0
	var hands: Vector3
	var dir: Vector3
	if not swinging:
		hands = Vector3(bx + 0.25, 1.25, -0.15)
		dir = Vector3(-0.15, 0.95, -0.28).normalized()
	else:
		var k := clampf(swing_t / SWING_TIME, 0.0, 1.0)
		hands = Vector3(bx + 0.3 + 0.15 * sin(k * PI), 1.05 + 0.1 * cos(k * PI), lerpf(-0.15, 0.2, k))
		dir = Vector3(cos(ang), -0.12, sin(ang)).normalized()
	draw_line(project(chest + Vector3(0, 0.05, 0)), project(hands), Color(0.92, 0.74, 0.6), sc * 0.09)
	var tip := hands + dir * 0.86
	var knob := project(hands)
	var tp := project(tip)
	draw_line(knob, tp, Color(0.85, 0.85, 0.9), maxf(scale_at(tip) * 0.07, 4.0))
	draw_line(knob.lerp(tp, 0.5), tp, Color(0.95, 0.4, 0.15), maxf(scale_at(tip) * 0.08, 5.0))
	draw_circle(knob, sc * 0.06, Color(0.15, 0.15, 0.15))

func _draw_effects() -> void:
	for p in particles:
		if p.t < 0.0:
			continue
		var a: float = 1.0 - p.t / p.life
		var c: Color = p.color
		c.a = a
		draw_circle(p.p, p.size, c)
	if flash > 0.0:
		draw_rect(Rect2(Vector2.ZERO, screen), Color(1, 1, 0.9, flash * 0.35))

func _text(pos: Vector2, s: String, size: int, col: Color, align := HORIZONTAL_ALIGNMENT_CENTER, width := -1.0) -> void:
	var w := width if width > 0 else screen.x
	var x := pos.x - (w * 0.5 if align == HORIZONTAL_ALIGNMENT_CENTER else 0.0)
	draw_string_outline(font, Vector2(x, pos.y), s, align, w, size, maxi(size / 7, 3), Color(0.03, 0.05, 0.12, col.a))
	draw_string(font, Vector2(x, pos.y), s, align, w, size, col)

func _draw_hud() -> void:
	var top := 70.0
	if state != State.TITLE:
		_text(Vector2(28, top), "SCORE", 22, Color(0.8, 0.86, 1.0), HORIZONTAL_ALIGNMENT_LEFT, 300)
		_text(Vector2(28, top + 44), str(score), 44, Color(1, 1, 1), HORIZONTAL_ALIGNMENT_LEFT, 300)
		_text(Vector2(screen.x - 328, top), "BEST %d" % best, 22, Color(0.8, 0.86, 1.0), HORIZONTAL_ALIGNMENT_RIGHT, 300)
		# outs left as balls
		var left := OUTS_PER_GAME - outs
		for k in OUTS_PER_GAME:
			var c := Vector2(screen.x - 40 - k * 26, top + 32)
			draw_circle(c, 9, Color(1, 0.95, 0.3) if k < left else Color(1, 1, 1, 0.18))
		_text(Vector2(screen.x - 328, top + 68), "OUTS LEFT", 18, Color(0.8, 0.86, 1.0, 0.8), HORIZONTAL_ALIGNMENT_RIGHT, 300)
		if streak > 0:
			_text(Vector2(screen.x * 0.5, top + 130), "HR STREAK x%d" % min(streak + 1, 5) + " NEXT", 26, Color(1.0, 0.78, 0.2))
		if pitch_golden and state in [State.WINDUP, State.PITCH]:
			_text(Vector2(screen.x * 0.5, top + 170), "GOLDEN BALL: HOMER FOR +500 AND AN OUT BACK", 22, Color(1.0, 0.85, 0.3))
	# timing meter
	if last_timing_show > 0.0 and state != State.TITLE:
		var a := minf(last_timing_show, 1.0)
		var cy := screen.y - 120
		var w := screen.x * 0.6
		var x0 := screen.x * 0.5 - w * 0.5
		draw_rect(Rect2(x0, cy - 8, w, 16), Color(1, 1, 1, 0.18 * a))
		draw_rect(Rect2(screen.x * 0.5 - w * PERFECT_WINDOW / HIT_WINDOW * 0.5, cy - 8, w * PERFECT_WINDOW / HIT_WINDOW, 16), Color(1, 0.85, 0.2, 0.7 * a))
		var mx := screen.x * 0.5 + last_timing * w * 0.5
		draw_rect(Rect2(mx - 3, cy - 16, 6, 32), Color(1, 1, 1, a))
		_text(Vector2(x0, cy + 40), "EARLY", 18, Color(1, 1, 1, 0.7 * a), HORIZONTAL_ALIGNMENT_LEFT, 200)
		_text(Vector2(x0 + w - 200, cy + 40), "LATE", 18, Color(1, 1, 1, 0.7 * a), HORIZONTAL_ALIGNMENT_RIGHT, 200)
	# popups
	for p in popups:
		var k: float = p.t / p.life
		var pop := 1.0 + 0.35 * maxf(0.0, 1.0 - p.t * 8.0)
		var c: Color = p.color
		c.a = 1.0 - maxf(0.0, (k - 0.7) / 0.3)
		var pos: Vector2 = Vector2(screen.x * 0.5, screen.y * 0.36) + p.offset + Vector2(0, -40.0 * k)
		_text(pos, p.text, int(p.size * pop), c)
	match state:
		State.TITLE:
			draw_rect(Rect2(Vector2.ZERO, screen), Color(0.02, 0.04, 0.1, 0.55))
			_text(Vector2(screen.x * 0.5, screen.y * 0.27), "SLOWPITCH", 92, Color(1.0, 0.85, 0.25))
			_text(Vector2(screen.x * 0.5, screen.y * 0.27 + 96), "DERBY", 110, Color(1, 1, 1))
			_text(Vector2(screen.x * 0.5, screen.y * 0.27 + 150), "KHABANA GAMES", 24, Color(0.75, 0.82, 1.0))
			var rules := ["Tap anywhere to swing.", "Time it as the ball drops into the zone.", "Home runs score their distance in feet.", "Homer in a row to multiply your score.", "You get %d outs. Make them count." % OUTS_PER_GAME]
			for k in rules.size():
				_text(Vector2(screen.x * 0.5, screen.y * 0.52 + k * 44), rules[k], 28, Color(1, 1, 1, 0.92))
			var blink := 0.6 + 0.4 * sin(Time.get_ticks_msec() / 250.0)
			_text(Vector2(screen.x * 0.5, screen.y * 0.82), "TAP TO PLAY", 52, Color(1, 0.85, 0.25, blink))
			if best > 0:
				_text(Vector2(screen.x * 0.5, screen.y * 0.82 + 56), "BEST %d" % best, 28, Color(1, 1, 1, 0.8))
		State.GAME_OVER:
			draw_rect(Rect2(Vector2.ZERO, screen), Color(0.02, 0.04, 0.1, 0.65))
			_text(Vector2(screen.x * 0.5, screen.y * 0.28), "GAME OVER", 84, Color(1, 1, 1))
			_text(Vector2(screen.x * 0.5, screen.y * 0.4), str(score), 120, Color(1.0, 0.85, 0.25))
			var lines := ["Home runs: %d" % homers, "Longest: %d ft" % longest_ft]
			if score >= best and score > 0:
				lines.push_front("NEW BEST!")
			for k in lines.size():
				_text(Vector2(screen.x * 0.5, screen.y * 0.5 + k * 50), lines[k], 34, Color(1, 1, 1, 0.92))
			if state_time > 1.0:
				var blink2 := 0.6 + 0.4 * sin(Time.get_ticks_msec() / 250.0)
				_text(Vector2(screen.x * 0.5, screen.y * 0.78), "TAP TO PLAY AGAIN", 46, Color(1, 0.85, 0.25, blink2))
		State.WINDUP, State.PITCH:
			if pitch_count <= 2 and not swung:
				_text(Vector2(screen.x * 0.5, screen.y - 60), "TAP TO SWING", 34, Color(1, 1, 1, 0.75))
