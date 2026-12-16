class_name Breeding
extends RefCounted

## 繁殖与孵化系统。
##
## 设计要点：
##
## 1. **概率表是数据，不是代码**。`BREED_ODDS` 是唯一的真相源，UI 直接读它来显示
##    「40% 父方 / 40% 母方 / 10% 同星级其他 / 10% 失败」。以后调平衡只改这里。
##
## 2. **产出用「蛋」表示，不是直接给精灵**。蛋进 `Game.res["egg"]`（有数量），
##    但每颗蛋带着自己的基因（`EggQueue`）。这样：
##       - 蛋可以在背包里堆着，不必立刻孵；
##       - 孵化器是「消耗蛋 → 出精灵」的转换器；
##       - 以后加「蛋可以交易/送人」不用改结构。
##
## 3. **失败也产蛋**（空蛋）。为什么不直接「什么也没有」：玩家投入了 60 秒和双方各
##    25 精力，什么都不给会让人以为卡住了。空蛋孵出来是「坏蛋」，明确告诉你失败了。
##    这也是原版宝可梦的梗。

## 繁殖概率表。键是结果类型，值是权重（不必加起来等于 1，内部会归一化）。
const BREED_ODDS := {
	"parent_a": 0.40,   # 父方物种
	"parent_b": 0.40,   # 母方物种
	"other": 0.10,      # 同星级的其他物种
	"fail": 0.10,       # 失败 → 坏蛋
}

## 繁殖一轮需要多久（游戏秒）
const BREED_SECONDS := 60.0
## 每轮消耗双方精力
const BREED_ENERGY_COST := 0.25
## 孵化一颗蛋需要多久（游戏秒）
const HATCH_SECONDS := 111.0

## 一颗蛋：{key, stars, element, from:[a,b], bad:bool, progress:0..1}
## key = "" 且 bad = true 表示坏蛋


## 判断两只能不能繁殖。返回 {ok: bool, why: String}
static func can_breed(a: Dictionary, b: Dictionary) -> Dictionary:
	if a.is_empty() or b.is_empty():
		return {"ok": false, "why": "需要两只伙伴"}
	var ka := String(a.get("key", ""))
	var kb := String(b.get("key", ""))
	if ka == "" or kb == "":
		return {"ok": false, "why": "伙伴数据不完整"}
	if ka == kb:
		return {"ok": false, "why": "同一种不能繁殖"}
	var sa := int(a.get("stars", 1))
	var sb := int(b.get("stars", 1))
	if sa != sb:
		return {"ok": false, "why": "星级不同（%d★ vs %d★）" % [sa, sb]}
	var ea := String(a.get("element", ""))
	var eb := String(b.get("element", ""))
	if ea != eb:
		return {"ok": false, "why": "属性不同（%s vs %s）" % [ea, eb]}
	if float(a.get("energy", 1.0)) < BREED_ENERGY_COST:
		return {"ok": false, "why": "%s 精力不足" % String(a.get("nickname", ka))}
	if float(b.get("energy", 1.0)) < BREED_ENERGY_COST:
		return {"ok": false, "why": "%s 精力不足" % String(b.get("nickname", kb))}
	return {"ok": true, "why": ""}


## 掷一次骰子，决定这颗蛋是什么。
##
## rng 传进来（而不是内部新建）是为了**可复现**：存档里存 rng 状态，
## 读档后继续跑会得到同样的结果，不会出现「读档刷蛋」的作弊。
static func roll_egg(a: Dictionary, b: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var ka := String(a.get("key", ""))
	var kb := String(b.get("key", ""))
	var stars := int(a.get("stars", 1))
	var element := String(a.get("element", "木"))

	var total := 0.0
	for k in BREED_ODDS.keys():
		total += float(BREED_ODDS[k])
	var r := rng.randf() * total

	# 按固定顺序累加，保证「同样的随机数 → 同样的结果」
	var acc := 0.0
	acc += float(BREED_ODDS["parent_a"])
	if r < acc:
		return _make_egg(ka, stars, element, [ka, kb], false)
	acc += float(BREED_ODDS["parent_b"])
	if r < acc:
		return _make_egg(kb, stars, element, [ka, kb], false)
	acc += float(BREED_ODDS["other"])
	if r < acc:
		var other := _pick_other(stars, element, ka, kb, rng)
		if other != "":
			return _make_egg(other, stars, element, [ka, kb], false)
		# 同星级同属性找不到第三种 → 退回父方，但记一笔
		return _make_egg(ka, stars, element, [ka, kb], false)
	# 失败
	return _make_egg("", stars, element, [ka, kb], true)


static func _make_egg(key: String, stars: int, element: String,
		from: Array, bad: bool) -> Dictionary:
	return {
		"key": key,
		"stars": stars,
		"element": element,
		"from": from.duplicate(),
		"bad": bad,
		"progress": 0.0,
	}


## 在同星级 + 同属性的物种里随机挑一个，排除两个亲本。
static func _pick_other(stars: int, element: String,
		exclude_a: String, exclude_b: String, rng: RandomNumberGenerator) -> String:
	var pool: Array = []
	for k in Species.keys():
		if k == exclude_a or k == exclude_b:
			continue
		if int(Species.get_field(k, "stars", 1)) != stars:
			continue
		if String(Species.get_field(k, "element", "")) != element:
			continue
		pool.append(k)
	if pool.is_empty():
		return ""
	return String(pool[rng.randi_range(0, pool.size() - 1)])


## 蛋的显示名
static func egg_name(egg: Dictionary) -> String:
	if bool(egg.get("bad", false)):
		return "坏蛋"
	var k := String(egg.get("key", ""))
	if k == "" or not Species.has(k):
		return "神秘的蛋"
	return "%s 的蛋" % String(Species.get_field(k, "name", k))


## 蛋的描述（UI 显示，含来历）
static func egg_desc(egg: Dictionary) -> String:
	if bool(egg.get("bad", false)):
		return "没能成形的蛋。放进孵化器会得到一具空壳。"
	var k := String(egg.get("key", ""))
	var stars := int(egg.get("stars", 1))
	var el := String(egg.get("element", ""))
	var from: Array = egg.get("from", [])
	var f := ""
	if from.size() >= 2:
		var na := String(Species.get_field(String(from[0]), "name", String(from[0])))
		var nb := String(Species.get_field(String(from[1]), "name", String(from[1])))
		f = "由 %s 与 %s 所生。" % [na, nb]
	elif from.is_empty():
		# 商队买的蛋没有父母 —— 别显示「由  与  所生」这种空话
		f = "从商队手里买来的。"
	return "%d★ %s属性。%s" % [stars, el, f]


## 概率表的可读文本（UI 直接显示，保证「说明 == 逻辑」）
static func odds_text() -> String:
	return "父方 %.0f%% / 母方 %.0f%% / 同星级其他 %.0f%% / 失败 %.0f%%" % [
		float(BREED_ODDS["parent_a"]) * 100.0,
		float(BREED_ODDS["parent_b"]) * 100.0,
		float(BREED_ODDS["other"]) * 100.0,
		float(BREED_ODDS["fail"]) * 100.0,
	]
