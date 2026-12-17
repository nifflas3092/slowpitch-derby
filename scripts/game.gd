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
const FENCE_CENTER := 91.0          # metres (300 ft)
const FENCE_LINES := 82.0           # metres (270 ft)
const FENCE_HEIGHT := 2.6
const FIELDER_SPEED := 5.6
const FIELDER_REACTION := 0.6
const FLIGHT_PLAYBACK := 1.7        # play ball flights faster than real time
const BASE_PATH := 19.8             # 65 ft bases
# Pick-a-slugger: original made-up hitters with different strengths
const SLUGGERS := [
	{"name": "THE CAPTAIN", "skin": "", "tag": "ALL-ROUNDER", "power": 0.0, "window": 0.20, "perfect": 0.035, "gold": 0.13, "bars": [3, 3, 3]},
	{"name": "BIG MO", "skin": "purple", "tag": "MOONSHOT POWER", "power": 4.5, "window": 0.16, "perfect": 0.03, "gold": 0.13, "bars": [5, 2, 3]},
	{"name": "STEADY EDDIE", "skin": "green", "tag": "NEVER MISSES", "power": -3.0, "window": 0.26, "perfect": 0.05, "gold": 0.13, "bars": [2, 5, 3]},
	{"name": "GOLDIE", "skin": "gold", "tag": "LUCKY CHARM", "power": 0.0, "window": 0.19, "perfect": 0.035, "gold": 0.33, "bars": [3, 3, 5]},
]
var slugger_idx := 0
var HIT_WINDOW := 0.20
var PERFECT_WINDOW := 0.035
var GOLDEN_CHANCE := 0.13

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
var music: AudioStreamPlayer
# SpriteCook pixel sprites: [file, height in metres the whole image covers, feet anchor x as a fraction of width]
const SPRITES := {
	"stance": ["res://sprites/batter_stance.png", 2.4, 0.49],
	"contact": ["res://sprites/batter_contact.png", 1.95, 0.35],
	"follow": ["res://sprites/batter_follow.png", 2.05, 0.6],
	"fielder": ["res://sprites/fielder.png", 1.5, 0.5],
}
var tex := {}

func _ready() -> void:
	var ff := load("res://fonts/PressStart2P.woff") as FontFile
	if ff:
		ff.antialiasing = TextServer.FONT_ANTIALIASING_NONE
		ff.hinting = TextServer.HINTING_NONE
		ff.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
		font = ff
	else:
		font = ThemeDB.fallback_font
	randomize()
	for n in ["crack", "thud", "whoosh", "pop", "cheer", "blip", "out", "fanfare"]:
		sfx[n] = load("res://audio/%s.wav" % n)
	for i in 6:
		var p := AudioStreamPlayer.new()
		add_child(p)
		players.append(p)
	music = AudioStreamPlayer.new()
	var m := load("res://audio/music.ogg") as AudioStreamOggVorbis
	if m:
		m.loop = true
		music.stream = m
	music.volume_db = -9.0
	add_child(music)
	for k in SPRITES:
		if ResourceLoader.exists(SPRITES[k][0]):
			tex[k] = load(SPRITES[k][0])
		for sk in ["purple", "green", "gold"]:
			var alt: String = SPRITES[k][0].replace(".png", "_%s.png" % sk)
			if ResourceLoader.exists(alt):
				tex[k + "_" + sk] = load(alt)
	_setup_fielders()
	_load_best()
	if OS.has_feature("web"):
		var q = JavaScriptBridge.eval("window.location.search")
		autoplay = q is String and q.contains("auto")
		if q is String and q.contains("paper"):   # testing: jump to the results page
			homers = 5; score = 2345; longest_ft = 342; slugger_idx = 1
			state = State.GAME_OVER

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
		tap_x = event.position.x / get_viewport_rect().size.x
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_SPACE, KEY_ENTER]:
		pressed = true
		tap_x = 0.5
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_LEFT, KEY_RIGHT] and state == State.TITLE:
		_cycle_slugger(-1 if event.keycode == KEY_LEFT else 1)
	if pressed:
		_on_tap()

var tap_x := 0.5

func _cycle_slugger(d: int) -> void:
	slugger_idx = (slugger_idx + d + SLUGGERS.size()) % SLUGGERS.size()
	play("blip", -2.0, 1.2)

func _on_tap() -> void:
	if state == State.TITLE and (tap_x < 0.25 or tap_x > 0.75):
		_cycle_slugger(-1 if tap_x < 0.25 else 1)
		return
	match state:
		State.TITLE, State.GAME_OVER:
			if state == State.GAME_OVER and state_time < 1.0:
				return
			play("blip")
			if music.stream and not music.playing:
				music.play()
			_new_game()
		State.WINDUP, State.PITCH:
			if not swung:
				_swing()

func _apply_slugger() -> void:
	var sl: Dictionary = SLUGGERS[slugger_idx]
	HIT_WINDOW = sl.window
	PERFECT_WINDOW = sl.perfect
	GOLDEN_CHANCE = sl.gold

func _new_game() -> void:
	_apply_slugger()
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
		_popup("PERFECT!", Color(1.0, 0.86, 0.2), 24)
	elif q > 0.55:
		play("crack", -2.0, randf_range(0.9, 1.0))
		_popup("EARLY" if err < 0 else "LATE", Color(0.9, 0.95, 1.0), 16, Vector2(0, screen.y * 0.5))
	else:
		play("thud", 0.0)
		_popup("WAY EARLY" if err < 0 else "WAY LATE", Color(0.8, 0.85, 0.9), 8, Vector2(0, screen.y * 0.5))
	_burst(project(bpos), 14 + int(q * 26), Color(1, 0.95, 0.7))

## Turns swing timing error (seconds, < 0 early) into [speed, launch, spray, perfect, quality].
func _hit_params(err: float, strike: bool) -> Array:
	var q := 1.0 - absf(err) / HIT_WINDOW
	if not strike:
		q *= 0.75
	var perfect := absf(err) <= PERFECT_WINDOW and strike
	var speed := 21.0 + 30.0 * pow(q, 0.55) + randf_range(-1.5, 1.5) + float(SLUGGERS[slugger_idx].power) * q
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
			_popup(title, Color(1.0, 0.85, 0.25), 24 if not pitch_golden else 16, Vector2(0, -140))
			_popup("%d FT" % outcome_dist_ft + ("  x%d STREAK" % mult if mult > 1 else ""), Color(1, 1, 1), 8, Vector2(0, -60))
			if pitch_golden:
				_popup("+1 OUT BACK", Color(1.0, 0.9, 0.4), 8, Vector2(0, 0))
			play("cheer", -3.0)
			play("fanfare", -4.0)
			_fireworks()
		"1B", "2B", "3B":
			streak = 0
			gained = {"1B": 25, "2B": 60, "3B": 100}[outcome]
			_popup({"1B": "SINGLE", "2B": "DOUBLE", "3B": "TRIPLE"}[outcome], Color(0.6, 0.95, 1.0), 24, Vector2(0, -120))
			play("cheer", -14.0, 1.1)
		"FOUL":
			_popup("FOUL BALL", Color(0.85, 0.85, 0.9), 16, Vector2(0, -120))
		"OUT_FLY", "OUT_GROUND", "MISS", "STRIKE":
			streak = 0
			outs += 1
			var label: String = {"OUT_FLY": "CAUGHT!", "OUT_GROUND": "GROUNDED OUT", "MISS": "WHIFF!", "STRIKE": "CALLED STRIKE"}[outcome]
			_popup(label, Color(1.0, 0.45, 0.4), 16, Vector2(0, -120))
			play("out", -8.0)
		"BALL":
			_popup("BALL", Color(0.8, 0.9, 1.0), 16, Vector2(0, -120))
	if gained > 0:
		score += gained
		_popup("+%d" % gained, Color(1, 1, 1), 16, Vector2(0, 70))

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
	screen = get_viewport_rect().size * PX
	scale = Vector2.ONE / PX
	horizon_y = screen.y * 0.53
	focal = screen.x * 1.42 * zoom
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

# ---- pixel helpers: the whole game renders at 1/3 resolution, so 3 units = 1 screen pixel
const PX := 3.0
const INK := Color(0.07, 0.05, 0.12)
var outline_pass := false

func _snap(v: Vector2) -> Vector2:
	return (v / PX).floor() * PX

func _L(a: Vector2, b: Vector2, col: Color, w: float) -> void:
	if outline_pass:
		draw_line(a, b, INK, w + PX * 2.0)
		draw_circle(a, (w + PX * 2.0) * 0.5, INK)
		draw_circle(b, (w + PX * 2.0) * 0.5, INK)
	else:
		draw_line(a, b, col, w)
		draw_circle(a, w * 0.5, col)
		draw_circle(b, w * 0.5, col)

func _C(c: Vector2, r: float, col: Color) -> void:
	if outline_pass:
		draw_circle(c, r + PX, INK)
	else:
		draw_circle(c, r, col)

func _R(r: Rect2, col: Color) -> void:
	if outline_pass:
		draw_rect(r.grow(PX), INK)
	else:
		draw_rect(r, col)

const SKY_BANDS := [Color(0.13, 0.33, 0.85), Color(0.18, 0.42, 0.9), Color(0.24, 0.52, 0.94), Color(0.31, 0.61, 0.97),
	Color(0.4, 0.7, 0.99), Color(0.5, 0.78, 1.0), Color(0.62, 0.85, 1.0), Color(0.74, 0.91, 1.0), Color(0.86, 0.95, 1.0)]

func _draw_sky() -> void:
	var fence_y := project(Vector3(0, 0, FENCE_CENTER)).y
	var top := -60.0
	var span := fence_y - top
	# hard colour bands with a dithered seam, like a 16-bit sunset
	var nb := SKY_BANDS.size()
	for b in nb:
		var y0 := top + span * pow(float(b) / nb, 0.8)
		var y1 := top + span * pow(float(b + 1) / nb, 0.8)
		draw_rect(Rect2(-60, y0, screen.x + 120, y1 - y0 + 1), SKY_BANDS[b])
		if b + 1 < nb:
			var yy := floorf(y1 / PX) * PX
			var nxt: Color = SKY_BANDS[b + 1]
			var x := -60.0 + fmod(b * PX, PX * 2.0)
			while x < screen.x + 60:
				draw_rect(Rect2(x, yy - PX * 2.0, PX, PX), nxt)
				draw_rect(Rect2(x + PX, yy - PX * 4.0, PX, PX), nxt)
				x += PX * 4.0
	if fence_y < -100:
		return
	# chunky drifting clouds
	var drift := Time.get_ticks_msec() / 1000.0 * 6.0
	for i in 6:
		var cxp := fmod(i * 173.0 + drift * (1.0 + i * 0.15) - cam_yaw * 260.0, screen.x + 360.0) - 180.0
		var cyp := top + span * (0.18 + 0.11 * (i % 3))
		var cw := 120.0 + (i * 47) % 90
		var puffs := [[0.0, 0.0, 0.5], [0.3, -0.18, 0.42], [-0.32, 0.05, 0.36], [0.6, 0.06, 0.3]]
		for pf in puffs:
			var c := _snap(Vector2(cxp + pf[0] * cw, cyp + pf[1] * cw))
			var rr: float = pf[2] * cw * 0.5
			draw_circle(c + Vector2(0, PX * 2), rr, Color(0.72, 0.82, 0.95))
			draw_circle(c, rr, Color(1, 1, 1))
	# city skyline with lit windows and a tall clock tower, panning a little with the camera
	var pan := -cam_yaw * screen.x * 0.35
	var sky_col := Color(0.55, 0.66, 0.82)
	var win_col := Color(0.75, 0.84, 0.95)
	var x := -120.0 + fmod(pan, 1.0)
	var i := 0
	while x < screen.x + 120:
		var w := floorf((30.0 + float((i * 37) % 42)) / PX) * PX
		var h := floorf((36.0 + float((i * 53) % 84)) / PX) * PX
		var bx := floorf((x + pan) / PX) * PX
		draw_rect(Rect2(bx, fence_y - 24 - h, w, h + 30), sky_col)
		# windows
		var wy := fence_y - 24 - h + PX * 3
		while wy < fence_y - 30:
			var wx := bx + PX * 2
			while wx < bx + w - PX * 2:
				if (int(wx / PX) * 7 + int(wy / PX) * 13 + i) % 5 == 0:
					draw_rect(Rect2(wx, wy, PX, PX), win_col)
				wx += PX * 3
			wy += PX * 4
		x += w + PX * 2
		i += 1
	var tx := floorf((screen.x * 0.62 + pan) / PX) * PX
	draw_rect(Rect2(tx - 15, fence_y - 190, 30, 170), sky_col)
	draw_rect(Rect2(tx - 21, fence_y - 196, 42, 9), sky_col)
	draw_colored_polygon(PackedVector2Array([Vector2(tx - 18, fence_y - 196), Vector2(tx + 18, fence_y - 196), Vector2(tx, fence_y - 250)]), sky_col)
	draw_rect(Rect2(tx - 6, fence_y - 172, 12, 12), win_col)
	draw_rect(Rect2(tx - 3, fence_y - 169, 3, 6), sky_col)
	# light towers
	for side in [-1, 1]:
		var lp := project(Vector3(side * 62, 24, 70))
		var lb := project(Vector3(side * 62, 0, 70))
		draw_line(lb, lp, Color(0.18, 0.16, 0.26), 6)
		draw_rect(Rect2(_snap(lp - Vector2(24, 12)), Vector2(48, 15)), Color(1, 0.97, 0.8))
		draw_rect(Rect2(_snap(lp - Vector2(24, 12)), Vector2(48, 3)), Color(0.18, 0.16, 0.26))
		
const CROWD := [Color(0.9, 0.2, 0.25), Color(0.95, 0.95, 0.95), Color(0.2, 0.45, 0.9), Color(1.0, 0.8, 0.2), Color(0.95, 0.6, 0.45), Color(0.4, 0.75, 0.4)]

func _draw_stands() -> void:
	# a low wedge of bleachers behind the outfield fence, packed with fans
	var back := PackedVector2Array()
	var front := PackedVector2Array()
	for k in 31:
		var a := lerpf(-45.0, 45.0, k / 30.0)
		var r := _fence_at(a) + 4.0
		var d := Vector3(sin(deg_to_rad(a)), 0, cos(deg_to_rad(a)))
		front.append(project(d * r + Vector3(0, FENCE_HEIGHT, 0)))
		back.append(project(d * (r + 14.0) + Vector3(0, 9.0, 0)))
	var poly := PackedVector2Array(back)
	for k in range(front.size() - 1, -1, -1):
		poly.append(front[k])
	draw_colored_polygon(poly, Color(0.2, 0.17, 0.3))
	var bounce := int(Time.get_ticks_msec() / 180)
	for k in 46:
		var a := lerpf(-44.0, 44.0, k / 45.0)
		for row in 4:
			var r := _fence_at(a) + 6.0 + row * 3.2
			var d := Vector3(sin(deg_to_rad(a)), 0, cos(deg_to_rad(a)))
			var p := _snap(project(d * r + Vector3(0, FENCE_HEIGHT + 1.2 + row * 1.6, 0)))
			var hsh := (k * 31 + row * 17) % CROWD.size()
			var hop := PX if (state == State.RESULT and outcome == "HR" and (k + row + bounce) % 2 == 0) else 0.0
			draw_rect(Rect2(p.x, p.y - hop, PX, PX * 2), CROWD[hsh])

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
		draw_line(project(Vector3(0, 0, 0)), project(far), Color(1, 1, 1, 0.9), 3.0)
		draw_line(project(far), project(far + Vector3(0, 7, 0)), Color(1, 0.9, 0.2), 4.0)
	# bases
	for b in [Vector3(bp, 0, bp), Vector3(0, 0, 2 * bp), Vector3(-bp, 0, bp)]:
		_draw_ground_square(b, 0.4, Color(1, 1, 1))
	# pitcher's rubber area
	_draw_ground_square(Vector3(0, 0, 14.0), 1.2, Color(0.76, 0.55, 0.36))
	_draw_stands()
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
	draw_colored_polygon(wall, Color(0.1, 0.42, 0.24))
	_draw_ad_panels()
	draw_polyline(top, Color(1.0, 0.85, 0.2), 3.0)
	# distance marker in centre
	var mk := project(Vector3(0, FENCE_HEIGHT * 0.5, FENCE_CENTER))
	# home plate area and mat
	var dirt_home := PackedVector2Array()
	for j in 24:
		var a := TAU * j / 24.0
		dirt_home.append(project(Vector3(cos(a) * 3.6, 0, sin(a) * 3.6 - 0.4)))
	draw_colored_polygon(dirt_home, Color(0.72, 0.5, 0.32))
	# pebbly dirt speckle in the foreground, like a tiled 16-bit floor
	var sy0 := floorf(project(Vector3(0, 0, 1.5)).y / PX) * PX
	var yy := sy0
	var row := 0
	while yy < screen.y + PX:
		var xx := fmod(row * 7.0 * PX, PX * 11.0)
		while xx < screen.x:
			draw_rect(Rect2(xx, yy, PX, PX), Color(0.6, 0.4, 0.26) if (row + int(xx)) % 3 else Color(0.8, 0.6, 0.4))
			xx += PX * 11.0
		yy += PX * 3.0
		row += 1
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
		draw_polyline(bx, Color(1, 1, 1, 0.8), 3.0)

const AD_COLORS := [Color(0.95, 0.2, 0.2), Color(1.0, 0.82, 0.15), Color(0.15, 0.4, 0.95), Color(1, 1, 1), Color(0.95, 0.45, 0.1)]

## Sponsor boards along the outfield wall. Blank placeholders for now: real ads can replace them later.
func _draw_ad_panels() -> void:
	for k in 9:
		var a0 := lerpf(-42.0, 42.0, k / 9.0) + 1.0
		var a1 := a0 + 7.5
		var pts := PackedVector2Array()
		for a in [a0, a1]:
			var r := _fence_at(a) - 0.05
			pts.append(project(Vector3(sin(deg_to_rad(a)) * r, FENCE_HEIGHT * 0.2, cos(deg_to_rad(a)) * r)))
		for a in [a1, a0]:
			var r := _fence_at(a) - 0.05
			pts.append(project(Vector3(sin(deg_to_rad(a)) * r, FENCE_HEIGHT * 0.85, cos(deg_to_rad(a)) * r)))
		var col: Color = AD_COLORS[k % AD_COLORS.size()]
		draw_colored_polygon(pts, col)
		# a simple stripe "logo" so each board reads as a sign
		var mid := (pts[0] + pts[2]) * 0.5
		var w := absf(pts[1].x - pts[0].x)
		draw_rect(Rect2(_snap(mid - Vector2(w * 0.3, PX * 0.5)), Vector2(w * 0.6, PX)), Color(1, 1, 1) if col != Color(1, 1, 1) else Color(0.1, 0.2, 0.5))
	# centre field scoreboard tower above the stands
	var base := project(Vector3(0, 9.0, FENCE_CENTER + 16.0))
	var sc := scale_at(Vector3(0, 9.0, FENCE_CENTER + 16.0))
	var bw := maxf(sc * 22.0, 60.0)
	var bh := maxf(sc * 8.0, 24.0)
	var r := Rect2(_snap(base - Vector2(bw * 0.5, bh)), Vector2(floorf(bw / PX) * PX, floorf(bh / PX) * PX))
	draw_rect(r.grow(PX), INK)
	draw_rect(r, Color(0.1, 0.12, 0.2))
	draw_rect(Rect2(r.position + Vector2(PX, PX), Vector2(r.size.x - PX * 2, PX)), Color(1.0, 0.85, 0.2))
	draw_line(Vector2(r.position.x + r.size.x * 0.2, r.end.y), project(Vector3(-4, 0, FENCE_CENTER + 16.0)), INK, PX * 2)
	draw_line(Vector2(r.position.x + r.size.x * 0.8, r.end.y), project(Vector3(4, 0, FENCE_CENTER + 16.0)), INK, PX * 2)
	if r.size.x > 120:
		_text(Vector2(r.position.x + r.size.x * 0.5, r.position.y + r.size.y * 0.5 + 12), "HR %d" % homers, 8, Color(1.0, 0.6, 0.2))

func _draw_ground_square(c: Vector3, s: float, col: Color) -> void:
	draw_colored_polygon(PackedVector2Array([project(c + Vector3(-s, 0, 0)), project(c + Vector3(0, 0, s)),
		project(c + Vector3(s, 0, 0)), project(c + Vector3(0, 0, -s))]), col)

func _draw_person(feet: Vector3, jersey: Color, height := 1.8, glove := false, arms_up := false) -> void:
	var sc := scale_at(feet)
	var f := project(feet)
	var h := height * sc
	var w := maxf(0.45 * sc, PX * 2)
	if not outline_pass:
		draw_rect(Rect2(_snap(f - Vector2(w * 0.7, PX)), Vector2(w * 1.4, PX * 2)), Color(0, 0, 0, 0.3))
	_R(Rect2(_snap(Vector2(f.x - w * 0.35, f.y - h * 0.48)), Vector2(w * 0.7, h * 0.48)), Color(0.93, 0.93, 0.96))  # pants
	_R(Rect2(_snap(Vector2(f.x - w * 0.5, f.y - h * 0.82)), Vector2(w, h * 0.38)), jersey)                       # shirt
	_C(Vector2(f.x, f.y - h * 0.9), maxf(w * 0.32, PX), Color(0.96, 0.75, 0.58))                                # head
	_R(Rect2(_snap(Vector2(f.x - w * 0.36, f.y - h * 1.0)), Vector2(w * 0.72, maxf(h * 0.07, PX))), jersey.darkened(0.35))  # cap
	if glove:
		var gp := Vector2(f.x + w * 0.65, f.y - h * (1.05 if arms_up else 0.6))
		_C(gp, maxf(w * 0.25, PX), Color(0.6, 0.35, 0.15))

func _draw_fielders() -> void:
	var order := range(fielders.size())
	order.sort_custom(func(a, b): return (fielders[a] as Vector3).z > (fielders[b] as Vector3).z)
	if tex.has("fielder"):
		for i in order:
			var f := fielders[i] as Vector3
			var sp := project(f)
			var sc := scale_at(f)
			draw_rect(Rect2(_snap(sp - Vector2(sc * 0.35, PX * 0.5)), Vector2(sc * 0.7, PX)), Color(0, 0, 0, 0.3))
			var moving := (f as Vector3).distance_to(fielder_home[i]) > 0.5
			var hop := Vector3(0, absf(sin(Time.get_ticks_msec() / 90.0)) * 0.15, 0) if moving else Vector3.ZERO
			_draw_sprite("fielder", f + hop, f.x < 0.0)
		return
	for pass_i in 2:
		outline_pass = pass_i == 0
		for i in order:
			var f := fielders[i] as Vector3
			var up: bool = state == State.FLIGHT and i == catch_fielder and flight_t > catch_time - 0.6
			_draw_person(f, Color(0.82, 0.13, 0.18), 1.8, true, up)
	outline_pass = false

func _draw_ball() -> void:
	if not ball_visible:
		return
	var r := maxf(0.06 * scale_at(ball), PX * 1.2)
	# shadow on the ground
	var sh := _snap(project(Vector3(ball.x, 0, ball.z)))
	draw_rect(Rect2(sh - Vector2(r, PX * 0.5), Vector2(r * 2, PX)), Color(0, 0, 0, 0.35))
	# chunky pixel trail
	for k in trail.size():
		var tp := _snap(project(trail[k]))
		var sz := maxf(PX, floorf(r * float(k) / trail.size() / PX) * PX)
		draw_rect(Rect2(tp - Vector2(sz, sz) * 0.5, Vector2(sz, sz)), Color(1, 1, 0.85, float(k) / trail.size() * 0.5))
	var p := _snap(project(ball))
	var col := Color(1.0, 0.95, 0.3) if not pitch_golden else Color(1.0, 0.72, 0.1)
	if pitch_golden:
		draw_circle(p, r * 2.6, Color(1, 0.8, 0.2, 0.25 + 0.15 * sin(Time.get_ticks_msec() / 80.0)))
	draw_circle(p, r + PX, INK)
	draw_circle(p, r, col)
	if r > PX * 2:
		draw_rect(Rect2(p - Vector2(r * 0.4, r * 0.5), Vector2(PX, PX)), Color(1, 1, 1))
		draw_rect(Rect2(p + Vector2(r * 0.2, -r * 0.1), Vector2(PX, r * 0.8)), Color(0.85, 0.15, 0.15))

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

func _draw_sprite(key: String, feet: Vector3, flip := false, skin := "") -> void:
	var t: Texture2D = tex.get(key + "_" + skin, tex[key]) if skin != "" else tex[key]
	var info: Array = SPRITES[key]
	var h: float = info[1] * scale_at(feet)
	var w := h * t.get_width() / float(t.get_height())
	var f := project(feet)
	var ax: float = info[2]
	if flip:
		ax = 1.0 - ax
	var r := Rect2(_snap(Vector2(f.x - w * ax, f.y - h)), Vector2(w, h))
	if flip:
		draw_set_transform(Vector2(r.position.x * 2 + r.size.x, 0), 0, Vector2(-1, 1))
	draw_texture_rect(t, r, false)
	if flip:
		draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func _draw_batter() -> void:
	if zoom > 1.2:
		return   # the follow camera has panned off the plate
	if tex.has("stance") and tex.has("contact") and tex.has("follow"):
		var feet := Vector3(-0.95, 0, 0.0)
		var sp := project(feet)
		var sc := scale_at(feet)
		draw_rect(Rect2(_snap(sp - Vector2(sc * 0.45, PX)), Vector2(sc * 0.9, PX * 3)), Color(0, 0, 0, 0.3))
		var key := "stance"
		if swing_t >= 0.0:
			key = "contact" if swing_t < SWING_TO_CONTACT + 0.09 else "follow"
		_draw_sprite(key, feet, false, SLUGGERS[slugger_idx].skin)
		return
	for pass_i in 2:
		outline_pass = pass_i == 0
		_draw_batter_body()
	outline_pass = false

func _draw_batter_body() -> void:
	var bx := -0.95
	var k := clampf(swing_t / SWING_TIME, 0.0, 1.0) if swing_t >= 0.0 else 0.0
	var twist := sin(k * PI) * 0.12           # hips and shoulders turn through the swing
	var feet_a := Vector3(bx, 0, -0.35)
	var feet_b := Vector3(bx + 0.05 * k, 0, 0.42)
	var hip := Vector3(bx + twist * 0.5, 0.95, 0.0)
	var chest := Vector3(bx + twist, 1.4, 0.0)
	var head := Vector3(bx + twist, 1.68, -0.02)
	var sc := scale_at(hip)
	var jersey := Color(0.12, 0.32, 0.78)
	var skin := Color(0.96, 0.75, 0.58)
	if not outline_pass:
		var sp := project(Vector3(bx, 0, 0))
		draw_rect(Rect2(_snap(sp - Vector2(sc * 0.4, PX)), Vector2(sc * 0.8, PX * 3)), Color(0, 0, 0, 0.3))
	_L(project(feet_a), project(hip), Color(0.95, 0.95, 0.98), sc * 0.16)
	_L(project(feet_b), project(hip), Color(0.95, 0.95, 0.98), sc * 0.16)
	_R(Rect2(_snap(project(feet_a) - Vector2(sc * 0.09, sc * 0.05)), Vector2(sc * 0.2, sc * 0.08)), Color(0.12, 0.1, 0.12))
	_R(Rect2(_snap(project(feet_b) - Vector2(sc * 0.09, sc * 0.05)), Vector2(sc * 0.2, sc * 0.08)), Color(0.12, 0.1, 0.12))
	_L(project(hip), project(chest), jersey, sc * 0.38)
	_C(project(chest), sc * 0.21, jersey)
	if not outline_pass:
		# jersey number on the back
		var cp := _snap(project(chest + Vector3(0, -0.12, 0)))
		draw_rect(Rect2(cp + Vector2(-PX, -PX * 3), Vector2(PX * 3, PX)), Color(1, 1, 1))
		draw_rect(Rect2(cp + Vector2(PX, -PX * 2), Vector2(PX, PX * 4)), Color(1, 1, 1))
		draw_rect(Rect2(_snap(project(hip + Vector3(0, 0.05, 0))) - Vector2(sc * 0.18, 0), Vector2(sc * 0.36, PX * 2)), Color(0.1, 0.1, 0.15))  # belt
	_C(project(head), sc * 0.13, skin)
	_C(project(head + Vector3(0, 0.05, 0)), sc * 0.145, jersey.darkened(0.35))  # helmet
	if not outline_pass:
		var hp := project(head + Vector3(0, 0.08, 0))
		draw_rect(Rect2(_snap(hp - Vector2(sc * 0.06, sc * 0.05)), Vector2(PX * 2, PX)), Color(1, 1, 1, 0.7))  # helmet shine
	# hands and bat
	var ang := deg_to_rad(_bat_angle())
	var hands: Vector3
	var dir: Vector3
	if swing_t < 0.0:
		hands = Vector3(bx + 0.25, 1.25, -0.15)
		dir = Vector3(-0.15, 0.95, -0.28).normalized()
	else:
		hands = Vector3(bx + 0.3 + 0.15 * sin(k * PI), 1.05 + 0.1 * cos(k * PI), lerpf(-0.15, 0.2, k))
		dir = Vector3(cos(ang), -0.12, sin(ang)).normalized()
	_L(project(chest + Vector3(0, 0.05, 0)), project(hands), skin, sc * 0.1)
	var tip := hands + dir * 0.86
	var knob := project(hands)
	var tp := project(tip)
	_L(knob, knob.lerp(tp, 0.45), Color(0.75, 0.75, 0.82), maxf(scale_at(tip) * 0.06, PX * 1.5))
	_L(knob.lerp(tp, 0.45), tp, Color(0.95, 0.45, 0.12), maxf(scale_at(tip) * 0.085, PX * 2))
	_C(knob, sc * 0.06, Color(0.15, 0.12, 0.15))

func _draw_effects() -> void:
	for p in particles:
		if p.t < 0.0:
			continue
		var c: Color = p.color
		c.a = 1.0 - p.t / p.life
		var sz := PX * (2.0 if p.size > 3.0 else 1.0)
		draw_rect(Rect2(_snap(p.p), Vector2(sz, sz)), c)
	if flash > 0.0:
		draw_rect(Rect2(Vector2(-10, -10), screen + Vector2(20, 20)), Color(1, 1, 0.9, flash * 0.35))

## A chunky bevelled scoreboard panel
func _panel(r: Rect2, fill := Color(0.08, 0.12, 0.3, 0.92)) -> void:
	r = Rect2(_snap(r.position), (r.size / PX).floor() * PX)
	draw_rect(r.grow(PX), INK)
	draw_rect(r, Color(0.95, 0.85, 0.35))
	draw_rect(r.grow(-PX), Color(0.55, 0.42, 0.12))
	draw_rect(r.grow(-PX * 2), fill)

## Draws pixel text. size is in real screen pixels: 8, 16, 24 or 32.
func _text(pos: Vector2, s: String, size: int, col: Color, align := HORIZONTAL_ALIGNMENT_CENTER, width := -1.0) -> void:
	var w := width if width > 0 else screen.x
	var x := pos.x - (w * 0.5 if align == HORIZONTAL_ALIGNMENT_CENTER else 0.0)
	var fs := int(size * PX)
	var shadow := Color(INK.r, INK.g, INK.b, col.a)
	draw_string(font, _snap(Vector2(x, pos.y) + Vector2(PX, PX)), s, align, w, fs, shadow)
	draw_string_outline(font, _snap(Vector2(x, pos.y)), s, align, w, fs, int(PX * 2), shadow)
	draw_string(font, _snap(Vector2(x, pos.y)), s, align, w, fs, col)

func _text_plain(pos: Vector2, s: String, size: int, col: Color) -> void:
	draw_string(font, _snap(Vector2(pos.x - screen.x * 0.5, pos.y)), s, HORIZONTAL_ALIGNMENT_CENTER, screen.x, int(size * PX), col)

func _headline() -> Array:
	if homers >= 8:
		return ["HISTORY", "IN THE MAKING"]
	if homers >= 5:
		return ["MOONSHOTS", "OVER THE CITY"]
	if homers >= 3:
		return ["SLUGGER", "GOES DEEP"]
	if homers >= 1:
		return ["A FEW", "GOOD SWINGS"]
	return ["BATS GO", "QUIET"]

func _draw_hud() -> void:
	var top := 66.0
	var cx := screen.x * 0.5
	if state != State.TITLE and state != State.GAME_OVER:
		_panel(Rect2(9, 9, 264, 144))
		_panel(Rect2(screen.x - 309, 9, 300, 144))
		_text(Vector2(24, top), "SCORE", 8, Color(0.75, 0.82, 1.0), HORIZONTAL_ALIGNMENT_LEFT, 400)
		_text(Vector2(24, top + 60), str(score), 16, Color(1, 1, 1), HORIZONTAL_ALIGNMENT_LEFT, 400)
		_text(Vector2(screen.x - 424, top), "BEST %d" % best, 8, Color(0.75, 0.82, 1.0), HORIZONTAL_ALIGNMENT_RIGHT, 400)
		var left := OUTS_PER_GAME - outs
		for k in OUTS_PER_GAME:
			var c := Vector2(screen.x - 36 - k * 27, top + 30)
			draw_rect(Rect2(c - Vector2(9, 9), Vector2(18, 18)), INK)
			draw_rect(Rect2(c - Vector2(6, 6), Vector2(12, 12)), Color(1, 0.92, 0.3) if k < left else Color(0.3, 0.3, 0.4))
		_text(Vector2(screen.x - 424, top + 72), "OUTS LEFT", 8, Color(0.75, 0.82, 1.0, 0.85), HORIZONTAL_ALIGNMENT_RIGHT, 400)
		if streak > 0:
			_text(Vector2(cx, top + 132), "HR STREAK x%d NEXT" % min(streak + 1, 5), 8, Color(1.0, 0.78, 0.2))
		if pitch_golden and state in [State.WINDUP, State.PITCH]:
			_text(Vector2(cx, top + 168), "GOLDEN BALL! +500", 8, Color(1.0, 0.85, 0.3))
	# timing meter
	if last_timing_show > 0.0 and state != State.TITLE:
		var a := minf(last_timing_show, 1.0)
		var cy := floorf((screen.y - 126) / PX) * PX
		var w := floorf(screen.x * 0.6 / PX) * PX
		var x0 := floorf((cx - w * 0.5) / PX) * PX
		draw_rect(Rect2(x0 - PX, cy - 12, w + PX * 2, 24), Color(INK.r, INK.g, INK.b, a))
		draw_rect(Rect2(x0, cy - 9, w, 18), Color(0.35, 0.35, 0.5, a))
		var pw := floorf(w * PERFECT_WINDOW / HIT_WINDOW / PX) * PX
		draw_rect(Rect2(floorf((cx - pw * 0.5) / PX) * PX, cy - 9, pw, 18), Color(1, 0.85, 0.2, a))
		var mx := floorf((cx + last_timing * w * 0.5) / PX) * PX
		draw_rect(Rect2(mx - PX, cy - 18, PX * 2, 36), Color(1, 1, 1, a))
		_text(Vector2(x0, cy + 54), "EARLY", 8, Color(1, 1, 1, 0.8 * a), HORIZONTAL_ALIGNMENT_LEFT, 300)
		_text(Vector2(x0 + w - 300, cy + 54), "LATE", 8, Color(1, 1, 1, 0.8 * a), HORIZONTAL_ALIGNMENT_RIGHT, 300)
	# popups
	for p in popups:
		var k: float = p.t / p.life
		var c: Color = p.color
		c.a = 1.0 - maxf(0.0, (k - 0.7) / 0.3)
		var pos: Vector2 = Vector2(cx, screen.y * 0.36) + p.offset + Vector2(0, -36.0 * k)
		var sz: int = p.size
		if p.t < 0.08:
			sz += 8
		_text(pos, p.text, sz, c)
	match state:
		State.TITLE:
			draw_rect(Rect2(Vector2(-10, -10), screen + Vector2(20, 20)), Color(0.03, 0.05, 0.15, 0.35))
			var ty := screen.y * 0.13
			_panel(Rect2(cx - 330, ty - 90, 660, 330), Color(0.75, 0.1, 0.12, 0.95))
			_text(Vector2(cx, ty), "SLOWPITCH", 24, Color(1.0, 0.88, 0.25))
			_text(Vector2(cx, ty + 117), "DERBY", 32, Color(1, 1, 1))
			_text(Vector2(cx, ty + 189), "KHABANA GAMES", 8, Color(1.0, 0.85, 0.75))
			# slugger select card
			var sl: Dictionary = SLUGGERS[slugger_idx]
			var cy := screen.y * 0.37
			_panel(Rect2(cx - 300, cy - 66, 600, 300))
			_text(Vector2(cx, cy - 18), "PICK YOUR SLUGGER", 8, Color(0.75, 0.85, 1.0))
			_text(Vector2(cx, cy + 48), sl.name, 16, Color(1, 1, 1))
			_text(Vector2(cx, cy + 90), sl.tag, 8, Color(1.0, 0.85, 0.3))
			var labels := ["POWER", "CONTACT", "LUCK"]
			for k in 3:
				var ly := cy + 132 + k * 36
				_text(Vector2(cx - 252, ly), labels[k], 8, Color(1, 1, 1, 0.9), HORIZONTAL_ALIGNMENT_LEFT, 300)
				for j in 5:
					draw_rect(Rect2(cx + 12 + j * 42, ly - 21, 36, 21), INK)
					draw_rect(Rect2(cx + 15 + j * 42, ly - 18, 30, 15), Color(1.0, 0.82, 0.2) if j < int(sl.bars[k]) else Color(0.3, 0.32, 0.45))
			var bl := int(Time.get_ticks_msec() / 300) % 2 == 0
			_text(Vector2(36, cy + 66), "<", 16, Color(1, 1, 1, 1.0 if bl else 0.6), HORIZONTAL_ALIGNMENT_LEFT, 100)
			_text(Vector2(screen.x - 136, cy + 66), ">", 16, Color(1, 1, 1, 1.0 if bl else 0.6), HORIZONTAL_ALIGNMENT_RIGHT, 100)
			_text(Vector2(cx, screen.y - 210), "TAP TO SWING. HOMERS SCORE", 8, Color(1, 1, 1, 0.95))
			_text(Vector2(cx, screen.y - 174), "THEIR FEET. 10 OUTS.", 8, Color(1, 1, 1, 0.95))
			if bl:
				_text(Vector2(cx, screen.y - 96), "TAP TO PLAY", 16, Color(1, 0.88, 0.25))
			if best > 0:
				_text(Vector2(cx, screen.y - 36), "BEST %d" % best, 8, Color(1, 1, 1, 0.85))
		State.GAME_OVER:
			draw_rect(Rect2(Vector2(-10, -10), screen + Vector2(20, 20)), Color(0.03, 0.03, 0.1, 0.6))
			# the next morning's sports page
			var paper := Color(0.96, 0.93, 0.84)
			var inkc := Color(0.12, 0.1, 0.1)
			var pr := Rect2(cx - 336, screen.y * 0.14, 672, 840)
			draw_rect(Rect2(_snap(pr.position + Vector2(PX * 3, PX * 3)), pr.size), Color(0, 0, 0, 0.4))
			draw_rect(Rect2(_snap(pr.position), (pr.size / PX).floor() * PX), paper)
			var py := pr.position.y
			_text_plain(Vector2(cx, py + 60), "THE CAPITAL DAILY", 8, inkc)
			draw_rect(Rect2(_snap(Vector2(pr.position.x + 24, py + 84)), Vector2(pr.size.x - 48, PX)), inkc)
			draw_rect(Rect2(_snap(Vector2(pr.position.x + 24, py + 93)), Vector2(pr.size.x - 48, PX)), inkc)
			var head := _headline()
			_text_plain(Vector2(cx, py + 210), head[0], 16, inkc)
			_text_plain(Vector2(cx, py + 276), head[1], 16, inkc)
			var subline := "%s HITS %d HR" % [SLUGGERS[slugger_idx].name, homers]
			_text_plain(Vector2(cx, py + 360), subline, 8, Color(0.55, 0.1, 0.1))
			_text_plain(Vector2(cx, py + 408), "LONGEST BLAST: %d FT" % longest_ft, 8, inkc)
			_text_plain(Vector2(cx, py + 560), str(score), 32, inkc)
			_text_plain(Vector2(cx, py + 624), "POINTS" + ("  NEW BEST!" if score >= best and score > 0 else ""), 8, Color(0.55, 0.1, 0.1))
			for k in 4:
				draw_rect(Rect2(_snap(Vector2(pr.position.x + 36, py + 690 + k * 30)), Vector2(pr.size.x - 72, PX)), Color(0.7, 0.67, 0.6))
			if state_time > 1.0 and int(Time.get_ticks_msec() / 400) % 2 == 0:
				_text(Vector2(cx, screen.y * 0.83), "PLAY AGAIN", 16, Color(1, 0.88, 0.25))
		State.WINDUP, State.PITCH:
			if pitch_count <= 2 and not swung:
				_text(Vector2(cx, screen.y - 54), "TAP TO SWING", 16, Color(1, 1, 1, 0.8))
