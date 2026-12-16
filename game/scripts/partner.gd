class_name Partner
extends Node2D

## 一只精灵：需求 → 选活 → 干活 的循环，外加玩家手动指令。
##
## 数据全部来自 Species（CSV 驱动），所以加新精灵不用改这个类。

const TILE := 16
const BASE_SPEED := 44.0
const LEASH := 26           # 离家超过这个距离就慢慢往回走
const LEASH_HARD := 40      # 硬上限，防止跑到地图角落不回来
const WORK_RADIUS := 14     # 以**当前位置**为圆心找活的半径
const ROAM_RADIUS := 22     # 一次探索最远走多远

enum State { IDLE, WALK, WORK, EAT, SLEEP }

var key := "0001"            # Species key
var nickname := "妙蛙种子"
var level := 5
var stars := 2
var element := "木"

var hunger := 0.82
var energy := 0.86
var mood := 0.76

var skills := {"harvest": 4, "build": 2, "farm": 3}
var priorities := {"harvest": 1, "build": 2, "farm": 2}

var cell := Terrain.CAMP + Vector2i(-1, 0)
var home := Terrain.CAMP
var state: int = State.IDLE
var facing := 0
var job: Dictionary = {}
var selected := false

var grid: PathGrid
var world: GameWorld
var terrain: Terrain
var rng := RandomNumberGenerator.new()

var _speed := BASE_SPEED
var _draw_h := 20.0
var _path: Array[Vector2i] = []
var _path_i := 0
var _anim_t := 0.0
var _timer := 0.0
var _sprite: Sprite2D
var _shadow: Sprite2D
var _bubble: Node2D
var _bubble_t := 0.0
var _bubble_txt := ""
var _wander_t := 0.0
var _last_tex: Texture2D = null
var _last_key := ""
var _bad_targets: Dictionary = {}
var _bad_t := 0.0
var _job_cd: Dictionary = {}
var _cook_cd := 0.0
var _manual := false         # 当前任务是玩家下的指令，不参与自动挑活
var _walk_watch_cell := Vector2i(-999, -999)  # 看门狗：上一次记到的格子
var _walk_stuck_t := 0.0                       # 看门狗：连续多久没换格
var _work_anim := "Idle"
var _explore_cd := 0.0
var _need_t := 0.0            # 需求判定节流计时（见 _check_needs）

## 存档里读到但不认识的字段，保存时原样写回（见 SaveGame.keep_unknown）
var _unknown: Dictionary = {}


func setup(g: PathGrid, w: GameWorld, t: Terrain, species_key: String = "0001") -> void:
	grid = g
	world = w
	terrain = t
	rng.seed = hash(species_key)
	key = species_key
	add_to_group("partners")
	_apply_species()
	_make_visual()
	position = center_of(cell)


func _apply_species() -> void:
	var d := Species.info(key)
	if d.is_empty():
		return
	nickname = String(d.get("name", key))
	element = String(d.get("element", "木"))
	stars = int(d.get("stars", 1))
	_speed = BASE_SPEED * Species.speed_mult(int(d.get("spe", 45)))
	_draw_h = Species.draw_height(float(d.get("size", 1.0)), float(d.get("size_mult", 1.0)))


func species() -> Dictionary:
	return Species.info(key)


func _make_visual() -> void:
	_shadow = Sprite2D.new()
	_shadow.texture = _shadow_tex()
	_shadow.z_index = -1
	_shadow.z_as_relative = true
	add_child(_shadow)

	_sprite = Sprite2D.new()
	_sprite.centered = true
	# 高分辨率贴图要缩到显示尺寸，必须线性过滤 + mipmap，否则缩小后会有
	# 锯齿和摩尔纹（最近邻缩图 = 随机丢像素）。这只精灵的过滤只影响它自己，
	# 地图瓦片仍然是项目默认的最近邻。
	if SpriteSet.needs_linear(key):
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	else:
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_sprite)

	# 气泡单独一层：父节点 _draw() 的内容会被子节点盖住，
	# 所以气泡要作为高 z_index 的子节点来画。
	_bubble = Node2D.new()
	_bubble.z_index = 20
	_bubble.z_as_relative = true
	add_child(_bubble)
	_bubble.draw.connect(_draw_bubble)

	y_sort_enabled = true


func _draw_bubble() -> void:
	if _bubble_t <= 0.0 or _bubble_txt == "":
		return
	var font := UiFont.reg()
	var fs := 11
	var sz2 := font.get_string_size(_bubble_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pad := Vector2(5, 3)
	var box := Rect2(Vector2(-sz2.x * 0.5 - pad.x, -_draw_h - 12 - sz2.y - pad.y),
		Vector2(sz2.x + pad.x * 2, sz2.y + pad.y * 2))
	var a := clampf(_bubble_t, 0.0, 1.0)
	_bubble.draw_rect(box, Color(0.09, 0.08, 0.07, 0.92 * a), true)
	_bubble.draw_rect(box, Color(0.72, 0.62, 0.42, 0.9 * a), false, 1.0)
	_bubble.draw_string(font, Vector2(box.position.x + pad.x, box.position.y + sz2.y + pad.y * 0.5),
		_bubble_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.93, 0.89, 0.80, a))


func _shadow_tex() -> ImageTexture:
	var w := clampi(int(_draw_h * 0.62), 12, 40)
	var h := clampi(int(w * 0.42), 6, 16)
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var dx := (float(x) - float(w - 1) * 0.5) / (float(w) * 0.5)
			var dy := (float(y) - float(h - 1) * 0.5) / (float(h) * 0.5)
			var d := dx * dx + dy * dy
			var a := clampf(1.0 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(0.05, 0.10, 0.05, a * 0.30))
	return ImageTexture.create_from_image(img)


func center_of(c: Vector2i) -> Vector2:
	return Vector2(c.x * TILE + TILE * 0.5, c.y * TILE + TILE * 0.5)


func say(t: String) -> void:
	_bubble_txt = t
	_bubble_t = 2.8
	_bubble.queue_redraw()


func status_text() -> String:
	if _manual:
		return "执行指令"
	match state:
		State.WALK:
			match String(job.get("type", "")):
				"harvest": return "去采集"
				"build": return "去建造"
				"farm": return "去照料"
				"cook": return "去做饭"
				"rest": return "去歇会"
				"home": return "回营地"
				"goto": return "前往"
				"sleep": return "去睡觉"
				_: return "移动中"
		State.WORK:
			match String(job.get("type", "")):
				"harvest": return "采集中"
				"build": return "建造中"
				"farm": return "照料中"
				"cook": return "做饭中"
				"rest": return "休息中"
				_: return "工作中"
		State.EAT: return "进食中"
		State.SLEEP: return "睡觉中"
		_: return "空闲"


# ---------- 玩家指令 ----------

## 让精灵走到某格；若目标格被占，就走到旁边。
func command_goto(dest: Vector2i) -> bool:
	var stand := _stand_near(dest)
	if stand.x < 0:
		say("过不去")
		return false
	_manual = true
	job = {"type": "goto", "stand": stand}
	_start_walk(stand)
	if job.is_empty():
		_manual = false
		say("过不去")
		return false
	return true


## 让精灵去采集某个格子的东西（树/石头/灌木）。
func command_harvest(target: Vector2i) -> bool:
	var stand := _stand_near(target)
	if stand.x < 0:
		say("够不着")
		return false
	_manual = true
	job = {"type": "harvest", "stand": stand, "target": target}
	_start_walk(stand)
	if job.is_empty():
		_manual = false
		say("够不着")
		return false
	return true


## 让精灵去照料/收获某块田。
func command_farm(target: Vector2i) -> bool:
	var stand := _stand_near(target)
	if stand.x < 0:
		say("够不着")
		return false
	_manual = true
	job = {"type": "farm", "stand": stand, "target": target}
	_start_walk(stand)
	if job.is_empty():
		_manual = false
		say("够不着")
		return false
	return true


## 让精灵去建造某处未完成的建筑。
func command_build(target: Vector2i) -> bool:
	var stand := _stand_near(target)
	if stand.x < 0:
		say("够不着")
		return false
	_manual = true
	job = {"type": "build", "stand": stand, "target": target}
	_start_walk(stand)
	if job.is_empty():
		_manual = false
		say("够不着")
		return false
	return true


## 让精灵去「用」一座已完工的功能建筑。
##
## 为什么要这个入口（用户 m01581 第 5 条）：建筑有功能，但玩家点它时
## 原来只会弹一句「完好」，等于功能藏起来了。现在点建筑直接派最近的伙伴
## 去执行对应功能，规则仍然全部来自 GameData.BUILD_DEFS 的 fx。
##
## 返回 true 表示接单了（会显示 toast 由调用方决定）。
func command_use(bid: String, cell: Vector2i) -> bool:
	match bid:
		"bed":
			# 睡到这张床（专用床只有主人能睡）
			var b: Dictionary = world.buildings.get(cell, {})
			var ow := String(b.get("owner", ""))
			if ow != "" and int(b.get("owner_id", 0)) != get_instance_id():
				say("这是%s的床" % ow)
				return false
			_manual = true
			job = {"type": "sleep"}
			_start_walk(cell)
			if state != State.WALK:
				state = State.SLEEP
				job = {}
			return true
		"table":
			if not GameData.can_cook(int(Game.res.get("berry", 0)),
					int(Game.res.get("food", 0))):
				if int(Game.res.get("food", 0)) >= GameData.COOK_FOOD_CAP:
					say("食物堆满了")
				else:
					say("树果不够（要 %d 个）" % GameData.COOK_BERRY_COST)
				return false
			if _cook_cd > 0.0:
				say("刚做过，等等")
				return false
			var stand := _stand_near(cell)
			if stand.x < 0:
				say("够不着")
				return false
			_manual = true
			job = {"type": "cook", "stand": stand, "target": cell}
			_start_walk(stand)
			if job.is_empty():
				_manual = false
				return false
			return true
		"chair":
			var st := _stand_near(cell)
			if st.x < 0:
				say("够不着")
				return false
			_manual = true
			job = {"type": "rest", "stand": st, "target": cell}
			_start_walk(st)
			if job.is_empty():
				_manual = false
				return false
			return true
		"farm":
			return command_farm(cell)
		"incubator":
			# 把仓库里的蛋放进孵化器（实际由 main._tick_incubator 自动找空位，
			# 这里只负责把人叫过去看着，让玩家有「我操作了」的反馈）
			if int(Game.res.get("egg", 0)) <= 0:
				say("没有精灵蛋")
				return false
			return command_goto(cell)
		"breeder":
			return command_goto(cell)
		"chest":
			return command_goto(cell)
		_:
			return command_goto(cell)


func cancel_command() -> void:
	_manual = false
	job = {}
	_path.clear()
	_path_i = 0
	state = State.IDLE


## ---------- 玩家直接干预：喂食 / 强制休息 ----------
#
# 这两个是「需求 7」的正面解法：与其指望 AI 自己发现没吃的，
# 不如让玩家一键解决。两个函数都**不消耗时间、立刻生效**，
# 所以放在详情卡按钮上点一下就有效果，不用等伙伴走过来。

## 喂食：优先用「食物」（回得多），没有就用「树果」（回得少）。
## 返回是否真的喂到了；喂不到时给一句提示，不静默失败。
func command_feed() -> bool:
	var f := int(Game.res.get("food", 0))
	if f >= 1:
		Game.res_add("food", -1, "喂食", "伙伴")
		hunger = minf(1.0, hunger + 0.55)
		mood = minf(1.0, mood + 0.06)
		# 吃到东西就把「饿到去睡」的状态解开，立刻回到可工作状态
		if state == State.SLEEP:
			state = State.IDLE
			job = {}
		say("好吃！")
		return true
	var b := int(Game.res.get("berry", 0))
	if b >= 3:
		Game.res_add("berry", -3, "喂食", "伙伴")
		hunger = minf(1.0, hunger + 0.38)
		mood = minf(1.0, mood + 0.03)
		if state == State.SLEEP:
			state = State.IDLE
			job = {}
		say("先垫一下")
		return true
	say("没吃的了…")
	return false


## 强制休息：不管有没有床、不管现在在干什么，立刻进入睡眠。
## 回复速度取「床」的 fx（没有床也按床算，相当于玩家按着它躺下休息）。
func command_force_rest() -> bool:
	_manual = true
	job = {}
	_path.clear()
	_path_i = 0
	state = State.SLEEP
	_timer = 0.0
	say("歇会…")
	return true


# ---------- 主循环 ----------

func tick(delta: float, speed: float) -> void:
	var dt := delta * speed
	if _bubble_t > 0.0:
		_bubble_t -= delta
		_bubble.queue_redraw()
	if _bad_t > 0.0:
		_bad_t -= delta
		if _bad_t <= 0.0:
			_bad_targets.clear()
	for k in _job_cd.keys():
		var v := float(_job_cd[k]) - dt
		if v <= 0.0:
			_job_cd.erase(k)
		else:
			_job_cd[k] = v
	if _cook_cd > 0.0:
		_cook_cd = maxf(0.0, _cook_cd - dt)

	hunger = maxf(0.0, hunger - dt * GameData.HUNGER_DRAIN)
	energy = maxf(0.0, energy - dt * GameData.ENERGY_DRAIN)
	if hunger < 0.25:
		mood = maxf(0.0, mood - dt * 0.005)
	elif hunger > 0.62 and energy > 0.45:
		mood = minf(1.0, mood + dt * 0.0015)

	# 火盆的 mood_aura：每座 +0.006/秒，多座叠加。
	# **为什么这里要读 world 而不是走 Game**：mood 是伙伴自己的字段，
	# 而 `fx_total` 是 World 的查询（只统计已完工）。world 在 partner 里
	# 已经是一个非空引用（寻路/建筑交互都在用），没有新增依赖方向。
	# 加个上限 0.02 是为了不让「摆满火盆」变成「心情永远满」——
	# 火盆应该是「补救手段」，不是「免维护」。
	if world != null:
		var aura := minf(0.02, world.fx_total("mood_aura"))
		if aura > 0.0:
			mood = minf(1.0, mood + dt * aura)

	# 营地欠维护费：心情缓慢下滑，但**有下限**。
	# 没有下限的话 0.76/0.005 = 152 游戏秒就归零并锁死（心情 0 时伙伴不肯干活，
	# 玩家又没钱，直接死局）。0.30 是「明显不高兴，但还愿意干活」的位置。
	if Game.debt > 0:
		mood = maxf(GameData.DEBT_MOOD_FLOOR, mood - dt * GameData.DEBT_MOOD_DRAIN)

	# ---------- 需求判定（饥饿 / 困倦） ----------
	# BUG 修复：原来这里是 if/elif 两条独立判断，导致
	#   hunger < 0.14 且**没有食物**时，`_go_eat()` 会立刻 return（不设 state），
	#   但 `elif energy < 0.08` 因为走的是 if 分支**永远轮不到**，
	#   于是伙伴既不去吃也不去睡，站着把精力和心情一起耗到 0，彻底卡死。
	#
	# 现在的规则（顺序即优先级，且每条都保证「要么改变了 state，要么放弃这一条」）：
	#   1. 饿了 + 有吃的         → 去吃
	#   2. 饿了 + 没吃的 + 能做饭 → 去做饭（把树果变食物）
	#   3. 饿了 + 没吃的也做不了 → 去睡（睡觉不消耗食物，还能回心情），
	#                              并明确说一句「没吃的了」，不再死循环
	#   4. 困了                  → 去睡
	# 判定节流到 0.5 秒一次：每帧判会疯狂切换目标，看着像抽风。
	_need_t -= dt
	if _need_t <= 0.0:
		_need_t = 0.5
		_check_needs()

	match state:
		State.WALK: _do_walk(dt)
		State.WORK: _do_work(dt)
		State.EAT: _do_eat(dt)
		State.SLEEP: _do_sleep(dt)
		_: _do_idle(dt)

	_update_anim(delta)


## 需求判定：饿 / 困。**只在空闲或走路时打断**，正在吃/正在睡时不重复触发，
## 否则会在「吃到一半 → 又判定饿 → 重新开始吃」之间反复重置计时器。
func _check_needs() -> void:
	if state == State.EAT or state == State.SLEEP:
		return
	# 玩家手动指令（前往/采集/建造）也只在真饿真困时才打断
	if hunger < 0.14:
		if _has_food():
			_manual = false
			_go_eat()
			return
		# 没吃的：先看能不能自己做（有树果 + 有木桌）
		if _can_cook_now():
			_manual = false
			_go_cook()
			return
		# 连做都做不了：去睡觉。睡觉回心情、不消耗食物，
		# 醒来后玩家喂食/采集树果就能接上，不会卡死。
		if _bubble_t <= 0.0:
			say("没吃的了…先睡会")
		_manual = false
		_go_sleep()
		return
	if energy < 0.08:
		_manual = false
		_go_sleep()


## 现在有没有能立刻吃的东西
func _has_food() -> bool:
	return int(Game.res.get("food", 0)) >= 1 or int(Game.res.get("berry", 0)) >= 1


## 现在能不能做一顿饭（树果够 + 有已完工的木桌 + 没在冷却）
func _can_cook_now() -> bool:
	if _cook_cd > 0.0:
		return false
	if not GameData.can_cook(int(Game.res.get("berry", 0)),
			int(Game.res.get("food", 0))):
		return false
	return _find_done("table").x >= 0


## 去做饭（独立于自动挑活的入口，饿的时候可以直接插队）
func _go_cook() -> void:
	var tb := _find_done("table")
	if tb.x < 0:
		return
	var stand := _stand_near(tb)
	if stand.x < 0:
		return
	job = {"type": "cook", "stand": stand, "target": tb}
	_start_walk(stand)
	if job.is_empty():
		return
	say("先去弄点吃的")


func _do_idle(dt: float) -> void:
	_timer -= dt
	if _timer > 0.0:
		return
	_timer = 0.9
	if _try_cook():
		return
	# 先挑活：距离按**当前位置**算，所以在外面晃的时候也能顺手干活
	if _pick_job():
		return
	# 活干完了再看离家多远，太远才往回走
	# 例外：如果设了工作区，就在工作区附近「安营」，不再往出生点跑 ——
	# 否则玩家把工作区设在地图另一头，伙伴采完一趟就往回走，永远走不到。
	if Game.has_work_area:
		if _work_area_dist() > WORK_RADIUS:
			_go_work_area()
			return
	elif _home_dist() > LEASH_HARD:
		_go_home()
		return
	elif _home_dist() > LEASH:
		_go_home()
		return
	if _explore(dt):
		return
	_wander(dt)


func _home_dist() -> int:
	return absi(cell.x - home.x) + absi(cell.y - home.y)


## 到工作区最近边的曼哈顿距离（在工作区里则为 0）
func _work_area_dist() -> int:
	if not Game.has_work_area:
		return 0
	var wa: Rect2i = Game.work_area
	var dx := 0
	if cell.x < wa.position.x:
		dx = wa.position.x - cell.x
	elif cell.x >= wa.position.x + wa.size.x:
		dx = cell.x - (wa.position.x + wa.size.x - 1)
	var dy := 0
	if cell.y < wa.position.y:
		dy = wa.position.y - cell.y
	elif cell.y >= wa.position.y + wa.size.y:
		dy = cell.y - (wa.position.y + wa.size.y - 1)
	return dx + dy


## 走向工作区中心（找不到路就退回往家走）
func _go_work_area() -> void:
	var wa: Rect2i = Game.work_area
	var c := wa.position + wa.size / 2
	if not terrain.is_walkable(c.x, c.y):
		c = wa.position
	# 在工作区里找一个能站的格子
	var found := false
	for dy in wa.size.y:
		for dx in wa.size.x:
			var cc := wa.position + Vector2i(dx, dy)
			if terrain.is_walkable(cc.x, cc.y) and not grid.is_blocked(cc.x, cc.y):
				c = cc
				found = true
				break
		if found:
			break
	if not found:
		_go_home()
		return
	job = {"type": "goto"}
	_start_walk(c)
	if job.is_empty():
		_go_home()


## 主动探索：闲下来时挑一个离家有距离、能走到的格子过去看看。
##
## 为什么要有这个：原来精灵只在家门口 5 格内晃、只捡 13 格内的活，
## 结果地图上一大片资源永远没人采，全挤在出生点附近。
func _explore(dt: float) -> bool:
	_explore_cd -= dt
	if _explore_cd > 0.0:
		return false
	_explore_cd = rng.randf_range(6.0, 14.0)
	for attempt in 12:
		var ang := rng.randf() * TAU
		var r := rng.randf_range(10.0, float(ROAM_RADIUS))
		var tgt := home + Vector2i(int(round(cos(ang) * r)), int(round(sin(ang) * r)))
		if not terrain.in_bounds(tgt.x, tgt.y):
			continue
		if grid.is_blocked(tgt.x, tgt.y):
			continue
		if grid.find_path(cell, tgt).is_empty():
			continue
		job = {"type": "goto", "stand": tgt}
		_start_walk(tgt)
		if not job.is_empty():
			return true
	return false


func _try_cook() -> bool:
	if _cook_cd > 0.0:
		return false
	if not GameData.can_cook(int(Game.res.get("berry", 0)),
			int(Game.res.get("food", 0))):
		return false
	var table := _find_done("table")
	if table.x < 0:
		return false
	var stand := _stand_near(table)
	if stand.x < 0 or _bad_targets.has(stand):
		return false
	job = {"type": "cook", "stand": stand, "target": table}
	_start_walk(stand)
	return not job.is_empty()


func _find_done(id: String) -> Vector2i:
	for c in world.buildings.keys():
		var b: Dictionary = world.buildings[c]
		if b["id"] == id and b["cell"] == c and bool(b.get("done", false)):
			return c
	return Vector2i(-1, -1)


func _go_home() -> void:
	if state == State.WALK and not job.is_empty() and String(job.get("type", "")) == "home":
		return
	job = {"type": "home"}
	_start_walk(home)
	if state != State.WALK:
		job = {}
		state = State.IDLE


func _wander(dt: float) -> void:
	_wander_t -= dt
	if _wander_t > 0.0:
		return
	_wander_t = rng.randf_range(2.0, 5.0)
	var dirs := [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0)]
	for attempt in 6:
		var d: Vector2i = dirs[rng.randi() % dirs.size()]
		var n: Vector2i = cell + d
		if absi(n.x - cell.x) + absi(n.y - cell.y) > 6:
			continue
		if not grid.is_blocked(n.x, n.y):
			_start_walk(n)
			return


func _pick_job() -> bool:
	var best := {}
	var best_score := 1e9
	# 候选集来自 GameData.WORK_IDS —— 加一种工作只改数据表，这里不用动。
	for wid in GameData.WORK_IDS:
		var p := int(priorities.get(wid, GameData.work_default_prio(wid)))
		if p == 0:
			continue
		# 冷却期内**直接跳过**这一类工作。
		# 原来冷却只是给评分加个惩罚（+7/秒），优先级一高就压过去了，
		# 结果精灵还是能连轴砍树 —— 实测 30 秒砍了 29 棵。改成硬门槛。
		if float(_job_cd.get(wid, 0.0)) > 0.0:
			continue
		var j := _find_job(wid)
		if j.is_empty():
			continue
		var dist := absi(int(j["stand"].x) - cell.x) + absi(int(j["stand"].y) - cell.y)
		var score := float(p) * 10.0 + float(dist) + float(_job_cd.get(wid, 0.0)) * 7.0
		if score < best_score:
			best_score = score
			best = j
	if best.is_empty():
		return false
	job = best
	_start_walk(best["stand"])
	if job.is_empty():
		return false
	return true


func _find_job(wid: String) -> Dictionary:
	match wid:
		"cook":
			# 做饭：需要有已完工的木桌、原料够、食物还没堆满。
			# 注意这里**不再走 _try_cook 的全局门槛**，否则优先级开了也轮不到。
			if _cook_cd > 0.0:
				return {}
			if not GameData.can_cook(int(Game.res.get("berry", 0)),
					int(Game.res.get("food", 0))):
				return {}
			var tb := _find_done("table")
			if tb.x < 0:
				return {}
			var st := _stand_near(tb)
			if st.x < 0 or _bad_targets.has(st):
				return {}
			return {"type": "cook", "stand": st, "target": tb}
		"rest":
			# 休息：只有精力偏低（< 55%）才主动去坐，否则会一直坐着不干活。
			if energy >= 0.55:
				return {}
			var cb := _find_done("chair")
			if cb.x < 0:
				return {}
			var st2 := _stand_near(cb)
			if st2.x < 0 or _bad_targets.has(st2):
				return {}
			return {"type": "rest", "stand": st2, "target": cb}
		"breed":
			# 繁殖：营地里有繁殖基地，且自己和另一位「同星级同属性」的伙伴
			# 精力都够，才主动去基地。产蛋由 main._tick_breeder 统一结算。
			if energy < 0.5:
				return {}
			var bases: Array = world.buildings_of("breeder")
			if bases.is_empty():
				return {}
			if not _has_breed_mate():
				return {}
			var bb: Dictionary = bases[0]
			var st3 := _stand_near(bb["cell"])
			if st3.x < 0 or _bad_targets.has(st3):
				return {}
			return {"type": "breed", "stand": st3, "target": bb["cell"]}
		"harvest":
			# 采集：全图扫描离家 WORK_RADIUS 内的可采集装饰。
			# **优先工作区**（需求 3）：设了工作区之后，工作区内的目标距离按
			# 实际距离的一半算，于是「近的工作区」会稳定压过「远的普通资源」，
			# 但不会完全屏蔽普通资源（工作区采空了还能正常干活，不会站着发呆）。
			var best := {}
			var bd := 1e9
			for y in Terrain.H:
				for x in Terrain.W:
					var d := terrain.decor[terrain.idx(x, y)]
					if not (d in GameData.HARVESTABLE):
						continue
					var c := Vector2i(x, y)
					if world.buildings.has(c):
						continue
					if absi(x - cell.x) + absi(y - cell.y) > WORK_RADIUS:
						continue
					var stand := _stand_near(c)
					if stand.x < 0:
						continue
					if _bad_targets.has(stand):
						continue
					var dist := float(absi(x - cell.x) + absi(y - cell.y))
					if Game.in_work_area(c):
						dist *= 0.5
					if dist < bd:
						bd = dist
						best = {"type": wid, "stand": stand, "target": c, "kind": d}
			return best
		"build":
			var bb := {}
			var bdist := 1e9
			for c in world.buildings.keys():
				var b: Dictionary = world.buildings[c]
				if b["cell"] != c or b["done"]:
					continue
				var stand := _stand_near(c)
				if stand.x < 0:
					continue
				if _bad_targets.has(stand):
					continue
				var dist := absi(c.x - cell.x) + absi(c.y - cell.y)
				if dist < bdist:
					bdist = dist
					bb = {"type": wid, "stand": stand, "target": c}
			return bb
		"farm":
			var fb := {}
			var fdist := 1e9
			for c in world.buildings.keys():
				var b: Dictionary = world.buildings[c]
				if b["id"] != "farm" or b["cell"] != c:
					continue
				if not bool(b.get("done", false)):
					continue
				# 只挑「真的需要照料」的田：熟了要收，或者还没浇过水。
				# 否则精灵会站在田边反复浇水/说"已经浇过水了"。
				var g := float(b.get("growth", 0.0))
				var ripe := g >= 0.999
				var needs_water := not bool(b.get("watered", false))
				if not ripe and not needs_water:
					continue
				var stand := _stand_near(c)
				if stand.x < 0:
					continue
				if _bad_targets.has(stand):
					continue
				var dist := absi(c.x - cell.x) + absi(c.y - cell.y)
				if dist < fdist:
					fdist = dist
					fb = {"type": wid, "stand": stand, "target": c}
			return fb
	return {}


func _stand_near(c: Vector2i) -> Vector2i:
	if not grid.is_blocked(c.x, c.y) and not _cell_taken(c):
		return c
	var dirs := [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0),
		Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]
	for d in dirs:
		var n: Vector2i = c + d
		if not grid.is_blocked(n.x, n.y) and not _cell_taken(n):
			return n
	# 全被占了就退一步：只要不挡路就行（总比站着不动好）
	if not grid.is_blocked(c.x, c.y):
		return c
	for d in dirs:
		var n2: Vector2i = c + d
		if not grid.is_blocked(n2.x, n2.y):
			return n2
	return Vector2i(-1, -1)


## 这一格是否已经有别的精灵站着、或者正走过去。
## 两只叠在同一格时，小的会被大的完全挡住，所以挑站位要避开。
func _cell_taken(c: Vector2i) -> bool:
	for other in get_tree().get_nodes_in_group("partners"):
		if other == self or not (other is Partner):
			continue
		if other.cell == c:
			return true
		# 正在走过去的目标格也算被占（否则两只同时冲向同一格会叠在一起）
		if other.state == State.WALK:
			var stand = other.job.get("stand", null)
			if stand is Vector2i and stand == c:
				return true
	return false


## 如果自己站的格子被建筑占了，就挪到最近的空地。
## 开局营地是在精灵出生之后才建的，所以必须调用一次。
func relocate_if_blocked() -> void:
	if not grid.is_blocked(cell.x, cell.y):
		return
	var stand := _stand_near(cell)
	if stand.x >= 0:
		cell = stand
		position = center_of(stand)


func _start_walk(dest: Vector2i) -> void:
	_path = grid.find_path(cell, dest)
	_path_i = 0
	_walk_stuck_t = 0.0
	_walk_watch_cell = cell
	if _path.is_empty():
		if cell == dest:
			state = State.WORK
			_timer = _work_seconds(String(job.get("type", "")))
		else:
			_bad_targets[dest] = true
			_bad_t = 20.0
			job = {}
			state = State.IDLE
		return
	state = State.WALK


func _do_walk(dt: float) -> void:
	if _path_i >= _path.size():
		_arrive()
		return
	var tgt := center_of(_path[_path_i])
	var to := tgt - position
	var step := _speed * dt

	# 关键：**到达判定必须考虑这一帧能走多远**。
	# 原来固定用 `to.length() < 1.8`，一旦 step 大于剩余距离（3 倍速 + 低帧率时
	# step 能到 6~7px），精灵会一步跨过目标格中心，下一帧又往回走，永远在
	# 1.8px 圈外来回震荡 —— 表现就是「卡死不动」。改成「这步能踩到就踩上去」。
	if to.length() <= maxf(1.8, step):
		position = tgt
		cell = _path[_path_i]
		_path_i += 1
		if _path_i >= _path.size():
			_arrive()
		return

	var dir := to.normalized()
	facing = SpriteSet.dir_from_vec(dir)
	position += dir * step

	# 看门狗：正常走路每帧都会换格，连续几秒没换格说明被挡住了。
	# 与其让它原地磨，不如重新算一次路；再不行就放弃当前任务。
	if cell != _walk_watch_cell:
		_walk_watch_cell = cell
		_walk_stuck_t = 0.0
	else:
		_walk_stuck_t += dt
		if _walk_stuck_t > 3.0:
			_walk_stuck_t = 0.0
			_repair_path()


## 走路卡住时的自救：重新寻路，实在不行就放弃任务回空闲。
##
## 为什么会卡：路径是出发时算的，中途可能被新建的建筑挡住、被另一只精灵
## 占住落脚点、或者目标格本身变得不可达。A* 不会自动重算，所以必须有这一步。
func _repair_path() -> void:
	var dest := cell
	if not _path.is_empty() and _path_i < _path.size():
		dest = _path[_path.size() - 1]
	var fresh := grid.find_path(cell, dest)
	if fresh.is_empty():
		# 重算也走不过去：认输，回空闲（下一次空闲 tick 会重新挑活）
		job = {}
		_path.clear()
		_path_i = 0
		state = State.IDLE
		_manual = false
		_bad_targets[dest] = true
		_bad_t = 15.0
		say("过不去…")
		return
	_path = fresh
	_path_i = 0
	state = State.WALK


func _arrive() -> void:
	cell = Vector2i(int(position.x / TILE), int(position.y / TILE))
	_path.clear()
	if job.is_empty():
		state = State.IDLE
		_manual = false
		return
	var jt := String(job.get("type", ""))
	if jt == "goto" or jt == "home":
		job = {}
		state = State.IDLE
		_manual = false
		return
	state = State.WORK
	_timer = _work_seconds(String(job.get("type", "")))


## 每种活要「干多久」才算完成。
##
## 原来所有活都统一 0.3 秒，配合 2.5 秒冷却，一只精灵 3 秒就能砍一棵树、
## 拿 6 根木材 —— 实测 90 秒（3 倍速下约 270 游戏秒）木材从 40 涨到 412，
## 资源完全失去意义。改成按活计不同时长，采集明显变慢，建造/做饭相对快一点。
func _work_seconds(jt: String) -> float:
	match jt:
		"harvest": return 1.6
		"build": return 1.2
		"farm": return 2.0
		"cook": return 1.5
		"rest": return 0.6
		_: return 0.3


func _do_work(dt: float) -> void:
	# 天气影响干活速度：雨天/严寒慢一点，晴天正常。
	# 用乘 dt 的方式，而不是改 _timer 的初值 —— 这样干活中途变天也能立刻生效。
	_timer -= dt * Game.weather_work_mul()
	if _timer > 0.0:
		return
	if job.has("target"):
		var t: Vector2i = job["target"]
		var d := center_of(t) - position
		if d.length() > 0.01:
			facing = SpriteSet.dir_from_vec(d.normalized())

	var jt := String(job.get("type", ""))
	match jt:
		"harvest": _finish_harvest()
		"build": _finish_build()
		"farm": _finish_farm()
		"cook": _finish_cook()
		"rest": _finish_rest()
		"breed": _finish_breed()
		"goto", "home": pass
	if jt in ["harvest", "build", "farm", "cook", "breed"]:
		# 采集冷却单独定，其它活沿用 7.0。
		#
		# 12 秒是实测校准出来的：`--new --sim=90`（3 倍速 = 270 游戏秒，2 伙伴）
		# 采到 35 次 = 93.3 次/只/日，木料 464 木/日 → 繁殖基地 15.5 分钟，
		# 正好落在「10–20 分钟攒一座」的设计目标里。
		# 为什么不是 30 秒：那个值按纯模型算是 29 次/只/日，但实测效率约 95%
		# （营地边就有草丛/树，伙伴几乎不跑远路），30 秒会直接掉到 40 分钟以上。
		# 数值推导见 docs/07-金币经济设计提案.md §5.5。
		_job_cd[jt] = GameData.HARVEST_CD if jt == "harvest" else 7.0
	job = {}
	state = State.IDLE
	_manual = false
	_timer = 1.0


func _finish_harvest() -> void:
	var t: Vector2i = job.get("target", Vector2i.ZERO)
	var idx := terrain.idx(t.x, t.y)
	var kind: int = terrain.decor[idx]
	if kind == 0:
		return
	terrain.decor[idx] = 0
	var y: Dictionary = GameData.HARVEST_YIELD.get(kind, {})
	var gain := 0
	var what := "材料"
	if not y.is_empty():
		var res_id: String = y["res"]
		var base: int = int(y["base"])
		var sk: float = float(y["skill"])
		gain = base + int(float(skills["harvest"]) * sk)
		# 营地欠费 → 产出打折（不是 0，只是慢一点：饿着肚子也还干活）
		gain = maxi(1, int(round(float(gain) * Game.output_mul())))
		what = String(GameData.RES_DEFS.get(res_id, {}).get("name", res_id))
		Game.res_add(res_id, gain, "采集", "%s · %s" % [nickname,
			String(GameData.DECOR_ART.get(kind, {}).get("name", "资源"))])
	skills["harvest"] = mini(20, int(skills["harvest"]) + 1)
	Game.stat_harvested += 1
	Game.log_event("%s 采集%s +%d" % [nickname, what, gain], "harvest")
	world.refresh_decor_after_harvest(t)
	say("+%d %s" % [gain, what])


func _finish_build() -> void:
	var t: Vector2i = job.get("target", Vector2i.ZERO)
	var b: Dictionary = world.buildings.get(t, {})
	if b.is_empty():
		return
	b["work_left"] = float(b.get("work_left", 6.0)) - (2.2 + int(skills["build"]) * 0.45)
	skills["build"] = mini(20, int(skills["build"]) + 1)
	if float(b["work_left"]) <= 0.0:
		b["done"] = true
		Game.stat_built += 1
		Game.log_event("%s 建好了%s" % [nickname, GameData.BUILD_DEFS.get(b["id"], {}).get("name", "建筑")], "build")
		say("建好了！")
	world.refresh_building(t)


func _finish_farm() -> void:
	var t: Vector2i = job.get("target", Vector2i.ZERO)
	var b: Dictionary = world.buildings.get(t, {})
	if b.is_empty():
		return
	skills["farm"] = mini(20, int(skills["farm"]) + 1)
	if float(b.get("growth", 0.0)) >= 0.999:
		b["growth"] = 0.0
		b["watered"] = false
		var n := 3 + int(int(skills["farm"]) * 0.35)
		Game.res_add("berry", n, "收获", nickname)
		Game.log_event("%s 收获了树果 +%d" % [nickname, n], "farm")
		say("收获 +%d" % n)
	else:
		if bool(b.get("watered", false)):
			say("已经浇过水了")
		else:
			b["watered"] = true
			b["growth"] = minf(1.0, float(b.get("growth", 0.0)) + 0.34)
			say("浇水…")
	world.refresh_building(t)


## 伙伴做一次饭 = 给这张桌子**推进一大截进度**，而不是直接产出。
##
## 为什么改成这样：木桌现在像农田一样自己慢慢生产（见 `main._tick_cooking`）。
## 如果伙伴仍然是「来一次就凭空变出 3 份食物」，那桌子自己攒的进度就白攒了 ——
## 两条路径会各算各的，玩家会看到食物涨得忽快忽慢且无法解释。
## 现在只有一个进度条、两个推手，规则统一。
func _finish_cook() -> void:
	_cook_cd = 30.0
	var t: Vector2i = job.get("target", Vector2i(-1, -1))
	var b: Dictionary = world.building_at(t)
	if b.is_empty() or String(b.get("id", "")) != "table":
		return
	if not GameData.can_cook(int(Game.res.get("berry", 0)),
			int(Game.res.get("food", 0))):
		say("没料了…")
		return
	var r := GameData.cook_advance(float(b.get("cook", 0.0)), GameData.COOK_HAND_PUSH)
	var rounds := int(r.get("rounds", 0))
	var made := 0
	for i in rounds:
		if not GameData.can_cook(int(Game.res.get("berry", 0)),
				int(Game.res.get("food", 0))):
			break
		Game.res_add("berry", -GameData.COOK_BERRY_COST, "做饭", nickname)
		Game.res_add("food", GameData.COOK_FOOD_OUT, "做饭", nickname)
		Game.stat_cooked += 1
		made += 1
	b["cook"] = float(r.get("progress", 0.0)) + float(rounds - made)
	world.refresh_building(t)
	if made > 0:
		Game.log_event("%s 做了 %d 份食物" % [nickname, made * GameData.COOK_FOOD_OUT],
			"cook")
		say("开饭！")
	else:
		say("再添把火…")


func _finish_rest() -> void:
	# 木凳：坐一会儿回精力 + 心情。数值全部来自 BUILD_DEFS，不在这里硬编码。
	var er := float(GameData.build_fx("chair", "rest_energy", 0.008))
	var mr := float(GameData.build_fx("chair", "rest_mood", 0.002))
	energy = minf(1.0, energy + er * 12.0)
	mood = minf(1.0, mood + mr * 12.0)
	say("歇一会…")


## 繁殖：伙伴走到基地旁边，把「我在基地」这件事挂到 job 上就结束。
## 真正的产蛋是 main._tick_breeder 统一结算的（它才看得到全局所有伙伴），
## 这里只负责「把身体送过去」，并给一点心情奖励。
func _finish_breed() -> void:
	var t: Vector2i = job.get("target", Vector2i.ZERO)
	var b: Dictionary = world.buildings.get(t, {})
	if b.is_empty():
		return
	b["breed_visitor"] = String(key)
	b["breed_visitor_at"] = float(Game.day * 1440 + Game.hour * 60 + Game.minute)
	mood = minf(1.0, mood + 0.05)
	energy = maxf(0.0, energy - 0.05)
	say("来配对…")


## 有没有「同星级 + 同属性」的另一只伙伴（且不是自己）。
## 繁殖的合法性判定在 Breeding.can_breed，这里只做一次快速筛选。
func _has_breed_mate() -> bool:
	for other in get_tree().get_nodes_in_group("partners"):
		if other == self or not (other is Partner):
			continue
		if int(other.stars) != stars or String(other.element) != element:
			continue
		if float(other.energy) < 0.5:
			continue
		return true
	return false


func _go_eat() -> void:
	if int(Game.res.get("food", 0)) < 1 and int(Game.res.get("berry", 0)) < 1:
		if _bubble_t <= 0.0:
			say("没吃的了…")
		return
	job = {"type": "eat"}
	state = State.EAT
	_timer = 2.0
	say("先吃点东西")


func _do_eat(dt: float) -> void:
	_timer -= dt
	if _timer > 0.0:
		return
	var gain := 0.55
	if int(Game.res.get("food", 0)) >= 1:
		Game.res_add("food", -1, "进食", nickname)
	else:
		Game.res_add("berry", -3, "进食", nickname)
		gain = 0.38
	hunger = minf(1.0, hunger + gain)
	state = State.IDLE
	job = {}


func _go_sleep() -> void:
	var bed := _find_bed()
	job = {"type": "sleep"}
	if bed.x >= 0:
		_start_walk(bed)
		if state == State.WALK:
			return
	state = State.SLEEP


## 找一张自己能睡的床：公共的，或分配给自己专用的。
func _find_bed() -> Vector2i:
	for c in world.buildings.keys():
		var b: Dictionary = world.buildings[c]
		if String(b.get("id", "")) != "bed" or b.get("cell", Vector2i(-1, -1)) != c:
			continue
		if not bool(b.get("done", false)):
			continue
		var ow := String(b.get("owner", ""))
		# 别人的专用床不能睡
		if ow != "" and int(b.get("owner_id", 0)) != get_instance_id():
			continue
		return c
	return Vector2i(-1, -1)


func _do_sleep(dt: float) -> void:
	# 床的回复速度来自 GameData.build_fx，不是硬编码 —— 以后加「好床」只要改数据
	var er := float(GameData.build_fx("bed", "rest_energy", 0.008))
	var mr := float(GameData.build_fx("bed", "rest_mood", 0.001))
	energy = minf(1.0, energy + dt * er)
	mood = minf(1.0, mood + dt * mr)
	Game.note_slept()
	if energy >= 0.99:
		state = State.IDLE
		job = {}
		say("睡饱了")


# ---------- 动画 ----------

func _update_anim(delta: float) -> void:
	# 现在只有单张贴图：没有帧动画，靠**呼吸 + 上下颠 + 左右翻转**表现「活着」。
	# 走路时颠得更快更明显，睡觉时几乎不动。
	_anim_t += delta

	var moving := state == State.WALK
	var asleep := state == State.SLEEP
	var amp := 0.0 if asleep else (1.4 if moving else 0.5)
	var spd := 0.0 if asleep else (9.0 if moving else 2.2)

	var sz := SpriteSet.static_size(key)
	var want := _draw_h
	# 呼吸：极轻微的高度起伏（±1.2%），几乎看不出但能感觉到不是静止贴图
	var breath := 1.0
	if not asleep:
		breath = 1.0 + sin(_anim_t * 2.1) * 0.012
	var sc := want / maxf(float(sz.y), 1.0) * breath
	_sprite.scale = Vector2(sc, sc)

	var bob := absf(sin(_anim_t * spd)) * amp if spd > 0.0 else 0.0
	_sprite.offset = Vector2(0, -float(sz.y) * 0.5 + TILE * 0.5 + 1 - bob)

	# 贴图只在换朝向时更新（翻转靠缓存纹理，不重复处理）
	var tk := "%s|%d" % [key, facing]
	if tk != _last_key:
		_last_key = tk
		_sprite.texture = SpriteSet.tex(key, "Idle", facing, 0)
		# 朝左时水平翻转。贴图原图朝右/朝前，翻转只改 x 缩放符号。
		_sprite.flip_h = facing in SpriteSet.FLIP_DIRS

	_shadow.position = Vector2(0, TILE * 0.34)
	if _bubble_t > 0.0 or selected:
		queue_redraw()


func _draw() -> void:
	# 选中圈
	if selected:
		var r := clampf(_draw_h * 0.55, 9.0, 24.0)
		draw_set_transform(Vector2(0, TILE * 0.30), 0.0, Vector2(1.0, 0.42))
		draw_arc(Vector2.ZERO, r, 0, TAU, 28, Color(0.98, 0.80, 0.35, 0.95), 1.6)
		draw_arc(Vector2.ZERO, r + 1.6, 0, TAU, 28, Color(0.15, 0.12, 0.06, 0.55), 1.0)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ---------- 存档 ----------
#
# 原则：**只存「玩家看到的状态」，不存「此刻在干什么」**。
# 正在走的路、正在砍的树这些瞬态数据读档后会重新算 —— 存了反而容易读到
# 已经被拆掉的建筑、已经被砍掉的树，然后卡死在原地。
#
# 以后加属性（个体值、亲密度、装备、技能表…）只要在这里补一行，
# 老存档缺这个字段就用默认值，不会报错。

const _SAVE_KEYS := [
	"key", "nickname", "level", "stars", "element",
	"hunger", "energy", "mood", "skills", "priorities",
	"cell", "home",
]


func to_dict() -> Dictionary:
	return SaveGame.merge_unknown({
		"key": key,
		"nickname": nickname,
		"level": level,
		"stars": stars,
		"element": element,
		"hunger": snappedf(hunger, 0.001),
		"energy": snappedf(energy, 0.001),
		"mood": snappedf(mood, 0.001),
		"skills": skills.duplicate(),
		"priorities": priorities.duplicate(),
		"cell": SaveGame.v2i(cell),
		"home": SaveGame.v2i(home),
		"_unknown": _unknown,
	})


func from_dict(d: Dictionary) -> void:
	if d.is_empty():
		return
	# key 变了就重载物种数据（正常不会变，但存档被人手改过就说不准）
	var k := String(d.get("key", key))
	if k != "" and k != key:
		key = k
		_apply_species()

	nickname = String(d.get("nickname", nickname))
	level = maxi(1, int(d.get("level", level)))
	stars = clampi(int(d.get("stars", stars)), 1, 5)
	element = String(d.get("element", element))

	hunger = clampf(float(d.get("hunger", hunger)), 0.0, 1.0)
	energy = clampf(float(d.get("energy", energy)), 0.0, 1.0)
	mood = clampf(float(d.get("mood", mood)), 0.0, 1.0)

	skills = _int_dict(d.get("skills", skills), skills)
	priorities = _int_dict(d.get("priorities", priorities), priorities)

	cell = SaveGame.to_v2i(d.get("cell", null), cell)
	home = SaveGame.to_v2i(d.get("home", null), home)
	position = center_of(cell)

	# 瞬态状态一律重置：读档后从「站着发呆」开始，让 AI 重新挑活。
	state = State.IDLE
	job = {}
	_path.clear()
	_path_i = 0
	_manual = false
	_bad_targets.clear()
	_job_cd.clear()
	_anim_t = 0.0
	_last_key = ""

	var unk = d.get("_unknown", {})
	_unknown = unk.duplicate(true) if unk is Dictionary else {}


func _int_dict(raw, fallback: Dictionary) -> Dictionary:
	if not (raw is Dictionary):
		return fallback.duplicate()
	var out := fallback.duplicate()
	for k in raw.keys():
		out[String(k)] = int(raw[k])
	return out
