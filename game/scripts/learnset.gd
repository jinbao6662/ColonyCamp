class_name Learnset
extends RefCounted

## 给一只精灵配招。
##
## 数据侧没有「每只精灵学什么招」的表（`外部数据参考/learnsets.json` 是 968 只
## 官方精灵的，和我们的 40 只物种对不上 —— 我们只有 5 种属性）。所以这里用
## **确定性规则**生成：同一只精灵每次进来配到的招完全一样（存档/重开/读档都稳定），
## 不同精灵之间又有区别。
##
## 规则（4 个招式槽）：
##   1. 本系主力   —— 自己属性里威力最高的一招
##   2. 本系速攻   —— 自己属性里 cd 最短的一招（补刀/骚扰）
##   3. 克制招     —— 自己克的那个属性里挑一招（打克制目标用）
##   4. 补盲招     —— 剩下三系里随机一招（防被单属性针对）
##
## 为什么用规则而不是随机：随机会让「同一只精灵」在两次战斗里表现不一样，
## 玩家没法形成预期；而且读档后招式变了会让人以为存档坏了。

const SLOTS := 4

## 每个槽位最多允许的威力（按等级放宽）。
##
## 没有这道闸，1 级精灵会配到 250 威力的「破坏光线」，开局战斗一秒结束。
## 上限随等级线性放宽，20 级左右解禁全部招式。
static func power_cap(level: int) -> int:
	return 40 + level * 11


## 给某个物种 + 等级配招，返回招式 id 数组（1..4 个）。
static func for_species(key: String, level: int) -> Array:
	Moves.ensure()
	var d := Species.info(key)
	if d.is_empty():
		return []
	var el := String(d.get("element", "金"))
	var cap := power_cap(maxi(level, 1))
	var rng := RandomNumberGenerator.new()
	# 种子只跟物种编号有关，**不跟等级**：升级不该把招式洗掉。
	rng.seed = hash("learnset|" + key)

	var picked: Array = []
	var used := {}

	# 1) 本系主力：威力最高（不超上限）的一招
	var own := _candidates(el, cap, used)
	if not own.is_empty():
		own.sort_custom(func(a, b): return float(a["power"]) > float(b["power"]))
		_take(own[0], picked, used)

	# 2) 本系速攻：cd 最短的一招
	own = _candidates(el, cap, used)
	if not own.is_empty():
		own.sort_custom(func(a, b): return float(a["cd"]) < float(b["cd"]))
		_take(own[0], picked, used)

	# 3) 克制招：自己克的那个属性里挑一招
	var beats: Array = Moves.BEATS.get(el, [])
	if not beats.is_empty():
		var beat_el := String(beats[rng.randi_range(0, beats.size() - 1)])
		var cs := _candidates(beat_el, cap, used)
		if not cs.is_empty():
			_take(cs[rng.randi_range(0, cs.size() - 1)], picked, used)

	# 4) 补盲：剩下的属性里随机
	var rest: Array = []
	for e in Moves.BEATS.keys():
		if String(e) == el or (not beats.is_empty() and String(e) == String(beats[0])):
			continue
		rest.append(String(e))
	rest.shuffle()
	for e in rest:
		if picked.size() >= SLOTS:
			break
		var cs2 := _candidates(String(e), cap, used)
		if cs2.is_empty():
			continue
		_take(cs2[rng.randi_range(0, cs2.size() - 1)], picked, used)

	# 兜底：连一招都配不出来（数据被删干净）时给个基础撞击
	if picked.is_empty():
		picked.append("m-tackle")
	return picked


## 某属性下「威力不超上限、且还没被选过」的招式列表
static func _candidates(element: String, cap: int, used: Dictionary) -> Array:
	var out: Array = []
	for mid in Moves.all_of(element):
		if used.has(mid):
			continue
		var m := Moves.info(String(mid))
		if m.is_empty():
			continue
		if int(m["power"]) > cap:
			continue
		out.append(m)
	return out


static func _take(m: Dictionary, picked: Array, used: Dictionary) -> void:
	var mid := String(m["id"])
	if used.has(mid) or picked.size() >= SLOTS:
		return
	picked.append(mid)
	used[mid] = true


## 招式 id 数组 → 可直接显示/计算的字典数组（带全部数值）
static func resolve(ids: Array) -> Array:
	var out: Array = []
	for mid in ids:
		var m := Moves.info(String(mid))
		if m.is_empty():
			continue
		out.append(m.duplicate(true))
	return out
