class_name Moves
extends RefCounted

## 招式数据层 + 五行克制。
##
## 数据来自 `data/moves.json`（由 `tools/pipeline/export_moves.py` 从
## `外部数据参考/` 的两张表按 id 合并而来）。这个类只负责「查表」和
## 「算克制」，不含任何战斗流程 —— 流程在 `battle.gd`。
##
## 为什么五行而不是官方 18 属性：
##   - 营地里只有 5 种属性（金木水火土），18 属性克制表既没有 UI 承载，
##     也没有足够的人手去调平衡；
##   - 但招式数据是 732 条官方招式，不压到五行就没法给我们的精灵配招。
## 压制规则写在 export_moves.py 的 TYPE_TO_ELEMENT 里，**那张表是唯一真相**，
## 这里不重复定义。

const JSON_PATH := "res://data/moves.json"

## 五行相克：key 克 value 里的每一个。
##
## 金克木（斧斤伐木）、木克土（根须穿石）、土克水（土能挡水）、
## 水克火（水能灭火）、火克金（火能熔金）。闭环，没有单方面压制。
const BEATS := {
	"金": ["木"],
	"木": ["土"],
	"土": ["水"],
	"水": ["火"],
	"火": ["金"],
}

## 克制倍率。**不用官方那套 2.0 / 0.5**：
## 实时战里一次克制就是一次「感觉对了」的反馈，2 倍会让战斗变成
## 「谁先碰到克制谁赢」，0.5 倍会让逆风完全没法打。
## 1.35 / 0.75 的组合既明显又不至于锁死结果。
const MUL_STRONG := 1.35
const MUL_WEAK := 0.75
const MUL_NEUTRAL := 1.0

static var MOVES: Dictionary = {}       ## id -> 招式字典
static var BY_ELEMENT: Dictionary = {}  ## 五行 -> [招式 id]
static var loaded := false
static var loaded_from := "none"        ## "json" / "builtin"
static var count := 0


# ---------------------------------------------------------------- 加载

## 内置兜底：数据文件被删了战斗也能打起来。
## 每种属性给一招，数值刻意做得平庸 —— 它只是保证不崩，不是平衡方案。
const BUILTIN := {
	"m-tackle": {"id": "m-tackle", "name": "撞击", "element": "金", "type": "一般",
		"class": "物理", "power": 40, "cd": 1.6, "range": 1.5},
	"m-vine-whip": {"id": "m-vine-whip", "name": "藤鞭", "element": "木", "type": "草",
		"class": "物理", "power": 45, "cd": 1.8, "range": 2.2},
	"m-water-gun": {"id": "m-water-gun", "name": "水枪", "element": "水", "type": "水",
		"class": "特殊", "power": 40, "cd": 1.7, "range": 3.0},
	"m-ember": {"id": "m-ember", "name": "火花", "element": "火", "type": "火",
		"class": "特殊", "power": 40, "cd": 1.7, "range": 2.6},
	"m-mud-slap": {"id": "m-mud-slap", "name": "掷泥", "element": "土", "type": "地面",
		"class": "特殊", "power": 20, "cd": 1.5, "range": 2.0},
}


static func ensure() -> void:
	if loaded:
		return
	loaded = true
	MOVES = BUILTIN.duplicate(true)
	loaded_from = "builtin"
	_reindex()

	var f := FileAccess.open(JSON_PATH, FileAccess.READ)
	if f == null:
		push_warning("Moves: 读不到 %s，退回内置招式。请先跑 tools/pipeline/export_moves.py" % JSON_PATH)
		return
	var raw := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		push_warning("Moves: %s 不是合法 json，退回内置招式" % JSON_PATH)
		return
	var list = (parsed as Dictionary).get("moves", [])
	if not (list is Array) or (list as Array).is_empty():
		push_warning("Moves: %s 里没有招式数据，退回内置招式" % JSON_PATH)
		return

	var out := {}
	for m in list:
		if not (m is Dictionary):
			continue
		var mid := String(m.get("id", "")).strip_edges()
		if mid == "":
			continue
		var el := String(m.get("element", "金"))
		if not BEATS.has(el):
			continue
		out[mid] = {
			"id": mid,
			"name": String(m.get("name", mid)),
			"element": el,
			"type": String(m.get("type", "")),
			"class": String(m.get("class", "物理")),
			"power": maxi(1, int(m.get("power", 40))),
			"cd": maxf(0.4, float(m.get("cd", 2.0))),
			"range": maxf(0.5, float(m.get("range", 1.5))),
		}

	if out.is_empty():
		push_warning("Moves: %s 解析后一条有效数据都没有，退回内置招式" % JSON_PATH)
		return

	MOVES = out
	loaded_from = "json"
	_reindex()


static func _reindex() -> void:
	BY_ELEMENT.clear()
	for el in BEATS.keys():
		BY_ELEMENT[el] = []
	var ids := MOVES.keys()
	ids.sort()
	for mid in ids:
		var m: Dictionary = MOVES[mid]
		var el := String(m["element"])
		if not BY_ELEMENT.has(el):
			BY_ELEMENT[el] = []
		BY_ELEMENT[el].append(mid)
	count = MOVES.size()


# ---------------------------------------------------------------- 查询

static func has(id: String) -> bool:
	ensure()
	return MOVES.has(id)


static func info(id: String) -> Dictionary:
	ensure()
	return MOVES.get(id, {})


static func all_of(element: String) -> Array:
	ensure()
	return BY_ELEMENT.get(element, [])


static func all_ids() -> Array:
	ensure()
	var ids := MOVES.keys()
	ids.sort()
	return ids


static func count_of(element: String) -> int:
	return all_of(element).size()


# ---------------------------------------------------------------- 五行克制

## 招式属性打目标属性：返回 1.35 / 1.0 / 0.75。
##
## 参数是**招式**的属性（不是精灵的属性）—— 这很重要：
## 一只木系精灵拿金属性招式打土系，按招式算才算「用对了招」。
static func element_mul(move_element: String, target_element: String) -> float:
	if move_element == target_element:
		# 同属性互打不痛不痒。不做「本系加成」（那需要精灵属性参与，
		# 会让「换招式」这件事失去意义）。
		return MUL_NEUTRAL
	var beats: Array = BEATS.get(move_element, [])
	if target_element in beats:
		return MUL_STRONG
	# 反过来：目标克我这招 → 打不动
	var theirs: Array = BEATS.get(target_element, [])
	if move_element in theirs:
		return MUL_WEAK
	return MUL_NEUTRAL


## 给 UI 用的一句话描述（详情页/战斗日志）
static func mul_text(m: float) -> String:
	if m > 1.01:
		return "克制"
	if m < 0.99:
		return "被抗"
	return ""


static func mul_color(m: float) -> Color:
	if m > 1.01:
		return Color("e8a24a")
	if m < 0.99:
		return Color("7f8fa0")
	return Color("9a9a9a")
