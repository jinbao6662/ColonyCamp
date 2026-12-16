extends Node2D

## 主场景：串起地形 / 寻路 / 世界 / 精灵 / HUD，处理相机、建造放置、选中与指令。

const TILE := 16

var terrain: Terrain
var grid: PathGrid
var world: GameWorld
var partners: Array[Partner] = []
var hud: Hud
var cam: Camera2D
var daynight: CanvasModulate

var tool := "none"          # none / build / log
var build_id := "bed"

## 选中的精灵（多选时全在 selection 里，selected 是"主选"）
var selected: Partner = null
var selection: Array[Partner] = []

## 框选出来的优先工作区（曼哈顿半径内的工作优先）
var work_area := Rect2i()
var has_work_area := false

var _pan_speed := 520.0
var _zoom := 2.0
var _dragging := false
var _drag_last := Vector2.ZERO
var _hover_cell := Vector2i(-1, -1)
var _toast := ""
var _toast_t := 0.0

## 框选
var _box_active := false
var _box_start := Vector2.ZERO
var _box_end := Vector2.ZERO
var _press_sp := Vector2.ZERO      # 左键按下时的屏幕坐标（点击判定用）
var _press_moved := false          # 本次按下后是否拖动过（区分点击/框选）
var _pending_area := Rect2i()      # 框空时待确认的工作区（确认框用）
var _hover_verb := ""              # 鼠标下目标的动作词（采集/建造/使用…）
var _hover_name := ""              # 鼠标下目标的名字

## 世界层叠加绘制节点（框选边界 + 工作区高亮）。见 _draw_overlay 上面的说明。
var _overlay: Node2D
var _overlay_t := 0.0              # 呼吸动画计时（秒）
var _overlay_was_busy := false     # 上一帧是否有东西要画（避免残留）

var _shot_mode := false
var _shot_t := 0.0
var _shot_frames := 0
var _sim_left := 0.0

## 当前存档槽。空 = 还没存过（新开局）。
var save_slot := "auto"
var _autosave_t := 0.0
const AUTOSAVE_EVERY := 90.0   # 秒（真实时间）

## 繁殖/孵化运行时状态。
##   breeding: { "pair": [keyA, keyB], "t": 秒, "owner_cell": Vector2i }
##   eggs:     [ {key_a, key_b, result_key, t, hatch_at, ...} ]
var _breeding_state: Dictionary = {"pair": [], "t": 0.0, "eggs": []}

# ---------- 战斗（战斗场 / 道馆） ----------
#
# 战斗是**瞬时**的：`battle` 非空就是正在打，打完立刻结算并清空。
# 不存进存档（理由见 game.gd 的战斗状态段）。
var battle: Battle = null
## 这一场的类型："arena"（战斗场，给钱）/ "gym"（道馆，给通关）。
var _battle_kind := ""
## 道馆的属性（只有 kind=="gym" 时有意义）
var _battle_gym_el := ""
## 这一场赢了给多少金（开打时就定好，避免结算时敌人已死导致战力算不准）
var _battle_reward := 0
## 这一场**实际出战**的伙伴 key 列表。
##
## 为什么要单独存：结算时如果按「精力 >= 0.15」重新筛一遍，会筛到**没上场**的伙伴
## （战斗过程中它们照常在营地干活，精力可能刚好降到 0.15 以下），
## 于是「上过场的人没掉精力、没上场的人反而掉了」。出战名单必须在开打时定格。
var _battle_team_keys: Array = []
## 这一场欠着的道馆报名费（0 = 已付清或免费）。
## 结算时按这个数扣，**不能**用 `gym_fee(cleared-1)` 反推 ——
## 那个反推在「先输后赢」「通关数变了」时会算出错的金额。
var _battle_fee_owed := 0


func _ready() -> void:
	randomize()
	var args0 := OS.get_cmdline_user_args()
	if "--selftest" in args0:
		_run_selftest()
		return
	# --shot 是截图模式，永远从新开局跑（否则截出来的是上一局的存档）
	if "--shot" in args0:
		_shot_mode = true
	var want_new := "--new" in args0
	# --report：加载存档（或不加载），打印一行状态就退出。给启动器/自动化用。
	var report_only := "--report" in args0
	var load_ok := false
	if not want_new and not _shot_mode:
		load_ok = load_game(save_slot)
	if not load_ok:
		_new_game()
	if report_only:
		_print_report(load_ok)
		return

	cam = Camera2D.new()
	cam.name = "Cam"
	cam.zoom = Vector2(_zoom, _zoom)
	cam.limit_left = 0
	cam.limit_top = 0
	cam.limit_right = Terrain.W * TILE
	cam.limit_bottom = Terrain.H * TILE
	cam.position = Vector2(Terrain.CAMP) * TILE
	if _cam_home != Vector2.ZERO:
		cam.position = _cam_home
	add_child(cam)
	cam.make_current()

	daynight = CanvasModulate.new()
	add_child(daynight)

	var layer := CanvasLayer.new()
	layer.name = "UI"
	add_child(layer)
	hud = Hud.new()
	hud.name = "HUD"
	layer.add_child(hud)
	hud.setup(self)

	# 世界层的叠加绘制（框选边界 / 工作区高亮）。
	# **必须建在 world 之后**：Node2D 的子节点按加入顺序绘制，world 会把整张
	# 烘焙地面画成一个大矩形；overlay 若在 world 之前，框就会被地面盖住 ——
	# 这正是「框选看不见框、工作区没有高亮」的根因。
	_overlay = Node2D.new()
	_overlay.name = "Overlay"
	_overlay.z_index = 120          # 高于装饰/精灵(0)，低于 world 的 _hl(200)
	_overlay.z_as_relative = false
	add_child(_overlay)
	_overlay.draw.connect(_draw_overlay)

	var args := args0
	for a in args:
		if a.begins_with("--panel="):
			var which := a.substr(8)
			if which == "build":
				tool = "build"
			elif which == "prio":
				hud._show_prio = true
			elif which == "help":
				hud._show_help = true
			elif which == "rules":
				hud._show_help = true
				hud._help_tab = "rules"
			elif which == "flow":
				hud._show_help = true
				hud._help_tab = "flow"
			elif which == "log":
				hud._show_log = true
			elif which == "ledger":
				hud._show_ledger = true
			elif which == "guide":
				hud._show_guide = true
			elif which == "demolish":
				tool = "demolish"
			elif which == "assign":
				tool = "assign"
			elif which == "partner":
				hud._show_partner = true
				if selected == null and partners.size() > 0:
					select_partner(partners[0])
			elif which == "area":
				# 调试用：直接弹「设立工作区」确认框（截图验证用）
				hud.ask_work_area(Rect2i(20, 20, 6, 4))
			elif which == "caravan":
				# 调试用：直接打开商队面板（截图验收货架用）。
				# 商队没到营地时面板会显示「不在」的空状态，所以顺带把时间拨到窗口内。
				if not Caravan.is_active(Game.day, Game.hour):
					Game.day = 2
					Game.hour = 10
				hud._show_caravan = true
			elif which == "shop":
				# 调试用：直接打开商铺面板（截图验收用）
				hud._show_shop = true
			elif which == "battle":
				# 调试用：直接打开战斗面板
				hud._show_battle = true
			elif which == "arena":
				# 调试用：直接开打一场战斗场（截图验收战场用）
				start_arena()
			elif which == "gym":
				# 调试用：直接挑战第一座没通关的道馆
				for el in GameData.GYM_ELEMENTS:
					if Game.gym_available(String(el)):
						start_gym(String(el))
						break
		elif a.begins_with("--sim="):
			_sim_left = float(a.substr(6))
			_shot_mode = true
			Game.speed = 3.0
		elif a.begins_with("--zoom="):
			_zoom = float(a.substr(7))
			if cam:
				cam.zoom = Vector2(_zoom, _zoom)
		elif a.begins_with("--select="):
			var idx := int(a.substr(9))
			if idx >= 0 and idx < partners.size():
				select_partner(partners[idx])
		elif a.begins_with("--give="):
			# 调试用：临时把某个编号的精灵放进营地，方便验收新加的物种。
			# 不影响存档里已有的精灵（除非之后又存了档）。
			var gk := a.substr(7)
			if Species.has(gk):
				_spawn_partner(gk, Terrain.CAMP + Vector2i(partners.size(), 4), 5)
				partners[-1].relocate_if_blocked()
			else:
				push_warning("--give: 没有编号 %s 的物种" % gk)
		elif a.begins_with("--gold="):
			# 调试用：直接塞金币，方便验收商队货架（不然新开局只有 12 金，
			# 两件货都买不起，截图里全是禁用态，看不出按钮长什么样）。
			Game.res["gold"] = int(a.substr(7))
		elif a.begins_with("--area="):
			# 调试用：直接设立一个工作区（截图验收高亮用）。
			# 格式 --area=x,y,w,h（格坐标）
			var av := a.substr(7).split(",")
			if av.size() == 4:
				Game.work_area = Rect2i(int(av[0]), int(av[1]), int(av[2]), int(av[3]))
				Game.has_work_area = true
				work_area = Game.work_area
				has_work_area = true
		elif a.begins_with("--box="):
			# 调试用：伪造一个「正在拖拽」的框选，截图验收边界提示用。
			# 格式 --box=x0,y0,x1,y1（屏幕坐标）
			var bv := a.substr(6).split(",")
			if bv.size() == 4:
				_box_active = true
				_press_moved = true
				_box_start = Vector2(float(bv[0]), float(bv[1]))
				_box_end = Vector2(float(bv[2]), float(bv[3]))
		elif a.begins_with("--build="):
			# 调试用：**瞬间**放下一座已完工的建筑（不耗材料、不等待）。
			# 格式 --build=id,x,y（格坐标）。验收战斗场/道馆/商铺这类
			# 「必须先造出来才能打开对应面板」的内容时用 —— 否则每次截图
			# 都要先攒材料、等施工，根本没法自动化。
			var bv2 := a.substr(8).split(",")
			if bv2.size() == 3:
				var bid := String(bv2[0])
				if GameData.BUILD_DEFS.has(bid):
					var bc := Vector2i(int(bv2[1]), int(bv2[2]))
					var bb := world.place_building(bid, bc, true)
					if bb.is_empty():
						push_warning("--build: %s 放不下 %s（地面不可建 / 有装饰 / 已被占）"
							% [bid, str(bc)])
					grid.rebuild(terrain, world.buildings)
					for p in partners:
						p.relocate_if_blocked()
				else:
					push_warning("--build: 没有 %s 这座建筑" % bid)
		elif a.begins_with("--toast="):
			# 调试用：直接弹一条提示（截图验收 toast 位置用）
			_toast_msg(a.substr(8))


func _spawn_partner(key: String, at: Vector2i, lvl: int) -> Partner:
	if not Species.has(key):
		return null
	var p := Partner.new()
	# 名字必须唯一：孵蛋会产出同编号的第二只，直接用 key 会撞名
	p.name = "Partner_%s_%d" % [key, partners.size()]
	p.cell = at
	world.add_child(p)
	p.setup(grid, world, terrain, key)
	p.level = lvl
	partners.append(p)
	return p


## 新开局：生成地形、放好初始营地、放出初始两只精灵。
func _new_game() -> void:
	terrain = Terrain.new(20261214)
	grid = PathGrid.new()

	world = GameWorld.new()
	world.name = "World"
	world.y_sort_enabled = true
	add_child(world)
	world.setup(terrain, grid)

	partners.clear()
	# 开局两只精灵：编号 0001（金龙圣帝龟）+ 0002（妙蛙种子）。
	# **初始精灵只有这两只**，以后靠孵蛋 / 远行商人 / 事件扩充。
	_spawn_partner("0001", Terrain.CAMP + Vector2i(-1, 0), 5)
	_spawn_partner("0002", Terrain.CAMP + Vector2i(2, 3), 5)

	Game.save_id = "%d" % Time.get_unix_time_from_system()
	Game.log_event("你和伙伴抵达了这片荒地。", "story")
	Game.log_event("先收集木材，搭个能睡觉的地方。", "story")

	_build_starting_camp()
	# 营地建完之后必须重建阻挡图，否则精灵会走进刚放下的建筑里。
	grid.rebuild(terrain, world.buildings)
	# 建筑可能正好压在某只精灵的初始格上，把它挪到最近的空地。
	for p in partners:
		p.relocate_if_blocked()


## 开局营地：一张床、一个箱子、一桌一凳、一盆花、一块田。
func _build_starting_camp() -> void:
	var c := Terrain.CAMP
	world.place_building("bed", c + Vector2i(-4, -1), true)
	world.place_building("chest", c + Vector2i(1, -1), true)
	world.place_building("table", c + Vector2i(-1, 1), true)
	world.place_building("chair", c + Vector2i(-2, 1), true)
	world.place_building("flowerpot", c + Vector2i(3, 1), true)
	world.place_building("farm", c + Vector2i(5, 0), true)
	var fb: Dictionary = world.building_at(c + Vector2i(5, 0))
	if not fb.is_empty():
		fb["growth"] = 0.55
		world.refresh_building(c + Vector2i(5, 0))


# ---------- 报告 ----------

## `--report`：把当前这局的状态打成一行，然后退出。
## 启动器拿它验证「存档能不能真的读回来」——不用开窗口，不用截图。
func _print_report(loaded: bool) -> void:
	var keys: Array = []
	for p in partners:
		keys.append("%s:Lv%d" % [p.key, p.level])
	# 用 count_buildings() 而不是 buildings.size()：后者数的是格子，
	# 一座 2×2 会被数 4 次（实测虚高 2.18 倍，见 world.gd:count_buildings）。
	var n_build := 0 if world == null else world.count_buildings(false)
	var n_done := 0 if world == null else world.count_buildings(true)
	print("REPORT loaded=%s slot=%s day=%d time=%s res=%s partners=%s built=%d done=%d"
		% ["1" if loaded else "0", save_slot, int(Game.day), Game.time_string(),
			JSON.stringify(Game.res), ",".join(keys), n_build, n_done])
	get_tree().quit(0)


# ---------- 存档 ----------

## 把整局状态打包成可 JSON 的字典。
##
## 分工：每一块（Game / Terrain / World / Partner）自己负责自己的 to_dict，
## 这里只负责**装配**。这样以后加系统（商队、任务、图鉴进度……）只要给那块
## 加一对 to_dict/from_dict，在这里挂一行就行，不用动别的系统。
func to_save_dict() -> Dictionary:
	var plist: Array = []
	for p in partners:
		plist.append(p.to_dict())
	return {
		"save_id": Game.save_id,
		"game": Game.to_dict(),
		"terrain": terrain.to_dict(),
		"world": world.to_dict(),
		"partners": plist,
		"breeding": _breeding_state.duplicate(true),
		"guide": Guide.to_dict(),
		"camera": SaveGame.v2i(Vector2i(cam.position)) if cam else [0, 0],
		"version": SaveGame.VERSION,
	}


func save_game(slot: String = "") -> bool:
	if slot == "":
		slot = save_slot
	var payload := to_save_dict()
	var ok := SaveGame.save(slot, payload)
	if ok:
		Game.log_event("已保存（%s）" % slot, "system")
	else:
		Game.log_event("保存失败！", "system")
	return ok


## 读档。**返回 false 表示「没有可用的存档」，调用方应当开新局。**
## 这里绝不抛错、绝不半途失败 —— 存档坏了就当没有，让玩家至少能玩。
func load_game(slot: String = "") -> bool:
	if slot == "":
		slot = save_slot
	var d := SaveGame.load_slot(slot)
	if d.is_empty():
		return false

	# 1) 先恢复时间/资源这类全局状态（后面重建的东西会用到）
	var g = d.get("game", {})
	if g is Dictionary:
		Game.from_dict(g)
	if Game.save_id == "":
		Game.save_id = String(d.get("save_id", ""))

	# 2) 地形：种子没变就复用同一张地图，只盖差分
	var t_raw = d.get("terrain", {})
	terrain = Terrain.new(int((t_raw as Dictionary).get("seed", 20261214)) \
		if t_raw is Dictionary else 20261214)
	if t_raw is Dictionary:
		terrain.from_dict(t_raw)

	grid = PathGrid.new()
	world = GameWorld.new()
	world.name = "World"
	world.y_sort_enabled = true
	add_child(world)
	world.setup(terrain, grid)

	# 3) 建筑 / 装饰
	var w_raw = d.get("world", {})
	if w_raw is Dictionary:
		world.from_dict(w_raw)
	grid.rebuild(terrain, world.buildings)
	world.resync_decor()

	# 4) 精灵
	partners.clear()
	var plist = d.get("partners", [])
	if plist is Array:
		for raw in plist:
			if not (raw is Dictionary):
				continue
			var key := String(raw.get("key", ""))
			if key == "":
				continue
			var p := Partner.new()
			p.name = "Partner_" + key + "_%d" % partners.size()
			world.add_child(p)
			p.setup(grid, world, terrain, key)
			p.from_dict(raw)
			partners.append(p)

	# 5) 相机
	var cam_v = d.get("camera", null)
	if cam_v != null:
		var cv := SaveGame.to_v2i(cam_v, Terrain.CAMP * TILE)
		_cam_home = Vector2(cv)

	# 6) 繁殖 / 孵化状态 + 引导进度
	var br = d.get("breeding", {})
	if br is Dictionary:
		_breeding_state = (br as Dictionary).duplicate(true)
	Guide.from_dict(d.get("guide", {}))

	save_slot = slot
	Game.log_event("已读取存档（%s）" % slot, "system")
	return true


## 读档时相机位置先记下来，等 cam 建好再套用（_ready 里 cam 是之后才 new 的）
var _cam_home := Vector2.ZERO


func _process(delta: float) -> void:
	# --selftest 在 _ready 里就 return 了，cam/daynight/hud 全都没建。
	# 但自检第 6 项会调 _new_game()，world 变成非空，quit() 之后 Godot 仍会
	# 再跑一帧 _process —— 所以这里不能只判 world，还要判 UI 是否建好。
	# （以前只判 world，结果每次自检都在 _update_daynight 刷一条 SCRIPT ERROR）
	if world == null or cam == null:
		return
	var speed := 0.0 if Game.paused else Game.speed
	Game.tick(delta)
	world.tick(delta)
	# 工作区以 Game 为准（伙伴读的是 Game）。main 这份镜像每帧同步一次，
	# 这样读档后 / 按 H 取消后，画出来的框和伙伴的行为永远一致。
	if Game.has_work_area != has_work_area or Game.work_area != work_area:
		has_work_area = Game.has_work_area
		work_area = Game.work_area
	for p in partners:
		p.tick(delta, speed)
	_tick_breeding(delta * speed)
	_tick_cooking(delta * speed)
	_tick_battle(delta * speed)
	_sync_store_cap()
	_update_daynight()
	_update_camera(delta)
	_update_build_preview()
	_poll_guide()
	_tick_overlay(delta)

	if _toast_t > 0.0:
		_toast_t -= delta

	# 自动存档：真实时间每 90 秒一次。截图/模拟模式下不存，
	# 否则跑测试会把玩家的存档覆盖掉。
	if not _shot_mode and not Game.paused:
		_autosave_t += delta
		if _autosave_t >= AUTOSAVE_EVERY:
			_autosave_t = 0.0
			save_game(save_slot)

	if _shot_mode:
		if _sim_left > 0.0:
			_sim_left -= delta
			if _sim_left <= 0.0:
				_take_shot()
		else:
			_shot_frames += 1
			if _shot_frames == 150:
				_take_shot()


func _take_shot() -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var fb: Dictionary = world.building_at(Vector2i(36, 22))
	print("STAT time=", Game.time_string(), " res=", Game.res, " harvested=", Game.stat_harvested,
		" built=", Game.stat_built, " partners=", partners.size(),
		" p0=", partners[0].cell if partners.size() > 0 else Vector2i.ZERO,
		" state0=", partners[0].state if partners.size() > 0 else -1,
		" growth=", float(fb.get("growth", -1.0)), " logs=", Game.logs.size(),
		" flags=", [hud._show_log, hud._show_partner, hud._show_help, hud._show_prio], " sel=", selected)
	for q in partners:
		print("  DBG ", q.nickname, " cell=", q.cell, " home=", q.home, " state=", q.state,
			" job=", q.job.get("type", "-"), " manual=", q._manual,
			" bad=", q._bad_targets.size(), " cd=", q._job_cd, " hunger=", snappedf(q.hunger, 0.01),
			" energy=", snappedf(q.energy, 0.01))
	var out := ProjectSettings.globalize_path("res://shot.png")
	img.save_png(out)
	print("SHOT SAVED: ", out)
	get_tree().quit()


func _update_daynight() -> void:
	# --selftest 在 _ready 里就 return 了，daynight 根本没建；但自检第 6 项会
	# 调 _new_game()，world 一旦非空 _process 就会跑进来。这里必须判空，
	# 否则每次自检都刷一条 SCRIPT ERROR（不影响结果，但看着像坏了）。
	if daynight == null:
		return
	var h := float(Game.hour) + float(Game.minute) / 60.0
	var day := 0.0
	if h >= 7.0 and h <= 17.0:
		day = 1.0
	elif h > 5.0 and h < 7.0:
		day = (h - 5.0) / 2.0
	elif h > 17.0 and h < 19.5:
		day = 1.0 - (h - 17.0) / 2.5
	day = clampf(day, 0.0, 1.0)
	var night := Color(0.42, 0.48, 0.72)
	var noon := Color(1.0, 1.0, 1.0)
	daynight.color = noon.lerp(night, 1.0 - day)


# ---------- 相机 ----------

func _update_camera(delta: float) -> void:
	var v := Vector2.ZERO
	if Input.is_action_pressed("pan_left"):
		v.x -= 1
	if Input.is_action_pressed("pan_right"):
		v.x += 1
	if Input.is_action_pressed("pan_up"):
		v.y -= 1
	if Input.is_action_pressed("pan_down"):
		v.y += 1
	if v != Vector2.ZERO:
		cam.position += v.normalized() * _pan_speed * delta / _zoom


# ---------- 选中 ----------

func select_partner(p: Partner) -> void:
	for q in partners:
		q.selected = false
		q.queue_redraw()
	selection.clear()
	selected = p
	if p:
		p.selected = true
		p.queue_redraw()
		selection.append(p)
	if hud:
		hud.queue_redraw()


func select_partners(list: Array) -> void:
	for q in partners:
		q.selected = false
		q.queue_redraw()
	selection.clear()
	for q in list:
		if q is Partner:
			q.selected = true
			q.queue_redraw()
			selection.append(q)
	selected = selection[0] if selection.size() > 0 else null
	if hud:
		hud.queue_redraw()


func clear_selection() -> void:
	select_partners([])


## 屏幕坐标 → 世界坐标
func screen_to_world(sp: Vector2) -> Vector2:
	return get_canvas_transform().affine_inverse() * sp


## 命中测试：返回屏幕坐标附近被点中的精灵
func partner_at_screen(sp: Vector2, pad: float = 10.0) -> Partner:
	var wp := screen_to_world(sp)
	var best: Partner = null
	var bd := 1e9
	for p in partners:
		var d: float = p.position.distance_to(wp)
		# 精灵的"可点区域"以脚下为基准往上抬一点
		var hit := Rect2(p.position + Vector2(-12, -p._draw_h - 8), Vector2(24, p._draw_h + 16))
		if hit.has_point(wp) and d < bd:
			bd = d
			best = p
	if best == null:
		for p in partners:
			var d2: float = p.position.distance_to(wp)
			if d2 < pad * 2.2 and d2 < bd:
				bd = d2
				best = p
	return best


# ---------- 输入 ----------

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_zoom = clampf(_zoom * 1.12, 1.0, 4.0)
			cam.zoom = Vector2(_zoom, _zoom)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_zoom = clampf(_zoom / 1.12, 1.0, 4.0)
			cam.zoom = Vector2(_zoom, _zoom)
		elif event.button_index == MOUSE_BUTTON_MIDDLE:
			_dragging = event.pressed
			_drag_last = event.position
		elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			if tool != "none":
				tool = "none"
				world.clear_highlight()
			elif selected != null:
				selected.cancel_command()
				_toast_msg("已取消指令")
			else:
				clear_selection()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_on_left_press(event.position)
			else:
				_on_left_release(event.position)

	elif event is InputEventMouseMotion:
		if _dragging:
			var d: Vector2 = event.position - _drag_last
			_drag_last = event.position
			cam.position -= d / _zoom
		if _box_active:
			_box_end = event.position
			# 超过阈值才算「拖拽框选」。阈值 6px 是为了让手抖不至于
			# 把一次普通点击变成框选（那会莫名弹出工作区确认框）。
			if not _press_moved and _box_start.distance_to(event.position) > 6.0:
				_press_moved = true

	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_SPACE:
			set_pause(not Game.paused)
		elif event.keycode == KEY_ESCAPE:
			if tool != "none":
				tool = "none"
				world.clear_highlight()
			elif hud and (hud._show_prio or hud._show_help or hud._show_log or hud._show_partner):
				hud._show_prio = false
				hud._show_help = false
				hud._show_log = false
				hud._show_partner = false
			elif _box_active:
				_box_active = false
			else:
				clear_selection()
		elif event.keycode == KEY_1:
			set_speed(1.0)
		elif event.keycode == KEY_2:
			set_speed(2.0)
		elif event.keycode == KEY_3:
			set_speed(3.0)
		elif event.keycode == KEY_TAB:
			# 循环切换精灵
			if partners.size() > 0:
				var i := partners.find(selected)
				select_partner(partners[(i + 1) % partners.size()])
		elif event.keycode == KEY_H:
			if has_work_area:
				has_work_area = false
				work_area = Rect2i()
				Game.has_work_area = false
				Game.work_area = Rect2i()
				_toast_msg("已取消优先工作区")
			else:
				_toast_msg("拖拽框选一片区域设为优先工作区")


func _on_left_press(sp: Vector2) -> void:
	if tool == "build":
		var c := world.cell_from_pos(screen_to_world(sp))
		if terrain.in_bounds(c.x, c.y):
			_try_place(c)
		return
	if tool == "demolish":
		_do_demolish(world.cell_from_pos(screen_to_world(sp)))
		return
	if tool == "assign":
		_do_assign(world.cell_from_pos(screen_to_world(sp)))
		return

	# ---------- 关键修复：左键框选 ----------
	# 旧逻辑是「有选中精灵 → 立刻下指令并 return」，于是**只要有精灵被选中，
	# 就永远进不了框选分支**，玩家再也框不动 —— 这就是「左键无法框选」的根因。
	#
	# 新逻辑把「按下」和「这次按下想干什么」解耦：
	#   · 按下时**一律**先记下起点，进入「待定」状态（_box_active + _press_moved=false）
	#   · 拖动超过 6px → _press_moved = true，抬起时按框选处理
	#   · 没拖动 → 抬起时才算「点击」，此时才决定是选精灵还是下指令
	# 这样点击语义不变，框选也回来了。
	_press_sp = sp
	_press_moved = false
	_box_active = true
	_box_start = sp
	_box_end = sp


## 拆除：返还 50% 材料，建筑里如果关着蛋/精灵会先放出来
func _do_demolish(cell: Vector2i) -> void:
	if not terrain.in_bounds(cell.x, cell.y):
		return
	var b: Dictionary = world.building_at(cell)
	if b.is_empty():
		_toast_msg("这里没有建筑")
		return
	var bid := String(b["id"])
	var nm := String(GameData.BUILD_DEFS.get(bid, {}).get("name", bid))

	# 有东西在里面 → 不允许拆（避免把蛋和精灵弄丢）
	if String(b.get("stored_egg", "")) != "":
		_toast_msg("孵化器里还有蛋，先取出来")
		return
	if not (b.get("occupant", "") as String).is_empty():
		_toast_msg("%s 正在使用中，先让它出来" % nm)
		return

	var refund := GameData.demolish_refund(bid)
	var got := world.remove_building(cell)
	if got.is_empty():
		_toast_msg("拆除失败")
		return
	for k in refund.keys():
		Game.res_add(String(k), int(refund[k]), "拆除返还", nm)
	Game.log_event("拆除了%s，返还一半材料" % nm, "build")
	_toast_msg("已拆除 %s" % nm)


## 分配归属：把建筑给选中的伙伴，只有它能用；再点一次改回公共
func _do_assign(cell: Vector2i) -> void:
	if not terrain.in_bounds(cell.x, cell.y):
		return
	var b: Dictionary = world.building_at(cell)
	if b.is_empty():
		_toast_msg("这里没有建筑")
		return
	if selected == null:
		_toast_msg("先选一只伙伴，再点建筑分配")
		return
	var bid := String(b["id"])
	var nm := String(GameData.BUILD_DEFS.get(bid, {}).get("name", bid))
	var owner := String(b.get("owner", ""))

	# 已经归当前选中的这只 → 再点一次改回公共
	if owner != "" and int(b.get("owner_id", 0)) == selected.get_instance_id():
		world.assign_owner(cell, "")
		_toast_msg("%s 改回公共使用" % nm)
		Game.log_event("%s 改回公共使用" % nm, "order")
		return
	if owner != "":
		_toast_msg("%s 已经属于 %s" % [nm, owner])
		return

	# assign_owner 只认「主人名字」；key 和 instance_id 单独记，
	# 因为名字可以被玩家改，而 key/id 不会变。
	world.assign_owner(cell, selected.nickname)
	var nb: Dictionary = world.building_at(cell)
	if not nb.is_empty():
		nb["owner_key"] = String(selected.key)
		nb["owner_id"] = selected.get_instance_id()
	_toast_msg("%s → %s 专用" % [nm, selected.nickname])
	Game.log_event("%s 分配给 %s" % [nm, selected.nickname], "order")


func _on_left_release(sp: Vector2) -> void:
	if not _box_active:
		return
	_box_active = false
	var r := Rect2(_box_start, Vector2.ZERO).expand(sp).abs()

	# 没拖动 → 这是一次普通点击，按点击语义处理（选精灵 / 下指令 / 取消选择）
	if not _press_moved and r.size.x < 6.0 and r.size.y < 6.0:
		_handle_click(_press_sp)
		return

	_apply_box_select(r)


## 普通左键点击（没有拖动）：决定「选中谁」或「下什么指令」。
##
## 优先级：点到精灵 → 选中它；否则有选中精灵 → 给它们下指令；
## 否则清空选择。和修复前行为一致，只是从「按下」挪到了「抬起」。
func _handle_click(sp: Vector2) -> void:
	var hit := partner_at_screen(sp)
	if hit != null:
		select_partner(hit)
		return
	if selected != null:
		_issue_command(world.cell_from_pos(screen_to_world(sp)))
		return
	clear_selection()


func _apply_box_select(screen_rect: Rect2) -> void:
	# 框里有没有精灵？有就选精灵，没有就**询问**是否设立工作区
	var picked: Array = []
	for p in partners:
		var sp: Vector2 = get_canvas_transform() * p.position
		if screen_rect.has_point(sp):
			picked.append(p)
	if picked.size() > 0:
		select_partners(picked)
		_toast_msg("选中 %d 只精灵" % picked.size())
		Game.log_event("框选了 %d 只伙伴" % picked.size(), "order")
		return

	var a := world.cell_from_pos(screen_to_world(screen_rect.position))
	var b := world.cell_from_pos(screen_to_world(screen_rect.end))
	var x0 := mini(a.x, b.x)
	var y0 := mini(a.y, b.y)
	var x1 := maxi(a.x, b.x)
	var y1 := maxi(a.y, b.y)
	if x1 - x0 < 1 and y1 - y0 < 1:
		return
	# 需求 3：框空 → **弹出确认框**，而不是直接霸占玩家的框选操作。
	# 玩家可能是想框一片地方准备下指令，结果被设成永久工作区会很烦。
	_pending_area = Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)
	hud.ask_work_area(_pending_area)


## 玩家在确认框上点了「设立」
func confirm_work_area() -> void:
	if _pending_area.size.x <= 0:
		return
	# 真正的数据放在 Game（autoload）上，因为伙伴挑活时要读它，
	# 而伙伴拿不到 main 的引用。main 这里只做一份镜像方便绘制。
	Game.work_area = _pending_area
	Game.has_work_area = true
	work_area = _pending_area
	has_work_area = true
	_pending_area = Rect2i()
	_toast_msg("优先工作区：%d×%d 格（H 取消）" % [work_area.size.x, work_area.size.y])
	Game.log_event("划定优先工作区 %d×%d 格" % [work_area.size.x, work_area.size.y], "order")
	# 顺手把选中的精灵派过去（如果它们正闲着）
	if selected != null:
		_send_to_work_area()


## 玩家在确认框上点了「取消」
func cancel_work_area() -> void:
	_pending_area = Rect2i()
	_toast_msg("已取消")


## 把选中的精灵派去工作区：在工作区里找一个空地作为集合点。
func _send_to_work_area() -> void:
	if not has_work_area or selected == null:
		return
	var c := work_area.position + work_area.size / 2
	if not terrain.is_walkable(c.x, c.y):
		c = work_area.position
	if not terrain.is_walkable(c.x, c.y):
		_toast_msg("工作区里没有可站的地方")
		return
	selected.command_goto(c)
	_toast_msg("%s → 去工作区" % selected.nickname)


## 玩家点地面：根据目标内容决定指令类型
func _issue_command(cell: Vector2i) -> void:
	if not terrain.in_bounds(cell.x, cell.y):
		return
	# 建筑：已完工的 → 直接执行它的功能（睡床/做饭/休息/照料…）；
	#       未完工的 → 去施工。功能规则全部来自 GameData.BUILD_DEFS 的 fx。
	var b: Dictionary = world.building_at(cell)
	if not b.is_empty():
		var bid := String(b.get("id", ""))
		var bname := String(GameData.BUILD_DEFS.get(bid, {}).get("name", "建筑"))
		if not bool(b.get("done", false)):
			selected.command_build(b["cell"])
			_toast_msg("%s → 去建造%s" % [selected.nickname, bname])
			return
		if selected.command_use(bid, b["cell"]):
			_toast_msg("%s → %s（%s）" % [selected.nickname, _use_verb(bid), bname])
		else:
			_toast_msg("%s · %s" % [bname, GameData.build_rules(bid)])
		return

	# 可采集的装饰
	var d: int = terrain.decor[terrain.idx(cell.x, cell.y)]
	if d in GameData.HARVESTABLE:
		selected.command_harvest(cell)
		_toast_msg("%s → 去采集%s" % [selected.nickname,
			GameData.DECOR_ART.get(d, {}).get("name", "资源")])
		return

	selected.command_goto(cell)
	_toast_msg("%s → 前往" % selected.nickname)


## 点建筑时 toast 里用的动词（让玩家一眼知道会发生什么）
func _use_verb(bid: String) -> String:
	match bid:
		"bed": return "去睡觉"
		"table": return "去做饭"
		"chair": return "去休息"
		"farm": return "去照料果园"
		"incubator": return "去看孵化器"
		"breeder": return "去繁殖基地"
		"shop": return "去商铺"
		"arena": return "去战斗场"
		"gym": return "去道馆"
		"well": return "去打水"
		"brazier": return "去烤火"
		"big_chest": return "去仓库"
	return "前往"


func _try_place(cell: Vector2i) -> void:
	var def: Dictionary = GameData.BUILD_DEFS.get(build_id, {})
	if def.is_empty():
		return
	var cost: Dictionary = def["cost"]
	if not world.can_place(build_id, cell):
		_toast_msg("这里放不下")
		return
	if not Game.res_can_afford(cost):
		_toast_msg("材料不够")
		return
	Game.res_pay(cost)
	world.place_building(build_id, cell, false)
	Game.log_event("规划了%s，等待建造" % def["name"], "build")
	_toast_msg("已规划：%s" % def["name"])


func _update_build_preview() -> void:
	_hover_verb = ""
	_hover_name = ""
	if tool == "demolish" or tool == "assign":
		var c2 := world.cell_from_pos(get_global_mouse_position())
		if terrain.in_bounds(c2.x, c2.y) and not world.building_at(c2).is_empty():
			world.show_highlight([c2], tool == "assign")
			var b2: Dictionary = world.building_at(c2)
			_hover_verb = "拆除" if tool == "demolish" else "分配"
			_hover_name = String(GameData.BUILD_DEFS.get(String(b2.get("id", "")), {}).get("name", "建筑"))
		else:
			world.clear_highlight()
		return
	if tool == "build":
		var cell := world.cell_from_pos(get_global_mouse_position())
		if not terrain.in_bounds(cell.x, cell.y):
			world.clear_highlight()
			return
		_hover_cell = cell
		var def: Dictionary = GameData.BUILD_DEFS.get(build_id, {})
		if def.is_empty():
			return
		var size: Vector2i = def["size"]
		var cells: Array[Vector2i] = []
		for dy in size.y:
			for dx in size.x:
				cells.append(cell + Vector2i(dx, dy))
		var ok := world.can_place(build_id, cell) and Game.res_can_afford(def["cost"])
		world.show_highlight(cells, ok)
		_hover_verb = "建造"
		_hover_name = String(def.get("name", ""))
		return

	# ---------- 需求 6：资源/建筑的「可点」反馈 ----------
	# 修复前：选中精灵后鼠标扫过树、石头、建筑完全没有反应，
	# 玩家不知道点下去会发生什么，也就不知道这些是可交互的。
	# 现在只要有选中的精灵，鼠标下的目标就会：
	#   · 描一圈高亮（绿色=能采集/能执行，灰色=能走但没功能）
	#   · 在鼠标旁显示「动词 + 目标名」的小标签
	# 没选中精灵时不画，避免满屏高亮干扰看风景。
	if tool == "none" and selected != null:
		var hc := world.cell_from_pos(get_global_mouse_position())
		if not terrain.in_bounds(hc.x, hc.y):
			world.clear_highlight()
			return
		_hover_cell = hc
		var hb: Dictionary = world.building_at(hc)
		if not hb.is_empty():
			var hbid := String(hb.get("id", ""))
			var hbn := String(GameData.BUILD_DEFS.get(hbid, {}).get("name", "建筑"))
			if not bool(hb.get("done", false)):
				world.show_highlight([hc], true)
				_hover_verb = "建造"
			else:
				world.show_highlight([hc], true)
				_hover_verb = _use_verb(hbid)
			_hover_name = hbn
			return
		var hd: int = terrain.decor[terrain.idx(hc.x, hc.y)]
		if hd in GameData.HARVESTABLE:
			world.show_highlight([hc], true)
			_hover_verb = "采集"
			_hover_name = String(GameData.DECOR_ART.get(hd, {}).get("name", "资源"))
			return
		if terrain.is_walkable(hc.x, hc.y):
			world.show_highlight([hc], true)
			_hover_verb = "前往"
			_hover_name = "%d,%d" % [hc.x, hc.y]
			return
		world.clear_highlight()
		return

	world.clear_highlight()


# ---------- HUD 接口 ----------

func set_pause(v: bool) -> void:
	Game.paused = v
	if v:
		Game.speed = 1.0


func set_speed(v: float) -> void:
	Game.speed = v
	Game.paused = false


func toggle_tool(t: String) -> void:
	if tool == t:
		tool = "none"
		world.clear_highlight()
	else:
		tool = t
		if t != "build":
			world.clear_highlight()
		match t:
			"build":
				_toast_msg("点空地放下建筑，伙伴会自动施工")
			"demolish":
				_toast_msg("点建筑拆除，返还 50% 材料")
			"assign":
				_toast_msg("先选伙伴，再点建筑把它分配给这只")


func select_build(id: String) -> void:
	build_id = id
	tool = "build"


## 放生：把伙伴送回野外。
##
## 规则：不能放生最后一只（否则没人干活，游戏直接死局）；
## 放生会返还一部分「抚养价值」—— 等级越高返还越多，避免玩家白白损失。
func hud_release_partner() -> void:
	if selected == null:
		_toast_msg("先选一只伙伴")
		return
	if partners.size() <= 1:
		_toast_msg("这是最后一只伙伴，不能放生")
		return
	var p := selected
	var nm := p.nickname
	var lvl := p.level
	var refund := {
		"berry": 5 + lvl * 2,
		"food": 2 + int(lvl * 0.5),
	}
	# 解绑它名下的建筑
	for c in world.buildings.keys():
		var b: Dictionary = world.buildings[c]
		if int(b.get("owner_id", 0)) == p.get_instance_id():
			world.assign_owner(c, "")
	partners.erase(p)
	p.queue_free()
	clear_selection()
	for k in refund.keys():
		Game.res_add(String(k), int(refund[k]), "放生返还", nm)
	Game.log_event("放生了 %s（Lv.%d），营地少了位伙伴" % [nm, lvl], "story")
	_toast_msg("已放生 %s" % nm)


func cycle_priority(k: String) -> void:
	if selected == null:
		return
	# 缺省值取「该工作的默认优先级」，和 Partner 里 _pick_job 的取值口径保持一致，
	# 否则没设过的项会从 0（不做）开始，点一次变成「高」，看着像错乱。
	var p := int(selected.priorities.get(k, GameData.work_default_prio(k)))
	var nxt: int = {1: 2, 2: 3, 3: 0, 0: 1}.get(p, 1)
	selected.priorities[k] = nxt


func has_bed() -> bool:
	for c in world.buildings.keys():
		var b: Dictionary = world.buildings[c]
		if b["id"] == "bed":
			return true
	return false


func _toast_msg(t: String) -> void:
	_toast = t
	_toast_t = 2.2


# ---------- 繁殖 / 孵化 ----------

## 仓储上限：由所有已完工的箱子提供。每秒同步一次就够（不用每帧）。
var _store_sync_t := 0.0


func _sync_store_cap() -> void:
	_store_sync_t += get_process_delta_time()
	if _store_sync_t < 1.0:
		return
	_store_sync_t = 0.0
	var cap := int(world.fx_total("store"))
	# 无箱子时不限制（cap 0 = 不限），避免开局就因为「没仓库」而腐坏
	Game.store_cap = cap
	# 口粮天数要用伙伴数，Game 不能反向依赖 main，所以由 main 同步进去
	Game.partners_count = partners.size()
	# 维护费按「已完工建筑」收，所以同步的是 done_only=true 的数量。
	# 不能写 world.buildings.size() —— 那是格子数（虚高 2.18 倍，见 world.gd）。
	Game.buildings_count = world.count_buildings(true)


## 每秒推进一次繁殖与孵化。
##
## 设计要点：
## - **繁殖需要一个繁殖基地**，且两只亲本同星级 + 同属性（见 Breeding.can_breed）。
## - 繁殖完成后直接产出一颗蛋（进 Game.res["egg"]），蛋再放进孵化器才会孵。
##   分成两步是有意的：让「基地」和「孵化器」都有存在价值，而不是一个建筑干完。
## - 孵化时间按孵化器的 `incubate_rate` 加速（多造几个就能并行）。
func _tick_breeding(dt: float) -> void:
	if dt <= 0.0:
		return
	_tick_breeder(dt)
	_tick_incubator(dt)


## 木桌的**被动持续生产**：每张桌子自己攒进度，攒满一轮就结算一次。
##
## 为什么放在 Main 而不是 World：`world.gd` 刻意零引用 `Game`（依赖方向是
## Main → World 单向），而扣树果/加食物要写 `Game.res`。所以被动 tick 必须在这里，
## 和 `_tick_breeder` / `_tick_incubator` 并列 —— 它们是同一类「全局系统结算」。
##
## 和伙伴做饭的关系：伙伴来一趟是**加速**（推进 COOK_HAND_PUSH），不是唯一途径。
## 两条路径都走 `GameData.can_cook` 和 `GameData.cook_advance`，所以不会各扣各的。
func _tick_cooking(dt: float) -> void:
	if dt <= 0.0:
		return
	var tables: Array = world.buildings_of("table")
	if tables.is_empty():
		return
	# **单张桌子的倍率，不是所有桌子的总和。**
	# 这里如果用 `world.fx_total("cook_rate")`，那 N 张桌子会得到 N 倍率，
	# 再对每张桌子各乘一次 —— 实际速度变成 N²，摆两张桌子就快 4 倍。
	var rate := float(GameData.build_fx("table", "cook_rate", 1.0))
	if rate <= 0.0:
		rate = 1.0
	# 一秒能推进多少进度
	var step := dt / GameData.COOK_SECONDS * rate
	var dirty: Array = []
	for b in tables:
		if not bool(b.get("done", false)):
			continue
		var berry := int(Game.res.get("berry", 0))
		var food := int(Game.res.get("food", 0))
		if not GameData.can_cook(berry, food):
			# 料不够 / 食物满了 → 进度**不涨也不掉**。
			# 掉进度会让玩家觉得「东西坏了」，不涨最直观。
			continue
		var r := GameData.cook_advance(float(b.get("cook", 0.0)), step)
		var rounds := int(r.get("rounds", 0))
		# 一次跨多轮时，每轮都要重新判原料 —— 中途树果可能就不够了。
		# **只扣掉真的做了的那几轮**：break 出去之后要把没做的进度补回来，
		# 否则玩家会在原料断供时凭空丢进度，看起来像「桌子把料吃了」。
		var made := 0
		for i in rounds:
			if not GameData.can_cook(int(Game.res.get("berry", 0)),
					int(Game.res.get("food", 0))):
				break
			Game.res_add("berry", -GameData.COOK_BERRY_COST, "烹饪", "木桌")
			Game.res_add("food", GameData.COOK_FOOD_OUT, "烹饪", "木桌")
			Game.stat_cooked += 1
			made += 1
		b["cook"] = float(r.get("progress", 0.0)) + float(rounds - made)
		if made > 0:
			Game.log_event("木桌做好了 %d 份食物" % (made * GameData.COOK_FOOD_OUT), "cook")
		dirty.append(b["cell"])
	for c in dirty:
		world.refresh_building(c)


func _tick_breeder(dt: float) -> void:
	var bases: Array = world.buildings_of("breeder")
	var pair: Array = _breeding_state.get("pair", [])
	if pair.size() != 2:
		# 没在配对：找两只空闲且能配的
		var cand := _find_breed_pair()
		if cand.size() == 2:
			_breeding_state["pair"] = cand
			_breeding_state["t"] = 0.0
		return
	if bases.is_empty():
		_breeding_state["pair"] = []
		return

	var a := _partner_by_key(String(pair[0]))
	var b := _partner_by_key(String(pair[1]))
	if a == null or b == null:
		_breeding_state["pair"] = []
		return
	var chk := Breeding.can_breed(_breed_view(a), _breed_view(b))
	if not bool(chk.get("ok", false)):
		_breeding_state["pair"] = []
		return

	# 双方都要在基地附近才算「在进行中」
	var base: Dictionary = bases[0]
	var bc: Vector2i = base["cell"]
	if a.cell.distance_squared_to(bc) > 36 or b.cell.distance_squared_to(bc) > 36:
		a.command_goto(bc + Vector2i(1, 0))
		b.command_goto(bc + Vector2i(2, 0))
		return

	_breeding_state["t"] = float(_breeding_state.get("t", 0.0)) + dt
	var rate := world.fx_total("breed_rate")
	if rate <= 0.0:
		rate = 1.0
	if float(_breeding_state["t"]) < Breeding.BREED_SECONDS / rate:
		return

	# 产出蛋
	var rng := RandomNumberGenerator.new()
	rng.seed = int(Game.day) * 7919 + partners.size() * 131 + int(Game.hour)
	var egg := Breeding.roll_egg(_breed_view(a), _breed_view(b), rng)
	_breeding_state["pair"] = []
	_breeding_state["t"] = 0.0
	if egg.is_empty():
		Game.log_event("繁殖失败，两只伙伴不太合得来", "warn")
		return
	# 繁殖本身消耗精力 —— 不能无限刷
	a.energy = maxf(0.0, a.energy - Breeding.BREED_ENERGY_COST)
	b.energy = maxf(0.0, b.energy - Breeding.BREED_ENERGY_COST)
	Game.res_add("egg", 1, "繁殖产出", "%s × %s" % [a.nickname, b.nickname])
	Game.log_event("%s 和 %s 产下了一枚蛋（%s）"
		% [a.nickname, b.nickname, Breeding.egg_name(egg)], "story")
	_breeding_state["eggs"].append(egg)
	_toast_msg("产下一枚精灵蛋！放进孵化器吧")


## 把 Partner 节点转成 Breeding 需要的纯字典视图。
##
## 为什么不让 Breeding 直接吃 Partner：那样 Breeding 就依赖 Partner 类，
## 而 Partner 又依赖 World/Terrain，整个依赖图会缠死，也没法单测。
func _breed_view(p: Partner) -> Dictionary:
	return {
		"key": String(p.key),
		"stars": int(p.stars),
		"element": String(p.element),
		"energy": float(p.energy),
		"nickname": String(p.nickname),
	}


## 从商队货架买一件东西。成功返回 true。
##
## 蛋走**和繁殖完全一样的通道**（`_breeding_state["eggs"]`），所以玩家买到蛋之后
## 仍然要造孵化器、等 111 秒孵化 —— 金币买到的是「跳过配种」，不是「跳过整条生产线」。
## 这个取舍很重要：如果买蛋直接出伙伴，繁殖系统就没有存在意义了。
func buy_good(good_id: String) -> bool:
	var r := Game.caravan_buy(good_id)
	if not bool(r.get("ok", false)):
		var why := String(r.get("why", ""))
		if why != "":
			_toast_msg(why)
		return false
	var egg: Dictionary = r.get("egg", {})
	if egg.is_empty():
		return false
	_breeding_state["eggs"].append(egg)
	_toast_msg("买到 %s（%d★）！放进孵化器吧" % [
		Breeding.egg_name(egg), int(egg.get("stars", 1))])
	return true


## 从常驻商铺买一件东西。和 `buy_good` **只差一行**（走 Game.shop_buy 而不是
## Game.caravan_buy），但仍然是两个函数：以后商铺要加「限购」「涨价」之类的规则时，
## 改一处不会牵动商队。蛋同样进 `_breeding_state["eggs"]`，走完整孵化流程。
func shop_buy_good(good_id: String) -> bool:
	var r := Game.shop_buy(good_id)
	if not bool(r.get("ok", false)):
		var why := String(r.get("why", ""))
		if why != "":
			_toast_msg(why)
		return false
	var egg: Dictionary = r.get("egg", {})
	if egg.is_empty():
		return false
	_breeding_state["eggs"].append(egg)
	_toast_msg("从商铺买到 %s（%d★）！放进孵化器吧" % [
		Breeding.egg_name(egg), int(egg.get("stars", 1))])
	return true


func _tick_incubator(dt: float) -> void:
	var eggs: Array = _breeding_state.get("eggs", [])
	if eggs.is_empty():
		return
	var incs: Array = world.buildings_of("incubator")
	if incs.is_empty():
		return
	var rate := world.fx_total("incubate_rate")
	if rate <= 0.0:
		rate = 1.0

	# 每个孵化器最多孵一颗
	var used := {}
	for i in eggs.size():
		var egg: Dictionary = eggs[i]
		if String(egg.get("in_incubator", "")) != "":
			used[String(egg["in_incubator"])] = true

	for i in eggs.size():
		var egg: Dictionary = eggs[i]
		var slot := String(egg.get("in_incubator", ""))
		if slot == "":
			# 找个空的孵化器
			for inc in incs:
				var ck := SaveGame.v2i_key(inc["cell"])
				if not used.has(ck):
					egg["in_incubator"] = ck
					egg["t"] = 0.0
					used[ck] = true
					var ib: Dictionary = world.building_at(inc["cell"])
					if not ib.is_empty():
						ib["stored_egg"] = _egg_key(egg)
						world.refresh_building(inc["cell"])
					break
			continue
		egg["t"] = float(egg.get("t", 0.0)) + dt * rate
		if float(egg["t"]) < Breeding.HATCH_SECONDS:
			continue
		# 孵出来了
		var rk := _egg_key(egg)
		if not Species.has(rk):
			rk = "0002"
		_hatch(rk, egg)
		eggs.remove_at(i)
		return


## 这颗蛋孵出什么物种。
##
## **历史坑**：这里以前读 `result_key`，但 `Breeding._make_egg` 写的字段叫 `key`，
## 于是 `rk` 永远是空串、被兜底成 "0002" —— 不管父母是谁，孵出来一律是妙蛙种子。
## 现在以 `key` 为准，`result_key` 只作为老存档的兼容回退。
func _egg_key(egg: Dictionary) -> String:
	var k := String(egg.get("key", ""))
	if k != "":
		return k
	return String(egg.get("result_key", ""))


func _hatch(key: String, egg: Dictionary) -> void:
	var slot := String(egg.get("in_incubator", ""))
	if slot != "":
		var c := SaveGame.parse_v2i_key(slot)
		var ib: Dictionary = world.building_at(c)
		if not ib.is_empty():
			ib.erase("stored_egg")
			world.refresh_building(c)
	var lvl := 1 + int(Game.day / 12)
	var p := _spawn_partner(key, Terrain.CAMP + Vector2i(0, 3), lvl)
	if p != null:
		Game.stat_hatched += 1
		Game.log_event("%s 从蛋里孵出来了！" % p.nickname, "story")
		_toast_msg("%s 孵化成功！" % p.nickname)


func _find_breed_pair() -> Array:
	for i in partners.size():
		for j in range(i + 1, partners.size()):
			var a: Partner = partners[i]
			var b: Partner = partners[j]
			var chk := Breeding.can_breed(_breed_view(a), _breed_view(b))
			if bool(chk.get("ok", false)):
				return [String(a.key), String(b.key)]
	return []


func _partner_by_key(k: String) -> Partner:
	for p in partners:
		if String(p.key) == k:
			return p
	return null


# ---------- 战斗（战斗场 / 道馆） ----------
#
# 依赖方向：Main 把「伙伴 + 建筑」翻译成 Battle 要的纯数据，Battle 只管打。
# HUD 只读 `battle` 的 fighters 画血条，结算逻辑全在 `_finish_battle`。
#
# **为什么战斗必须是 Main 发起的、而不是伙伴自己触发**：
# 战斗是玩家的一次「主动选择」（花今天的额度 / 花报名费），
# 如果伙伴自己跑去打，玩家会莫名其妙掉精力和心情。

## 我方能出战的伙伴：精力 >= 0.15 的（太累的不上，避免「打完直接倒地」）。
## 最多带 GYM_TEAM_SIZE 只，按战力从高到低 —— 让最强的那几只上场。
func _battle_team() -> Array:
	var pool: Array = []
	for p in partners:
		if float(p.energy) < 0.15:
			continue
		pool.append(p)
	pool.sort_custom(func(a, b):
		return Species.power(Species.info(String(a.key))) > Species.power(Species.info(String(b.key))))
	var out: Array = []
	for i in mini(pool.size(), GameData.GYM_TEAM_SIZE):
		var p: Partner = pool[i]
		out.append({"key": String(p.key), "level": int(p.level)})
	return out


## 我方最高等级（决定对手多强）
func _team_top_level() -> int:
	var lv := 1
	for p in partners:
		lv = maxi(lv, int(p.level))
	return lv


## 有没有一座**已完工**的某种建筑。
##
## 不能直接用 `buildings_of(id)`：那个不看 done，所以在建的战斗场也能开打 ——
## 玩家会觉得「我还没造完怎么就能打了」。这里单独判一次。
func _has_done(id: String) -> bool:
	for b in world.buildings_of(id):
		if bool((b as Dictionary).get("done", false)):
			return true
	return false


## 开打一场战斗场。返回是否成功（额度用完 / 没有能打的伙伴 → false）。
func start_arena() -> bool:
	if battle != null:
		_toast_msg("还在战斗中")
		return false
	if not _has_done("arena"):
		_toast_msg("先造一座战斗场")
		return false
	var ours := _battle_team()
	if ours.is_empty():
		_toast_msg("没有能出战的伙伴（精力不足）")
		return false
	if not Game.arena_consume():
		_toast_msg("今天的战斗场额度用完了（每天 %d 场）" % GameData.ARENA_DAILY)
		return false

	# 对手：同等级左右，属性随机。**不用玩家自己的物种**是刻意的 ——
	# 打自己的镜像没有新鲜感，而且会让玩家觉得「对手就是我，那练级有什么意义」。
	var lvl := maxi(1, _team_top_level())
	var theirs := _roll_enemy_team(lvl, "")
	var b := Battle.new()
	b.setup(ours, theirs, Game.day * 1013 + Game.hour * 37 + Game.arena_today)
	battle = b
	_battle_kind = "arena"
	_battle_gym_el = ""
	_battle_reward = GameData.arena_reward(float(b.enemy_power()))
	_battle_team_keys.clear()
	for d in ours:
		_battle_team_keys.append(String((d as Dictionary).get("key", "")))
	_battle_fee_owed = 0
	Game.log_event("战斗场开打：对手战力 %d" % b.enemy_power(), "battle")
	return true


## 挑战一座道馆。`element` 是道馆属性。
func start_gym(element: String) -> bool:
	if battle != null:
		_toast_msg("还在战斗中")
		return false
	if not _has_done("gym"):
		_toast_msg("先造一座道馆")
		return false
	if not Game.gym_available(element):
		_toast_msg("%s属性道馆已经通关了" % element)
		return false
	var ours := _battle_team()
	if ours.is_empty():
		_toast_msg("没有能出战的伙伴（精力不足）")
		return false
	var fee := GameData.gym_fee(Game.gym_cleared.size())
	_battle_fee_owed = 0
	if fee > 0 and int(Game.res.get("gold", 0)) < fee:
		# 没钱不硬拦 —— 记成欠费，打赢后从奖金里扣。
		# 否则玩家会因为「钱花完了」而彻底卡在道馆门口，这是死锁。
		#
		# **已经欠着就不再累加**：连输几场时 gym_debt 会一路涨到 5、6，
		# 之后赢一场只还掉一笔，玩家永远还不清。欠费上限就是一笔报名费。
		if Game.gym_debt <= 0:
			Game.gym_debt = 1
		_battle_fee_owed = fee
		Game.log_event("道馆报名费欠着（%d 金），打赢后从奖金里扣" % fee, "warn")
	else:
		Game.spend_gold(fee, "道馆报名费", element + "属性道馆")

	var lvl := maxi(1, _team_top_level() + GameData.GYM_LEVEL_BONUS)
	var theirs := _roll_enemy_team(lvl, element)
	var b := Battle.new()
	b.setup(ours, theirs, Game.day * 7717 + int(element.unicode_at(0)) * 131 + Game.gym_cleared.size())
	battle = b
	_battle_kind = "gym"
	_battle_gym_el = element
	_battle_reward = GameData.GYM_REWARD_GOLD
	_battle_team_keys.clear()
	for d in ours:
		_battle_team_keys.append(String((d as Dictionary).get("key", "")))
	Game.log_event("挑战%s属性道馆（馆主 Lv.%d，%d 只）" % [element, lvl, theirs.size()], "battle")
	return true


## 掷一支敌方队伍。`element` 非空时**尽量**都用那个属性（道馆主题）。
##
## 为什么「尽量」：五行里每个属性对应的物种数量不一样（木/火最多，金最少），
## 硬要求全员同属性会在金系道馆里凑不满 3 只。凑不满就补别的属性，
## 但馆主（第一只）一定是本系 —— 玩家一眼能看出这是「火系道馆」。
func _roll_enemy_team(level: int, element: String) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = Game.day * 3301 + level * 17 + Game.arena_today * 7 + element.length()
	var pool_all: Array = Species.keys()
	var pool_el: Array = []
	if element != "":
		for k in pool_all:
			if String(Species.info(String(k)).get("element", "")) == element:
				pool_el.append(k)
	var out: Array = []
	var n := GameData.GYM_TEAM_SIZE
	for i in n:
		var pool: Array = pool_el if (i == 0 and not pool_el.is_empty()) else pool_all
		if pool.is_empty():
			pool = pool_all
		if pool.is_empty():
			break
		var k := String(pool[rng.randi_range(0, pool.size() - 1)])
		# 等级错开：第一只（馆主）满级，后面的略低 —— 让战斗有「先难后易」的节奏
		var lv := level if i == 0 else maxi(1, level - i)
		out.append({"key": k, "level": lv})
	return out


## 每帧推进战斗。HUD 只画不推。
func _tick_battle(dt: float) -> void:
	if battle == null:
		return
	var running := battle.tick(dt)
	if not running:
		_finish_battle()


## 结算。**先清 battle 再发奖励** —— 奖励里可能再触发 UI 刷新，
## 如果那时 battle 还在，HUD 会画出一场已经结束的残留战场。
func _finish_battle() -> void:
	if battle == null:
		return
	var res := battle.winner()
	var kind := _battle_kind
	var gym_el := _battle_gym_el
	var reward := _battle_reward
	var enemy_power := battle.enemy_power()
	var survivors := battle.survivors().size()
	var fought: Array = _battle_team_keys.duplicate()
	var fee_owed: int = _battle_fee_owed
	battle = null
	_battle_kind = ""
	_battle_gym_el = ""
	_battle_reward = 0
	_battle_team_keys.clear()
	_battle_fee_owed = 0

	# 出战过的伙伴掉精力。**只扣真正上场的** —— 用开打时定格的名单，
	# 不重新按精力筛（那样会扣到没上场的人头上，见 `_battle_team_keys` 的注释）。
	var cost := GameData.ARENA_ENERGY_COST
	for p in partners:
		if String(p.key) in fought:
			p.energy = maxf(0.0, float(p.energy) - cost)

	if res == 1:
		# 赢
		if kind == "gym":
			var gold := reward
			if fee_owed > 0:
				# 欠的报名费从奖金里先扣。**用开打时记下的金额**，
				# 不用 gym_fee(cleared-1) 反推：先输后赢时 cleared 还没变，
				# 反推会算出 0，欠费就永远扣不掉了。
				var owed := mini(gold, fee_owed)
				gold -= owed
				Game.gym_debt = maxi(0, Game.gym_debt - 1)
			Game.earn_gold(gold, "道馆奖金", gym_el + "属性道馆")
			if Game.gym_clear(gym_el):
				Game.log_event("%s属性道馆通关！（%d/%d）" % [
					gym_el, Game.gym_cleared.size(), GameData.GYM_ELEMENTS.size()], "story")
			for p in partners:
				p.mood = minf(1.0, float(p.mood) + GameData.GYM_REWARD_MOOD)
			_toast_msg("%s属性道馆通关！+%d 金" % [gym_el, gold])
		else:
			Game.earn_gold(reward, "战斗场奖金", "对手战力 %d" % enemy_power)
			_toast_msg("战斗场获胜！+%d 金" % reward)
		Game.log_event("战斗胜利（我方存活 %d）" % survivors, "battle")
	else:
		# 输或平：我方全体掉心情。**不掉金币** —— 输了还罚款会让人不敢打。
		for p in partners:
			p.mood = maxf(0.0, float(p.mood) - GameData.ARENA_LOSE_MOOD)
		if res == 2:
			_toast_msg("战斗超时，双方势均力敌")
		else:
			_toast_msg("战斗失败…大家有点沮丧")
		Game.log_event("战斗失利", "battle")


## 战斗中禁止弹出建造菜单 / 让伙伴干别的（HUD 会读这个）
func in_battle() -> bool:
	return battle != null


# ---------- 新手引导 ----------

## 每 0.25 秒检查一次引导条件（不必每帧）
var _guide_t := 0.0


func _poll_guide() -> void:
	_guide_t += get_process_delta_time()
	if _guide_t < 0.25:
		return
	_guide_t = 0.0

	var ctx := {
		"has_selection": selected != null,
		"wood": int(Game.res.get("wood", 0)),
		"harvested": int(Game.stat_harvested),
		"built": int(Game.stat_built),
		"beds": world.buildings_of("bed").size(),
		"farms": world.buildings_of("farm").size(),
		"cooked": int(Game.stat_cooked),
		"hatched": int(Game.stat_hatched),
		"slept": bool(Game.stat_slept),
	}
	var newly := Guide.poll(ctx)
	for i in newly:
		var st: Dictionary = Guide.STEPS[i]
		Game.log_event("✓ %s" % String(st["title"]), "story")
		_toast_msg("目标完成：%s" % String(st["title"]))


# ---------- HUD 存档接口 ----------

func hud_save() -> void:
	if save_game(save_slot):
		_toast_msg("已保存")


func hud_load() -> void:
	if not SaveGame.exists(save_slot):
		_toast_msg("没有存档")
		return
	get_tree().reload_current_scene()


func hud_new_game() -> void:
	SaveGame.delete(save_slot)
	get_tree().reload_current_scene()


# ---------- 自检 ----------

## 自检辅助：在营地里找一块能放下 `id` 的空地并**瞬间建成**，返回它的格子。
## 找不到就返回 `Vector2i(-1, -1)`（调用方据此跳过，不算失败）。
##
## 为什么要有这个：像水井/火盆这类「效果只体现在 fx_total 上」的建筑，
## 不真的放一座下去就测不出通路有没有接上。
func _selftest_place(id: String) -> Vector2i:
	var def: Dictionary = GameData.BUILD_DEFS.get(id, {})
	if def.is_empty():
		return Vector2i(-1, -1)
	var size: Vector2i = def["size"]
	var c := Terrain.CAMP
	for dy in range(-8, 9):
		for dx in range(-8, 9):
			var cell := c + Vector2i(dx, dy)
			if not world.can_place(id, cell):
				continue
			var b := world.place_building(id, cell, true)
			if not b.is_empty():
				return cell
	return Vector2i(-1, -1)


## `--selftest`：不开窗口，跑一遍存档往返 + 数据/素材一致性检查。
## 给启动器和 CI 用。任何一项失败都会返回非 0 退出码。
func _run_selftest() -> void:
	var fails: Array[String] = []
	var oks: Array[String] = []

	# 1) 物种数据
	var n := Species.count()
	if n >= 2:
		oks.append("物种数据 %d 条（来源 %s）" % [n, Species.loaded_from])
	else:
		fails.append("物种数据只有 %d 条" % n)
	if Species.loaded_from != "json":
		fails.append("没有读到 data/species.json（来源=%s），请先跑 export_data.py" % Species.loaded_from)

	# 2) 每只精灵都要有能画的贴图
	for k in Species.keys():
		var mode := Species.render_mode(k)
		if mode == "none":
			fails.append("物种 %s 没有任何贴图（立绘/世界图都缺）" % k)
			continue
		var sz := SpriteSet.static_size(k)
		if sz.x <= 16 and sz.y <= 16:
			fails.append("物种 %s 贴图尺寸异常 %s" % [k, sz])
		else:
			oks.append("物种 %s 用 %s 渲染，贴图 %dx%d" % [k, mode, sz.x, sz.y])

	# 3) 存档往返
	var slot := "_selftest"
	SaveGame.delete(slot)
	var payload := {
		"version": SaveGame.VERSION,
		"game": {"day": 7, "hour": 13, "minute": 42, "res": {"wood": 123, "berry": 9},
			"logs": [{"text": "测试", "kind": "system"}], "save_id": "selftest"},
		"terrain": {"seed": 1234, "gen": 1, "decor": {}, "trample": {}},
		"world": {"10,10": {"id": "bed", "done": true, "work_left": 0, "hp": 100}},
		"partners": [{"key": "0002", "level": 9, "cell": [5, 6], "home": [7, 8],
			"hunger": 0.5, "energy": 0.5, "mood": 0.5}],
		"camera": [100, 200],
	}
	if SaveGame.save(slot, payload):
		var back := SaveGame.load_slot(slot)
		if back.is_empty():
			fails.append("存档写进去了但读不出来")
		else:
			var g2 = back.get("game", {})
			if int(g2.get("day", 0)) != 7:
				fails.append("存档 day 往返错误：%s" % g2.get("day"))
			elif int((g2.get("res", {}) as Dictionary).get("wood", 0)) != 123:
				fails.append("存档资源往返错误")
			else:
				oks.append("存档往返正常（v%d）" % int(back.get("version", 0)))
		# 损坏主档 → 必须能从 .bak 恢复
		var ap := SaveGame.slot_path(slot)
		var f := FileAccess.open(ap, FileAccess.WRITE)
		if f:
			f.store_string("{ 这不是 json ")
			f.close()
		var rec := SaveGame.load_slot(slot)
		if rec.is_empty():
			fails.append("主档损坏后没能从 .bak 恢复")
		else:
			oks.append("主档损坏时可从备份恢复")
		SaveGame.delete(slot)
	else:
		fails.append("存档写入失败")

	# 4) 版本门禁：未来版本的存档必须被拒绝，而不是硬读成默认值再写回去抹平数据
	var future := {"version": SaveGame.VERSION + 5, "game": {"day": 99}}
	if SaveGame._migrate(future).is_empty():
		oks.append("未来版本存档被正确拒绝（v%d）" % (SaveGame.VERSION + 5))
	else:
		fails.append("未来版本存档居然加载成功了，会抹平新字段")
	# 5) 老存档（无版本号）必须能迁移到当前版本，不能被拒
	var ancient := {"game": {"day": 3}}
	var mig := SaveGame._migrate(ancient)
	if int(mig.get("version", 0)) == SaveGame.VERSION:
		oks.append("无版本号的老存档能迁到 v%d" % SaveGame.VERSION)
	else:
		fails.append("无版本号的老存档迁移失败")

	# 6) 真正的整局往返：开一局 → 存 → 改乱当前状态 → 读回来 → 比对。
	#    上面第 3 项测的是 SaveGame 这层，这里测的是 to_save_dict/load_game 这层，
	#    两边都得过，存档才算真的能用。
	var rt_slot := "_selftest_rt"
	SaveGame.delete(rt_slot)
	_new_game()
	if world == null or partners.is_empty():
		fails.append("整局往返：新开局没造出世界/精灵")
	else:
		Game.res["wood"] = 777
		Game.day = 42
		var before_n := partners.size()
		var before_keys: Array = []
		for p in partners:
			before_keys.append(p.key)
		var before_built := world.buildings.size()
		var before_cell: Vector2i = partners[0].cell
		var wrote := SaveGame.save(rt_slot, to_save_dict())
		if not wrote:
			fails.append("整局往返：保存失败")
		else:
			# 把当前状态改乱，确保「读回来」不是恰好读到内存里的旧值
			Game.res["wood"] = 0
			Game.day = 1
			partners.clear()
			var ok_load := load_game(rt_slot)
			if not ok_load:
				fails.append("整局往返：load_game 返回 false")
			else:
				var after_keys: Array = []
				for p in partners:
					after_keys.append(p.key)
				var problems: Array[String] = []
				if int(Game.day) != 42:
					problems.append("天数 %d≠42" % int(Game.day))
				if int(Game.res.get("wood", -1)) != 777:
					problems.append("木材 %s≠777" % Game.res.get("wood"))
				if partners.size() != before_n:
					problems.append("精灵数 %d≠%d" % [partners.size(), before_n])
				if after_keys != before_keys:
					problems.append("精灵编号 %s≠%s" % [after_keys, before_keys])
				if world.buildings.size() != before_built:
					problems.append("建筑数 %d≠%d" % [world.buildings.size(), before_built])
				if partners.size() > 0 and partners[0].cell != before_cell:
					problems.append("精灵位置 %s≠%s" % [partners[0].cell, before_cell])
				if problems.is_empty():
					oks.append("整局往返正常（%d 只精灵 / %d 座建筑 / 第 %d 天）"
						% [partners.size(), world.buildings.size(), int(Game.day)])
				else:
					fails.append("整局往返不一致：" + "，".join(problems))
		SaveGame.delete(rt_slot)

	# 7) 金币经济：维护费按建筑数收、商队窗口/钱包/卖货三件事都要对。
	#    这几条是 docs/07 的核心不变量，回归时最容易被顺手改坏。
	_check_economy(oks, fails)

	print("")
	print("========== 自检 ==========")
	for s in oks:
		print("  [OK]   ", s)
	for s in fails:
		print("  [FAIL] ", s)
	print("==========================")
	if fails.is_empty():
		print("全部通过（%d 项）" % oks.size())
		get_tree().quit(0)
	else:
		print("失败 %d 项" % fails.size())
		get_tree().quit(1)


## 金币经济的自检。只读/只在局部改状态，跑完恢复现场 ——
## 它会临时改 Game.res 和 day，所以必须在整局往返那项之后跑（前面已用完世界状态）。
func _check_economy(oks: Array[String], fails: Array[String]) -> void:
	# 7.1 维护费必须按「建筑数」算，不是格子数
	if world == null:
		fails.append("经济自检：没有世界")
		return
	var cells := world.buildings.size()
	var real := world.count_buildings(false)
	if real <= 0:
		fails.append("经济自检：count_buildings 返回 0，但开局至少有 6 座")
	elif real > cells:
		fails.append("经济自检：count_buildings(%d) 大于格子数(%d)，去重逻辑反了" % [real, cells])
	else:
		oks.append("建筑按格去重：%d 格 → %d 座" % [cells, real])

	# 7.2 维护费公式
	var due := GameData.upkeep_per_day(2, 6)
	if absf(due - 8.9) > 0.001:
		fails.append("经济自检：2 伙伴 6 建筑的维护费应为 8.9，实际 %.2f" % due)
	else:
		oks.append("维护费公式：2 伙伴 6 建筑 = 8.9 金/天")

	# 7.3 商队时间窗口。基准：第 2 天 08:00 第一次到达，停 24 小时。
	var cases := [
		{"d": 1, "h": 8, "act": false, "why": "第 1 天还没来"},
		{"d": 2, "h": 7, "act": false, "why": "第 2 天 07:00 还没到"},
		{"d": 2, "h": 8, "act": true, "why": "第 2 天 08:00 刚到"},
		{"d": 2, "h": 20, "act": true, "why": "停留期内"},
		{"d": 3, "h": 8, "act": false, "why": "第 3 天 08:00 已走"},
		{"d": 4, "h": 8, "act": true, "why": "第 4 天 08:00 第二支"},
	]
	var bad: Array[String] = []
	for c in cases:
		if Caravan.is_active(int(c["d"]), int(c["h"])) != bool(c["act"]):
			bad.append(String(c["why"]))
	if bad.is_empty():
		oks.append("商队窗口：6 个时间点全对（2 天一轮、停 1 天）")
	else:
		fails.append("商队窗口错误：" + "，".join(bad))

	# 7.4 钱包成长 + 封顶
	if GameData.caravan_wallet(1) != 40:
		fails.append("商队钱包：第 1 次应为 40，实际 %d" % GameData.caravan_wallet(1))
	elif GameData.caravan_wallet(11) != 120:
		fails.append("商队钱包：第 11 次应封顶 120，实际 %d" % GameData.caravan_wallet(11))
	elif GameData.caravan_wallet(999) != 120:
		fails.append("商队钱包：第 999 次应封顶 120，实际 %d" % GameData.caravan_wallet(999))
	else:
		oks.append("商队钱包：40 → 120 封顶（第 11 次到顶）")

	# 7.5 卖货：扣货、加钱、额度递减，且不会超卖
	var keep_res := Game.res.duplicate()
	var keep_day := Game.day
	var keep_hour := Game.hour
	var keep_no := Game.caravan_no
	var keep_spent := Game.caravan_spent
	Game.day = 2
	Game.hour = 8
	Game.caravan_no = 0
	Game.caravan_spent = 0
	Game.res["wood"] = 100
	Game.res["gold"] = 0
	var sold := Game.caravan_sell("wood", 999)
	# 钱包 40、单价 1 → 最多卖 40 个
	if sold != 40:
		fails.append("卖货：钱包 40 金 / 单价 1 应能卖 40 个，实际 %d" % sold)
	elif int(Game.res.get("gold", 0)) != 40:
		fails.append("卖货：应得 40 金，实际 %s" % Game.res.get("gold"))
	elif int(Game.res.get("wood", 0)) != 60:
		fails.append("卖货：应剩 60 木，实际 %s" % Game.res.get("wood"))
	elif Game.caravan_gold_left() != 0:
		fails.append("卖货：额度应归零，实际 %d" % Game.caravan_gold_left())
	elif Game.caravan_sell("wood", 1) != 0:
		fails.append("卖货：额度用完后还能卖")
	else:
		oks.append("卖货：100 木卖满 40 金额度后拒绝继续卖")
	# 金币是货币，不该出现在收购清单里（否则能凭空造钱）
	if Caravan.accepts("gold"):
		fails.append("卖货：金币居然在收购清单里")

	# 7.6 买货：扣钱、产出蛋、钱不够买不了、商队不在也买不了。
	#     **买不占收货额度** —— 这是刻意的：否则玩家买了东西就卖不动货。
	var keep_gold := int(Game.res.get("gold", 0))
	var keep_bought := Game.caravan_bought
	Game.day = 2
	Game.hour = 8
	Game.caravan_no = 0
	Game.caravan_spent = 0
	Game.res["gold"] = 200
	var before_eggs: int = _breeding_state.get("eggs", []).size()
	var ok_buy := buy_good("egg_common")
	var eggs_now: Array = _breeding_state.get("eggs", [])
	if not ok_buy:
		fails.append("买货：200 金却买不了 60 金的普通蛋")
	elif int(Game.res.get("gold", 0)) != 140:
		fails.append("买货：买 60 金的蛋后应剩 140 金，实际 %s" % Game.res.get("gold"))
	elif eggs_now.size() != before_eggs + 1:
		fails.append("买货：蛋没有进队列（%d → %d）" % [before_eggs, eggs_now.size()])
	elif Game.caravan_gold_left() != 40:
		# 收货额度仍是满的 40 —— 买不该消耗它
		fails.append("买货：买货不应消耗收货额度，实际剩 %d" % Game.caravan_gold_left())
	else:
		# 买来的蛋必须真的能孵出对应物种（曾经因为读错字段，所有蛋都孵成妙蛙种子）
		var bought: Dictionary = eggs_now[eggs_now.size() - 1]
		var bk := _egg_key(bought)
		if bk == "" or not Species.has(bk):
			fails.append("买货：蛋的物种 key 无效（%s）" % bk)
		elif int(bought.get("stars", 0)) < 1:
			fails.append("买货：蛋的星级无效（%s）" % bought.get("stars"))
		else:
			oks.append("买货：60 金买到 %d★ %s（%s），且不占收货额度"
				% [int(bought.get("stars", 1)), String(bought.get("element", "")),
					String(Species.get_field(bk, "name", bk))])
	# 钱不够
	Game.res["gold"] = 10
	if buy_good("egg_common"):
		fails.append("买货：10 金居然买得起 60 金的蛋")
	else:
		oks.append("买货：金币不足时拒绝购买")
	# 商队不在营地
	Game.res["gold"] = 999
	Game.day = 5
	Game.hour = 20
	Game.caravan_no = 0
	if buy_good("egg_common"):
		fails.append("买货：商队不在营地也能买")
	else:
		oks.append("买货：商队不在营地时拒绝购买")
	# 收尾：把买货塞进去的蛋拿掉，别污染后面的存档往返测试
	var eq: Array = _breeding_state.get("eggs", [])
	# 7.7 端到端：买来的蛋放孵化器里孵完，必须孵出**蛋上写的那个物种**。
	#     这是回归测试 —— 曾经 `_tick_incubator` 读 `result_key` 而蛋里存的是 `key`，
	#     于是所有蛋（不管父母是谁、买的什么）都孵成 "0002" 妙蛙种子。
	if eq.size() > before_eggs:
		var probe: Dictionary = eq[eq.size() - 1]
		var want_key := _egg_key(probe)
		if want_key == "" or not Species.has(want_key):
			fails.append("孵蛋：蛋的 key 无效（%s）" % want_key)
		else:
			# 自检环境不保证有孵化器 —— 现场造一个，跑真正的端到端。
			# 位置挑营地附近一块空地，造不出来就退化成「只验 key」。
			var inc: Dictionary = {}
			for dy in range(-6, 7):
				for dx in range(-6, 7):
					var c := Terrain.CAMP + Vector2i(dx, dy)
					if world.can_place("incubator", c):
						inc = world.place_building("incubator", c, true)
						break
				if not inc.is_empty():
					break
			if inc.is_empty():
				oks.append("孵蛋：蛋的 key 有效（%s），但找不到空地建孵化器，跳过实测"
					% want_key)
			else:
				var n_before := partners.size()
				# 直接把进度推过阈值，下一 tick 就会孵出来
				probe["t"] = Breeding.HATCH_SECONDS + 1.0
				probe["in_incubator"] = SaveGame.v2i_key(inc["cell"])
				_tick_incubator(0.0)
				if partners.size() != n_before + 1:
					fails.append("孵蛋：推进到 %d 秒后没有孵出伙伴（%d → %d）"
						% [int(Breeding.HATCH_SECONDS), n_before, partners.size()])
				else:
					var hatched: Partner = partners[partners.size() - 1]
					if String(hatched.key) != want_key:
						fails.append("孵蛋：应孵出 %s，实际 %s（蛋上的 key 被丢了）"
							% [want_key, String(hatched.key)])
					else:
						oks.append("孵蛋：买来的蛋孵出了正确的 %s"
							% String(Species.get_field(want_key, "name", want_key)))
					# 收尾：把测试孵出来的伙伴和临时孵化器拿掉
					partners.remove_at(partners.size() - 1)
					hatched.queue_free()
				world.remove_building(inc["cell"])
	while eq.size() > before_eggs:
		eq.pop_back()
	Game.caravan_bought = keep_bought
	Game.res = keep_res
	Game.day = keep_day
	Game.hour = keep_hour
	Game.caravan_no = keep_no
	Game.caravan_spent = keep_spent

	# 7.8 木桌被动生产：不派伙伴，桌子自己也要能攒出食物来。
	#     这是「木桌像农田一样持续生产」的核心回归项。
	var keep_res2 := Game.res.duplicate()
	# 开局营地本来就有 1 张桌子（`_build_starting_camp`），**直接用它** ——
	# 再建一张会让下面的「一轮应产 N 份」按桌子数翻倍，测试就测不出单桌逻辑了。
	var tables_now: Array = world.buildings_of("table")
	if tables_now.is_empty():
		oks.append("木桌生产：营地没有木桌，跳过")
	else:
		var tcell: Vector2i = tables_now[0]["cell"]
		var tb: Dictionary = world.building_at(tcell)
		# 清掉进度，从零开始测一轮
		tb["cook"] = 0.0
		Game.res["berry"] = 60
		Game.res["food"] = 0
		var f0 := int(Game.res.get("food", 0))
		# 跑够一轮多一点的时间（COOK_SECONDS + 20%），应该至少出一轮
		_tick_cooking(GameData.COOK_SECONDS * 1.2)
		var f1 := int(Game.res.get("food", 0))
		if f1 <= f0:
			fails.append("木桌生产：跑了 %.0f 秒食物没增加（%d → %d）"
				% [GameData.COOK_SECONDS * 1.2, f0, f1])
		elif f1 - f0 != GameData.COOK_FOOD_OUT:
			fails.append("木桌生产：一轮应产 %d 份，实际 %d"
				% [GameData.COOK_FOOD_OUT, f1 - f0])
		elif int(Game.res.get("berry", 0)) != 60 - GameData.COOK_BERRY_COST:
			fails.append("木桌生产：应消耗 %d 树果，实际剩 %s"
				% [GameData.COOK_BERRY_COST, Game.res.get("berry")])
		else:
			oks.append("木桌生产：无人值守跑了 %.0f 秒，自动产出 %d 份食物"
				% [GameData.COOK_SECONDS * 1.2, f1 - f0])
		# 食物堆满时必须停产（不然树果会被白白烧掉）
		Game.res["food"] = GameData.COOK_FOOD_CAP
		Game.res["berry"] = 60
		_tick_cooking(GameData.COOK_SECONDS * 2.0)
		if int(Game.res.get("berry", 0)) != 60:
			fails.append("木桌生产：食物满了还在烧树果（剩 %s）" % Game.res.get("berry"))
		else:
			oks.append("木桌生产：食物堆满时停产，不白烧树果")
	Game.res = keep_res2

	# 7.9 商铺：三条硬约束的回归（比商队便宜 → 必须真的便宜、且不高于商队）。
	#     这是「商铺不能替代商队」的唯一可测证据，改数值时必须同步改这里。
	var keep_gold_shop := int(Game.res.get("gold", 0))
	var keep_wood_shop := int(Game.res.get("wood", 0))
	# (a) 商铺收价必须严格低于商队 —— **按整批算**，不是按单价。
	#     这里测的是「卖 10 个拿到的钱 < 商队卖 10 个拿到的钱」，
	#     因为「60% 价」的实际含义是整批折扣，不是逐单价取整。
	var bad_price := false
	for rid in GameData.RES_DEFS.keys():
		var s_id := String(rid)
		if not Shop.accepts(s_id):
			continue
		var cp := int(GameData.SELL_PRICE.get(s_id, 0)) * 10
		var sp := Shop.payout(s_id, 10)
		if sp >= cp or sp <= 0:
			fails.append("商铺：%s 卖 10 个得 %d 金，不低于商队 %d 金（商铺会替代商队）"
				% [GameData.res_name(s_id), sp, cp])
			bad_price = true
	if not bad_price:
		oks.append("商铺：卖 10 个的整批收价都低于商队（60% 折扣成立）")
	# (b) 实际卖一次：库存要减、金币要加、金额对得上
	#     **`shop_sell` 返回的是「卖出的个数」，不是金币** —— 别拿它当钱比。
	Game.res["wood"] = 40
	Game.res["gold"] = 0
	var n_sold := Game.shop_sell("wood", 10)
	var want_got := Shop.payout("wood", 10)
	var gold_after := int(Game.res.get("gold", 0))
	if n_sold != 10:
		fails.append("商铺：想卖 10 个木材，实际卖出 %d 个" % n_sold)
	elif gold_after != want_got:
		fails.append("商铺：卖 10 木材应得 %d 金，实际 %d" % [want_got, gold_after])
	elif int(Game.res.get("wood", 0)) != 30:
		fails.append("商铺：卖 10 木材后库存应为 30，实际 %s" % Game.res.get("wood"))
	else:
		oks.append("商铺：卖 10 木材得 %d 金，库存 40 → 30" % gold_after)
	# (c) 没有额度上限：连续卖 3 次都该成功（商队会在额度用完后拒绝）
	Game.res["wood"] = 30
	var sold_all := 0
	for _i in 3:
		if Game.shop_sell("wood", 10) > 0:
			sold_all += 1
	if sold_all != 3:
		fails.append("商铺：连续卖 3 次只成功 %d 次（商铺不该有额度上限）" % sold_all)
	else:
		oks.append("商铺：连卖 3 次都成功（无额度上限）")
	# (d) 「卖 1 个」的诚实性：
	#     低价物资（木材 0.6 金/个）卖 1 个确实是 0 金 —— 这是**整批折扣的
	#     正确结果**，不是 bug。但界面上这种按钮必须禁用，否则「点了没反应
	#     还扣货」会被当成坏掉。所以这里测的是：**凡是 accepts 的物资，
	#     卖满 10 个必须能拿到钱**；卖 1 个得 0 的，`can_sell_one` 必须为假。
	var ten_ok := true
	for rid in GameData.RES_DEFS.keys():
		var s_id2 := String(rid)
		if not Shop.accepts(s_id2):
			continue
		if Shop.payout(s_id2, 10) <= 0:
			fails.append("商铺：%s 收了但卖 10 个也是 0 金（这物资不该收）"
				% GameData.res_name(s_id2))
			ten_ok = false
		elif Shop.payout(s_id2, 1) <= 0 and Shop.can_sell_one(s_id2):
			fails.append("商铺：%s 卖 1 个得 0 金，但 can_sell_one 为真（按钮会骗人）"
				% GameData.res_name(s_id2))
			ten_ok = false
	if ten_ok:
		oks.append("商铺：可收物资卖满 10 个都有钱，「卖1」按钮只在真能拿到钱时可用")
	# (e) 买价必须高于商队
	var bad_buy := false
	for gid in Caravan.SHELF_ORDER:
		var bp := Shop.good_price(String(gid))
		var cp2 := Caravan.good_price(String(gid))
		if bp <= cp2 or bp <= 0:
			fails.append("商铺：%s 卖价 %d 不高于商队 %d（随时买该有溢价）"
				% [gid, bp, cp2])
			bad_buy = true
	if not bad_buy:
		oks.append("商铺：所有货的卖价都高于商队（1.5 倍溢价成立）")
	Game.res["gold"] = keep_gold_shop
	Game.res["wood"] = keep_wood_shop

	# 7.10 战斗场额度：每天 3 场，且**跨天要能重置**。
	#      重置不能只靠 _on_new_day —— 读档到更早一天会卡在「今天打满了」。
	var keep_arena_day := Game.arena_day
	var keep_arena_today := Game.arena_today
	Game.arena_day = 0
	Game.arena_today = 0
	Game.day = 5
	if Game.arena_left() != GameData.ARENA_DAILY:
		fails.append("战斗场：新的一天应该有 %d 场，实际 %d"
			% [GameData.ARENA_DAILY, Game.arena_left()])
	else:
		oks.append("战斗场：新的一天额度 %d 场" % GameData.ARENA_DAILY)
	var consumed := 0
	for _i in GameData.ARENA_DAILY + 1:
		if Game.arena_consume():
			consumed += 1
	if consumed != GameData.ARENA_DAILY:
		fails.append("战斗场：应能消费 %d 次，实际 %d" % [GameData.ARENA_DAILY, consumed])
	elif Game.arena_left() != 0:
		fails.append("战斗场：打满后剩余应为 0，实际 %d" % Game.arena_left())
	else:
		oks.append("战斗场：打满 %d 场后拒绝继续（额度生效）" % consumed)
	# 拨回更早的一天 → 额度必须自己重置（不依赖 _on_new_day）
	Game.day = 3
	if Game.arena_left() != GameData.ARENA_DAILY:
		fails.append("战斗场：拨回更早的一天额度没重置（读档会卡住）")
	else:
		oks.append("战斗场：拨回更早的一天，额度自动重置")
	Game.day = keep_arena_day if keep_arena_day > 0 else 1
	Game.arena_day = keep_arena_day
	Game.arena_today = keep_arena_today

	# 7.11 道馆：第一座免费、之后收费；通关记录不能重复。
	var keep_cleared: Array = Game.gym_cleared.duplicate()
	var keep_debt := Game.gym_debt
	Game.gym_cleared.clear()
	Game.gym_debt = 0
	if GameData.gym_fee(0) != 0:
		fails.append("道馆：第一座报名费应为 0（新手没钱），实际 %d" % GameData.gym_fee(0))
	elif GameData.gym_fee(1) <= 0:
		fails.append("道馆：第二座应该有报名费，实际 %d" % GameData.gym_fee(1))
	else:
		oks.append("道馆：第一座免费、第二座起收 %d 金" % GameData.gym_fee(1))
	var el0 := String(GameData.GYM_ELEMENTS[0])
	if not Game.gym_available(el0):
		fails.append("道馆：%s 属性一开始应该可挑战" % el0)
	elif not Game.gym_clear(el0):
		fails.append("道馆：%s 属性通关记录写入失败" % el0)
	elif Game.gym_available(el0):
		fails.append("道馆：%s 属性通关后仍可挑战" % el0)
	elif Game.gym_clear(el0):
		fails.append("道馆：%s 属性重复通关被接受了（进度会虚高）" % el0)
	else:
		oks.append("道馆：%s 属性通关后不可重复挑战（进度不虚高）" % el0)
	if Game.all_gyms_cleared():
		fails.append("道馆：只通了 1 座就判定全通")
	else:
		oks.append("道馆：只通 1 座时不判定全通")
	Game.gym_cleared = keep_cleared
	Game.gym_debt = keep_debt

	# 7.12 水井 / 火盆：建筑效果必须真的作用到数值上。
	#      这两个是「fx_total 汇总 → 具体逻辑读取」的端到端回归 ——
	#      中间任何一环断了（写错 fx 名、忘了读）这里都会红。
	#
	# **不能直接断言「没建就该是 0」**：营地开局的盆栽本来就带 mood_aura
	# （0.003/秒），所以 mood_aura 天生非零。正确做法是「建一座 → 总量增加
	# 对应值 → 拆掉 → 回到原值」，这样才测到通路，而不是测到开局配置。
	var base_boost := world.fx_total("farm_boost")
	var base_aura := world.fx_total("mood_aura")
	var keep_food3 := int(Game.res.get("food", 0))
	var probe_well := _selftest_place("well")
	if probe_well == Vector2i(-1, -1):
		oks.append("水井：找不到空地放水井，跳过（不影响结论）")
	else:
		var after_boost := world.fx_total("farm_boost")
		var want_boost := float(GameData.build_fx("well", "farm_boost", 0))
		if absf(after_boost - (base_boost + want_boost)) > 0.001:
			fails.append("水井：放下后 farm_boost 应 %.2f，实际 %.2f（fx 没接上）"
				% [base_boost + want_boost, after_boost])
		else:
			oks.append("水井：放下后 farm_boost %.2f → %.2f（效果接上了）"
				% [base_boost, after_boost])
		world.remove_building(probe_well)
		if absf(world.fx_total("farm_boost") - base_boost) > 0.001:
			fails.append("水井：拆掉后 farm_boost 没回到 %.2f" % base_boost)
		else:
			oks.append("水井：拆掉后 farm_boost 回到 %.2f" % base_boost)
	var probe_brazier := _selftest_place("brazier")
	if probe_brazier == Vector2i(-1, -1):
		oks.append("火盆：找不到空地放火盆，跳过（不影响结论）")
	else:
		var after_aura := world.fx_total("mood_aura")
		var want_aura := float(GameData.build_fx("brazier", "mood_aura", 0))
		if absf(after_aura - (base_aura + want_aura)) > 0.0001:
			fails.append("火盆：放下后 mood_aura 应 %.4f，实际 %.4f（fx 没接上）"
				% [base_aura + want_aura, after_aura])
		else:
			oks.append("火盆：放下后 mood_aura %.4f → %.4f（效果接上了）"
				% [base_aura, after_aura])
		world.remove_building(probe_brazier)
		if absf(world.fx_total("mood_aura") - base_aura) > 0.0001:
			fails.append("火盆：拆掉后 mood_aura 没回到 %.4f" % base_aura)
		else:
			oks.append("火盆：拆掉后 mood_aura 回到 %.4f" % base_aura)
	Game.res["food"] = keep_food3


# ---------- 世界层叠加绘制 ----------
#
# 为什么单独开一个 overlay 节点，而不是继续写在 main._draw() 里：
#
# Node2D 的绘制顺序是「父节点自己 → 子节点」。main 是 world 的**父**节点，
# 所以 main._draw() 里画的任何东西都会先画，然后被 world 那张「整张地图合成
# 成一个大矩形」的烘焙地面完全盖住。再加上 main 从不调用 queue_redraw()，
# 于是框选时看不到边界、设好工作区后也看不到高亮 —— 两个现象同一个根因。
#
# 现在改由 _overlay 子节点绘制（z_index 120，在地面之上、world._hl 的 200 之下），
# 并且每帧 queue_redraw，动画才动得起来。

## 框选矩形 / 工作区在屏幕上的四个角标，画成「瞄准框」而不是死板的细边，
## 这样即使底下是花花绿绿的草地也能一眼看清边界在哪。
func _draw_corner_brackets(r: Rect2, col: Color, ln: float = 10.0, w: float = 2.0) -> void:
	var tl := r.position
	var tr := Vector2(r.end.x, r.position.y)
	var bl := Vector2(r.position.x, r.end.y)
	var br := r.end
	# 左上
	_overlay.draw_line(tl, tl + Vector2(ln, 0), col, w)
	_overlay.draw_line(tl, tl + Vector2(0, ln), col, w)
	# 右上
	_overlay.draw_line(tr, tr - Vector2(ln, 0), col, w)
	_overlay.draw_line(tr, tr + Vector2(0, ln), col, w)
	# 左下
	_overlay.draw_line(bl, bl + Vector2(ln, 0), col, w)
	_overlay.draw_line(bl, bl - Vector2(0, ln), col, w)
	# 右下
	_overlay.draw_line(br, br - Vector2(ln, 0), col, w)
	_overlay.draw_line(br, br - Vector2(0, ln), col, w)


## 把世界坐标的矩形对齐到格子网格（框选吸附，看着整齐）
func _snap_rect_to_cells(r: Rect2) -> Rect2:
	var c0 := world.cell_from_pos(r.position)
	var c1 := world.cell_from_pos(r.end)
	var x0 := mini(c0.x, c1.x)
	var y0 := mini(c0.y, c1.y)
	var x1 := maxi(c0.x, c1.x)
	var y1 := maxi(c0.y, c1.y)
	return Rect2(Vector2(x0, y0) * TILE, Vector2(x1 - x0 + 1, y1 - y0 + 1) * TILE)


## 在矩形上贴一个小标签（比如「6×4 格」），标签自动翻到不会出屏的一侧。
func _draw_rect_label(r: Rect2, s: String, col: Color, above: bool = true) -> void:
	var font := UiFont.bold()
	var fs := 11
	var sz := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pad := Vector2(7, 5)
	var box_size := sz + pad * 2.0
	var p := Vector2(r.position.x, r.position.y - box_size.y - 4.0) if above \
		else Vector2(r.position.x, r.end.y + 4.0)
	# 出屏就往里挤：世界坐标下用相机可视范围判断
	var view := Rect2(cam.position - get_viewport_rect().size * 0.5 / _zoom,
		get_viewport_rect().size / _zoom)
	if p.x + box_size.x > view.end.x - 4.0:
		p.x = view.end.x - 4.0 - box_size.x
	if p.x < view.position.x + 4.0:
		p.x = view.position.x + 4.0
	_overlay.draw_rect(Rect2(p, box_size), Color(0.06, 0.05, 0.04, 0.88), true)
	_overlay.draw_rect(Rect2(p, box_size), col, false, 1.0)
	_overlay.draw_string(font, p + pad + Vector2(0, sz.y * 0.82), s,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


func _draw_overlay() -> void:
	# ---------- 已设立的优先工作区：常驻高亮 ----------
	if has_work_area and work_area.size.x > 0:
		var r := Rect2(Vector2(work_area.position) * TILE, Vector2(work_area.size) * TILE)
		# 呼吸：0.55 ~ 1.0 之间缓慢起伏，让「这是活的、在生效」看得出来
		var pulse := 0.78 + 0.22 * sin(_overlay_t * 2.2)
		var fill := Color(0.95, 0.78, 0.35, 0.055 * pulse)
		_overlay.draw_rect(r, fill, true)
		# 斜纹：只在内部画几条对角线，提示「这片地被圈起来了」又不糊住地面
		var stripe := Color(0.95, 0.78, 0.35, 0.05 * pulse)
		var step := float(TILE * 4)
		var x := r.position.x - r.size.y
		while x < r.end.x:
			var p0 := Vector2(maxf(x, r.position.x), r.position.y + maxf(0.0, r.position.x - x))
			var p1 := Vector2(minf(x + r.size.y, r.end.x), r.position.y
				+ minf(r.size.y, r.end.x - x))
			if p0.x < p1.x:
				_overlay.draw_line(p0, p1, stripe, 3.0)
			x += step
		# 主边框 + 内侧细线，双线在缩放后仍然清楚
		_overlay.draw_rect(r, Color(0.98, 0.82, 0.40, 0.90 * pulse), false, 2.0)
		_overlay.draw_rect(r.grow(-2.0), Color(1.0, 0.92, 0.62, 0.35 * pulse), false, 1.0)
		_draw_corner_brackets(r, Color(1.0, 0.93, 0.66, 0.95), 14.0, 3.0)
		_draw_rect_label(r, "优先工作区 %d×%d" % [work_area.size.x, work_area.size.y],
			Color(0.98, 0.84, 0.45, 0.95), true)

	# ---------- 拖拽中的框选：实时边界提示 ----------
	# 只有真的拖动了才画。_box_active 在按下时就为 true（为了区分点击/框选），
	# 不判断 _press_moved 的话每次点击都会闪一个 0 尺寸的框。
	if _box_active and _press_moved:
		var br := Rect2(_box_start, Vector2.ZERO).expand(_box_end).abs()
		var inv := get_canvas_transform().affine_inverse()
		var wr := Rect2(inv * br.position, Vector2.ZERO)
		wr = wr.expand(inv * br.end)
		# 吸附到格子上：玩家框的其实是格子，不是像素
		if world and terrain:
			wr = _snap_rect_to_cells(wr)
		var col := Color(0.98, 0.86, 0.48, 0.95)
		_overlay.draw_rect(wr, Color(0.98, 0.84, 0.45, 0.14), true)
		_overlay.draw_rect(wr, col, false, 2.0)
		# 格线：每 TILE 一条浅线，让「框了几格」肉眼可数
		var gcol := Color(1.0, 0.92, 0.70, 0.16)
		var gx := wr.position.x
		while gx < wr.end.x - 1.0:
			_overlay.draw_line(Vector2(gx, wr.position.y), Vector2(gx, wr.end.y), gcol, 1.0)
			gx += float(TILE)
		var gy := wr.position.y
		while gy < wr.end.y - 1.0:
			_overlay.draw_line(Vector2(wr.position.x, gy), Vector2(wr.end.x, gy), gcol, 1.0)
			gy += float(TILE)
		_draw_corner_brackets(wr, Color(1.0, 0.96, 0.74, 1.0), 12.0, 2.0)
		var cw := int(round(wr.size.x / float(TILE)))
		var ch := int(round(wr.size.y / float(TILE)))
		_draw_rect_label(wr, "%d×%d 格" % [cw, ch], col, true)


## 让 overlay 每帧重画（呼吸动画 + 框选实时跟随都需要）。
## 只在「有东西要画」时才重画，避免平时无谓的每帧重建 draw 命令。
func _tick_overlay(delta: float) -> void:
	if _overlay == null:
		return
	var busy := has_work_area or (_box_active and _press_moved)
	if not busy:
		# 从「有」变「没有」的那一帧必须再画一次，否则会留下残影
		if _overlay_was_busy:
			_overlay_was_busy = false
			_overlay.queue_redraw()
		return
	_overlay_was_busy = true
	_overlay_t += delta
	_overlay.queue_redraw()
