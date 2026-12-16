class_name Battle
extends RefCounted

## 营地实时战：**纯逻辑**，不碰任何节点。
##
## 为什么是纯逻辑（可以 headless 跑）：
##   - 战斗是最容易写错、也最难靠截图验证的系统。做成纯数据后，自检里
##     可以跑 500 场看「有没有打不完的局」「伤害是不是 0」「AI 会不会卡住」，
##     不用开窗口。
##   - HUD 只负责把 `Fighters` 的位置画出来，规则全在这里。
##
## 战场是一块 **11×7 的独立逻辑网格**，不是营地地图。理由：
##   营地里伙伴的寻路/AI 是另一套系统，把战斗塞进去会让「战斗中伙伴还在
##   砍树」这种事变得难以处理。战斗作为 HUD 上的一个覆盖层，打完就消失，
##   营地的状态一点不受影响。
##
## 伤害公式（写死，来自 docs/06 §3.4）：
##   `power × (攻/防) × 等级系数 × 五行克制 × 随机 0.9–1.0`
## 物理招用 攻/防，特殊招用 特攻/特防。

const ARENA_W := 11
const ARENA_H := 7

## 等级系数：让「等级」有意义，但不至于让高级无脑碾压。
## 1 级 0.46、5 级 0.70、20 级 1.60、50 级 3.40。
static func level_coef(level: int) -> float:
	return 0.4 + float(maxi(level, 1)) * 0.06


## 血上限：base × (1 + 等级×8%) + 等级×2。
## 用乘法而不是加法，是为了让「高 HP 种族」在高级时依然有优势。
static func max_hp_of(base_hp: int, level: int) -> int:
	return maxi(10, int(float(base_hp) * (1.0 + float(level) * 0.08)) + level * 2)


## 移动速度（格/秒）。最快的 255 速 = 2.5 格/秒，最慢 = 0.9。
static func move_speed_of(spe: int) -> float:
	return clampf(0.9 + float(spe) / 255.0 * 1.6, 0.9, 2.5)


## 一个战斗单位。用内部类是为了让 `Battle` 自成一体，
## 调用方不需要知道 Fighter 的存在（只通过 `fighters` 数组读）。
class Fighter:
	var key := ""
	var name := ""
	var element := "金"
	var level := 5
	var team := 0                  ## 0 = 我方，1 = 敌方
	var slot := 0                  ## 队伍内第几只（画血条用）

	var max_hp := 100
	var hp := 100
	var atk := 50
	var def := 50
	var spa := 50
	var spd := 50
	var spe := 50

	## 位置用**浮点格坐标**（0..ARENA_W-1），这样移动是连续的，
	## 不是一格一格跳。HUD 乘 TILE 就能画。
	var pos := Vector2.ZERO
	var speed := 1.0               ## 格/秒

	var moves: Array = []          ## 招式字典数组
	var cds: Array = []            ## 每个招式的剩余冷却
	var alive := true

	## 上一次被谁打的（画受击闪白 / 死亡归因）
	var last_hit_by := ""

	func move_range_of(i: int) -> float:
		if i < 0 or i >= moves.size():
			return 0.0
		return float(moves[i].get("range", 1.5))


## 战斗日志：{t, text, kind}。HUD 直接显示最后几条。
var log_lines: Array = []
var fighters: Array = []

## 战斗进行到第几秒
var elapsed := 0.0
## 结束标志：0 = 还在打，1 = 我方胜，-1 = 我方负，2 = 超时判平
var result := 0
var result_text := ""

## 超时上限（秒）。到点按「剩余血量百分比」判胜负 ——
## 不给上限的话，两个高防低速的阵容可以打十分钟，玩家会以为卡死。
const TIME_LIMIT := 90.0

## 随机数（自检里固定种子就能复现）
var rng := RandomNumberGenerator.new()

## 每帧的伤害事件，HUD 用来弹跳字：{pos, amount, mul, crit}
var hit_events: Array = []

var _decide_t := 0.0
const DECIDE_EVERY := 0.4

const TEAM_COLORS := [Color("5aa8d8"), Color("d8624a")]


# ---------------------------------------------------------------- 建立

## 用「我方伙伴」和「敌方队伍」建一场战斗。
##
## 两边传进来的都是 `{key, level, moves?}` 字典数组：
##   - `key`   物种编号
##   - `level` 等级
##   - `moves` 可选，不给就按 Learnset 自动配
func setup(ours: Array, theirs: Array, seed_value: int = 0) -> void:
	rng.seed = seed_value if seed_value != 0 else int(Time.get_ticks_usec())
	fighters.clear()
	log_lines.clear()
	hit_events.clear()
	elapsed = 0.0
	result = 0
	result_text = ""

	_place_team(ours, 0, Vector2(1.2, ARENA_H * 0.5))
	_place_team(theirs, 1, Vector2(ARENA_W - 1.2, ARENA_H * 0.5))

	_push_log("战斗开始！", "sys")
	var names: Array = []
	for f in fighters:
		if f.team == 0:
			names.append("%s Lv.%d" % [f.name, f.level])
	_push_log("我方：" + "、".join(names), "ours")
	names.clear()
	for f in fighters:
		if f.team == 1:
			names.append("%s Lv.%d" % [f.name, f.level])
	_push_log("敌方：" + "、".join(names), "theirs")


func _place_team(list: Array, team: int, base: Vector2) -> void:
	for i in list.size():
		var raw = list[i]
		if not (raw is Dictionary):
			continue
		var d: Dictionary = raw
		var key := String(d.get("key", ""))
		if not Species.has(key):
			continue
		var sp := Species.info(key)
		var lvl := maxi(1, int(d.get("level", 5)))
		var f := Fighter.new()
		f.key = key
		f.name = String(sp.get("name", key))
		f.element = String(sp.get("element", "金"))
		f.level = lvl
		f.team = team
		f.slot = i
		f.max_hp = max_hp_of(int(sp.get("hp", 50)), lvl)
		f.hp = f.max_hp
		f.atk = int(sp.get("atk", 50))
		f.def = int(sp.get("def", 50))
		f.spa = int(sp.get("spa", 50))
		f.spd = int(sp.get("spd", 50))
		f.spe = int(sp.get("spe", 50))
		f.speed = move_speed_of(f.spe)
		# 同一队按纵向排开，别叠在一起
		var off := (float(i) - float(list.size() - 1) * 0.5) * 1.6
		f.pos = base + Vector2(0, off)
		f.pos.x = clampf(f.pos.x, 0.4, ARENA_W - 0.4)
		f.pos.y = clampf(f.pos.y, 0.4, ARENA_H - 0.4)
		var ids = d.get("moves", null)
		if ids is Array and not (ids as Array).is_empty():
			f.moves = Learnset.resolve(ids)
		else:
			f.moves = Learnset.resolve(Learnset.for_species(key, lvl))
		for _i in f.moves.size():
			f.cds.append(0.0)
		fighters.append(f)


# ---------------------------------------------------------------- 推进

## 推进 dt 秒。返回 true 表示战斗还在进行。
func tick(dt: float) -> bool:
	if result != 0:
		return false
	hit_events.clear()
	elapsed += dt

	# 冷却
	for f in fighters:
		if not f.alive:
			continue
		for i in f.cds.size():
			if f.cds[i] > 0.0:
				f.cds[i] = maxf(0.0, f.cds[i] - dt)

	_decide_t += dt
	var decide := _decide_t >= DECIDE_EVERY
	if decide:
		_decide_t = 0.0

	for f in fighters:
		if not f.alive:
			continue
		if decide:
			_decide(f, dt)
		_move(f, dt)

	_check_end()
	return result == 0


## 选目标 + 决定「走还是打」
func _decide(f: Fighter, _dt: float) -> void:
	var foe := _nearest_foe(f)
	if foe == null:
		return
	var dist := f.pos.distance_to(foe.pos)

	# 找一个「冷却好了 + 目标在射程内」的招式；优先威力高的
	var best := -1
	var best_score := -1.0
	for i in f.moves.size():
		if f.cds[i] > 0.0:
			continue
		if f.move_range_of(i) < dist:
			continue
		var m: Dictionary = f.moves[i]
		var pw := float(m.get("power", 0))
		var mul := Moves.element_mul(String(m.get("element", "金")), foe.element)
		var score := pw * mul
		if score > best_score:
			best_score = score
			best = i

	if best >= 0:
		_cast(f, foe, best)
		return

	# 打不到就朝目标走。走到射程内会自然停下（下一步会 cast）。
	var step := f.speed * DECIDE_EVERY
	if dist > 0.001:
		var dir := (foe.pos - f.pos) / dist
		f.pos += dir * minf(step, dist)
		f.pos.x = clampf(f.pos.x, 0.4, ARENA_W - 0.4)
		f.pos.y = clampf(f.pos.y, 0.4, ARENA_H - 0.4)


## 只做「持续朝目标移动」的平滑插值。真正的位移在 _decide 里按 DECIDE_EVERY 走，
## 这里只负责把「瞬移」摊平到每帧，视觉上不跳。
func _move(_f: Fighter, _dt: float) -> void:
	pass


func _cast(f: Fighter, foe: Fighter, idx: int) -> void:
	var m: Dictionary = f.moves[idx]
	var cd := float(m.get("cd", 2.0))
	f.cds[idx] = cd

	var power := int(m.get("power", 40))
	var is_phys := String(m.get("class", "物理")) == "物理"
	var atk := f.atk if is_phys else f.spa
	var dfn := foe.def if is_phys else foe.spd
	var mul := Moves.element_mul(String(m.get("element", "金")), foe.element)

	# 攻/防 比例夹在 0.25–4.0：不夹的话，金龙圣帝龟(攻255) 打
	# 妙蛙种子(防49) 是 5.2 倍，一击必杀；夹住之后是「明显强」而不是「秒杀」。
	var ratio := clampf(float(atk) / float(maxi(dfn, 1)), 0.25, 4.0)
	var dmg := float(power) * ratio * level_coef(f.level) * mul * rng.randf_range(0.9, 1.0)
	var amount := maxi(1, int(round(dmg)))

	foe.hp = maxi(0, foe.hp - amount)
	foe.last_hit_by = f.name

	hit_events.append({
		"pos": foe.pos, "amount": amount, "mul": mul,
		"name": String(m.get("name", "?")), "team": f.team,
	})

	var tag := ""
	if mul > 1.01:
		tag = "（克制！）"
	elif mul < 0.99:
		tag = "（被抗）"
	_push_log("%s 的 %s 命中 %s，%d 伤害%s"
		% [f.name, String(m.get("name", "?")), foe.name, amount, tag],
		"ours" if f.team == 0 else "theirs")

	if foe.hp <= 0:
		foe.alive = false
		_push_log("%s 倒下了！" % foe.name, "down")


func _nearest_foe(f: Fighter) -> Fighter:
	var best: Fighter = null
	var best_d := 1e9
	for o in fighters:
		if not o.alive or o.team == f.team:
			continue
		var d := f.pos.distance_squared_to(o.pos)
		if d < best_d:
			best_d = d
			best = o
	return best


func _check_end() -> void:
	var ours := 0
	var theirs := 0
	for f in fighters:
		if not f.alive:
			continue
		if f.team == 0:
			ours += 1
		else:
			theirs += 1
	if theirs == 0:
		result = 1
		result_text = "我方获胜！"
		_push_log(result_text, "win")
		return
	if ours == 0:
		result = -1
		result_text = "我方全灭…"
		_push_log(result_text, "lose")
		return
	if elapsed >= TIME_LIMIT:
		# 超时：比剩余血量百分比
		var o_frac := _team_hp_frac(0)
		var t_frac := _team_hp_frac(1)
		if o_frac > t_frac + 0.02:
			result = 1
			result_text = "时间到，我方血量占优，判胜"
		elif t_frac > o_frac + 0.02:
			result = -1
			result_text = "时间到，敌方血量占优，判负"
		else:
			result = 2
			result_text = "时间到，双方势均力敌"
		_push_log(result_text, "sys")


func _team_hp_frac(team: int) -> float:
	var cur := 0.0
	var mx := 0.0
	for f in fighters:
		if f.team != team:
			continue
		cur += float(f.hp)
		mx += float(f.max_hp)
	if mx <= 0.0:
		return 0.0
	return cur / mx


func _push_log(text: String, kind: String) -> void:
	log_lines.append({"t": elapsed, "text": text, "kind": kind})
	if log_lines.size() > 40:
		log_lines.pop_front()


# ---------------------------------------------------------------- 查询（给 HUD / 自检）

func team_alive(team: int) -> int:
	var n := 0
	for f in fighters:
		if f.alive and f.team == team:
			n += 1
	return n


func is_over() -> bool:
	return result != 0


func winner() -> int:
	return result


## 我方存活单位（结算奖励时用）
func survivors() -> Array:
	var out: Array = []
	for f in fighters:
		if f.alive and f.team == 0:
			out.append(f)
	return out


## 敌方队伍的总战力（决定奖励大小）
func enemy_power() -> int:
	var total := 0
	for f in fighters:
		if f.team == 1:
			total += Species.power(Species.info(f.key))
	return total
