class_name Species
extends RefCounted

## 物种数据层。
##
## **唯一数据源是 `物种导入表.xlsx`**，构建脚本把它导出成 `data/species.json`，
## 这里只读 json。改表 → 重跑导出 → 重启游戏，就生效了，不用碰代码。
##
## 为什么不用 CSV：
##   - CSV 没有类型，全是字符串，每次读都要手写 int()/float()；
##   - 描述里不能有换行，多值字段（技能、特质）没法表达；
##   - 加一列要同时改导出器和读取器，容易脱节（旧版就是这么坏的）。
##
## 安全余量（为以后加很多属性/玩法留的）：
##   - 表里任何**没被识别的列**都会原样进 `extra`，游戏侧用
##     `Species.get_field(key, "列名", 默认值)` 就能读到，不用改这个文件；
##   - `info(key)` 返回的就是原始字典，新字段天然可见；
##   - 缺字段全部走默认值，老表 + 新代码、新表 + 老代码都能跑。

const MAX_STAT := 255
const MAX_TOTAL := MAX_STAT * 6
const JSON_PATH := "res://data/species.json"
const MANIFEST_PATH := "res://data/species_manifest.json"

const ELEMENT_COLORS := {
	"金": Color("e8c15a"),
	"木": Color("7fc25a"),
	"水": Color("5aa8d8"),
	"火": Color("d8624a"),
	"土": Color("b98b52"),
}

const STAR_COLORS := {
	1: Color("9a9a9a"),
	2: Color("7fc25a"),
	3: Color("5aa8d8"),
	4: Color("b07fd8"),
	5: Color("f0c040"),
}

const ELEMENTS := ["金", "木", "水", "火", "土"]

## 表里没有、json 也读不到时的兜底。**正常情况下不该用到这里的数据**，
## 它只是保证「数据文件被删了游戏也能开」。
const BUILTIN := {
	"0001": {
		"key": "0001", "dex": 1, "name": "金龙圣帝龟", "element": "金", "stars": 5,
		"hp": 255, "atk": 255, "def": 255, "spa": 255, "spd": 255, "spe": 255,
		"size": 9.8, "size_mult": 1.5, "mass": 880.0,
		"ability": "创世金鳞", "nature": "孤高",
		"portrait": "res://art/species/0001.png",
		"desc": "传说中以熔金铸身、以烈焰为鬃的圣兽。",
	},
	"0002": {
		"key": "0002", "dex": 2, "name": "妙蛙种子", "element": "木", "stars": 2,
		"hp": 45, "atk": 49, "def": 49, "spa": 65, "spd": 65, "spe": 45,
		"size": 0.7, "size_mult": 1.0, "mass": 6.9,
		"ability": "茂盛", "nature": "勤奋",
		"portrait": "res://art/species/0002.png",
		"desc": "出生时背上就长着种子。会吸收阳光让种子长大。",
	},
}

## 每一列的类型与默认值。导出器也有一份同样的表，两边的字段名必须一致。
const DEFAULTS := {
	"dex": 0, "name": "", "element": "木", "stars": 1,
	"battle_power": 0,
	"hp": 50, "atk": 50, "def": 50, "spa": 50, "spd": 50, "spe": 50,
	"size": 1.0, "size_mult": 1.0, "mass": 10.0,
	"ability": "", "nature": "勤奋", "portrait": "", "render": "auto",
	"diet": "杂食", "desc": "",
	"iv_max": 31, "catch_rate": 45, "hatch_steps": 0,
}

static var DEX: Dictionary = {}
static var MANIFEST: Dictionary = {}
static var loaded_from := "none"      ## "json" / "builtin"
static var data_warnings: Array = []  ## 导出时的校验问题，游戏内可查看
static var generated := ""

static var _loaded := false
## 渲染方式缓存。render_mode() 每帧都会被调用（Partner._update_anim），
## 里面又有好几次 FileAccess 探测，不缓存会在 60fps 下反复打磁盘。
static var _mode_cache: Dictionary = {}


# ---------------------------------------------------------------- 加载

static func _ensure() -> void:
	if _loaded:
		return
	_loaded = true
	DEX = BUILTIN.duplicate(true)
	loaded_from = "builtin"

	_load_manifest()

	var data := _read_json(JSON_PATH)
	if data.is_empty():
		push_warning("Species: 读不到 %s，退回内置数据。请先跑 tools/pipeline/export_data.py" % JSON_PATH)
		return

	var list = data.get("species", [])
	if not (list is Array) or list.is_empty():
		push_warning("Species: %s 里没有物种数据，退回内置数据" % JSON_PATH)
		return

	var out := {}
	for raw in list:
		if not (raw is Dictionary):
			continue
		var key := String(raw.get("key", "")).strip_edges()
		if key == "":
			continue
		out[key] = _normalize(raw, key)

	if out.is_empty():
		push_warning("Species: %s 解析后一条有效数据都没有，退回内置数据" % JSON_PATH)
		return

	DEX = out
	loaded_from = "json"
	generated = String(data.get("generated", ""))


static func _load_manifest() -> void:
	var m := _read_json(MANIFEST_PATH)
	if m.is_empty():
		return
	MANIFEST = m.get("packs", {})
	generated = String(m.get("generated", generated))
	var rep = m.get("report", {})
	if rep is Dictionary:
		data_warnings = rep.get("items", [])


## 把 json 里的一条补齐成游戏内部统一的形状。
## 关键是**保留原始字典里的所有字段**（含 extra），这样以后加列不用改代码。
static func _normalize(raw: Dictionary, key: String) -> Dictionary:
	var d := raw.duplicate(true)
	d["key"] = key
	for k in DEFAULTS.keys():
		if not d.has(k):
			d[k] = DEFAULTS[k]
	# 类型兜底：json 是人手/脚本产出的，不能假设类型永远对
	d["dex"] = int(d.get("dex", 0))
	d["stars"] = clampi(int(d.get("stars", 1)), 1, 5)
	for k in ["hp", "atk", "def", "spa", "spd", "spe"]:
		d[k] = clampi(int(d.get(k, 50)), 0, MAX_STAT)
	d["size"] = maxf(0.05, float(d.get("size", 1.0)))
	d["size_mult"] = clampf(float(d.get("size_mult", 1.0)), 0.5, 1.5)
	d["mass"] = maxf(0.1, float(d.get("mass", 10.0)))
	d["name"] = String(d.get("name", key))
	if String(d["name"]).strip_edges() == "":
		d["name"] = key
	d["element"] = String(d.get("element", "木"))
	d["portrait"] = String(d.get("portrait", ""))
	# 多值字段统一成 Array，免得后面每次都要判类型
	for k in ["work_skills", "traits", "egg_group", "evolves_to"]:
		var v = d.get(k, [])
		if v is Array:
			d[k] = v
		elif v is String and String(v).strip_edges() != "":
			d[k] = String(v).split(",", false)
		else:
			d[k] = []
	return d


static func _read_json(path: String) -> Dictionary:
	var ap := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(ap):
		return {}
	var f := FileAccess.open(ap, FileAccess.READ)
	if f == null:
		return {}
	var txt := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(txt)
	if parsed is Dictionary:
		return parsed
	push_warning("Species: %s 不是合法 json" % path)
	return {}


# ---------------------------------------------------------------- 查询

static func all() -> Dictionary:
	_ensure()
	return DEX


static func keys() -> Array:
	_ensure()
	return DEX.keys()


static func info(key: String) -> Dictionary:
	_ensure()
	return DEX.get(key, {})


static func has(key: String) -> bool:
	_ensure()
	return DEX.has(key)


static func count() -> int:
	_ensure()
	return DEX.size()


## 读任意字段（含表里未识别的列，会走 extra）。给「以后加玩法」留的口子。
static func get_field(key: String, field_name: String, fallback: Variant = null) -> Variant:
	var d := info(key)
	if d.has(field_name):
		return d[field_name]
	var extra = d.get("extra", {})
	if extra is Dictionary and extra.has(field_name):
		return extra[field_name]
	return fallback


## 按图鉴号排序的 key 列表（图鉴界面用）
static func keys_sorted() -> Array:
	_ensure()
	var ks := DEX.keys()
	ks.sort_custom(func(a, b):
		var da := int(DEX[a].get("dex", 0))
		var db := int(DEX[b].get("dex", 0))
		if da != db:
			return da < db
		return String(a) < String(b))
	return ks


# ---------------------------------------------------------------- 素材

static func pack(key: String) -> Dictionary:
	_ensure()
	return MANIFEST.get(key, {})


## 该物种用哪种方式画。优先级：世界贴图 > 立绘直缩 > 色块。
##
## 现在只有「立绘 + 世界贴图」一套美术（PMD 帧动画已废弃），所以逻辑很简单：
## 有 `<立绘名>_world.png` 就用它，没有就拿立绘缩下去。
static func render_mode(key: String) -> String:
	if _mode_cache.has(key):
		return _mode_cache[key]
	var r := _compute_render_mode(key)
	_mode_cache[key] = r
	return r


static func _compute_render_mode(key: String) -> String:
	_ensure()
	if not world_path(key) == "":
		return "world"
	if has_portrait(key):
		return "portrait"
	return "none"


## 该物种是否有独立立绘
static func has_portrait(key: String) -> bool:
	var d := info(key)
	var p := String(d.get("portrait", ""))
	if p == "":
		p = "res://art/species/%s.png" % key
	return FileAccess.file_exists(ProjectSettings.globalize_path(p))


## 立绘路径（可能为空）
static func portrait_path(key: String) -> String:
	var d := info(key)
	var p := String(d.get("portrait", ""))
	if p != "":
		return p
	var guess := "res://art/species/%s.png" % key
	if FileAccess.file_exists(ProjectSettings.globalize_path(guess)):
		return guess
	return ""


## 世界贴图路径（可能为空）
##
## 注意：世界贴图**跟着立绘的文件名走**，不跟 key 走。
## 因为一只精灵的编号（0001）和它的美术资源名（9001）可以不一样 ——
## 表里「立绘路径」填什么，就用那个文件名加 `_world`。
## 这样同一张立绘也能被多个编号复用，不用复制两份图。
static func world_path(key: String) -> String:
	for cand in world_candidates(key):
		if FileAccess.file_exists(ProjectSettings.globalize_path(cand)):
			return cand
	return ""


## 所有可能的世界贴图路径，按优先级。给 world_path 和诊断用。
static func world_candidates(key: String) -> Array:
	var out: Array = []
	var p := portrait_path(key)
	if p != "":
		# res://art/species/9001.png → res://art/species/9001_world.png
		var stem := p.get_basename()
		out.append(stem + "_world.png")
	# 兜底：按编号命名（没有立绘、或立绘就叫 <key>.png 时走这条）
	var by_key := "res://art/species/%s_world.png" % key
	if not (by_key in out):
		out.append(by_key)
	return out


# ---------------------------------------------------------------- 表现换算

static func element_color(el: String) -> Color:
	return ELEMENT_COLORS.get(el, Color("b0a89a"))


static func star_color(stars: int) -> Color:
	return STAR_COLORS.get(clampi(stars, 1, 5), Color("9a9a9a"))


static func stat_total(d: Dictionary) -> int:
	return int(d.get("hp", 0)) + int(d.get("atk", 0)) + int(d.get("def", 0)) \
		+ int(d.get("spa", 0)) + int(d.get("spd", 0)) + int(d.get("spe", 0))


static func star_text(stars: int) -> String:
	var n := clampi(stars, 1, 5)
	return "★".repeat(n) + "☆".repeat(5 - n)


## 速度种族值 → 移动速度倍率（0.65 ~ 1.6）
static func speed_mult(spe: int) -> float:
	return clampf(0.65 + float(spe) / 255.0 * 0.95, 0.65, 1.6)


## 战力换算锚点：金龙圣帝龟（六维全 255，合计 1530）战力 = 50000。
## 每点六维 ≈ 32.68 战力。导出器 common.py 里有一份同样的常量。
const POWER_ANCHOR_TOTAL := 1530
const POWER_ANCHOR_VALUE := 50000


## 取一只精灵的战力。
##
## 优先用表里填的 `battle_power`；表里没填（0 或缺失）就按六维推算，
## 保证「表里只填了六维」的精灵也有一个和金龙圣帝龟同尺度的战力，
## 不会出现「传说兽 5 万、普通兽 300」这种断崖。
static func power(d: Dictionary) -> int:
	var v := int(d.get("battle_power", 0))
	if v > 0:
		return v
	var total := stat_total(d)
	return int(round(float(total) * float(POWER_ANCHOR_VALUE) / float(POWER_ANCHOR_TOTAL)))


## 体型 → 世界内绘制高度（像素）。
##
## 注意：这是**显示高度**，和贴图分辨率无关 —— 贴图越大只会更清晰，不会更大。
##
## v3 改过一次曲线：原来是线性 `14 + size*2.6` 再乘体型倍率，
## 9.8 米的传说兽算出来 59px（约 3.7 格高），比木床还大一圈，挡住整片地图。
## v4 又调了一次：用户要求传说兽**再大 1.5 倍**（原来的 20.8px 太小，
## 站在营地里几乎看不清细节），所以系数从 2.8 提到 4.1、倍率软化从 0.35 提到 0.45。
##
## 当前曲线 `13 + 4.1*sqrt(size)`：
##   - 0.7 米 → 16.4px（约 1 格高，小体型仍然显小）
##   - 9.8 米 + 倍率 1.5 → 31.7px（约 2 格高，比改之前大 1.5 倍）
## 9..40 的硬夹是最后一道保险：以后表里填了 99 米也不会画出个屏幕大的东西。
static func draw_height(size: float, mult: float) -> float:
	var base := 13.0 + 4.1 * sqrt(maxf(size, 0.05))
	var m := clampf(mult, 0.5, 2.0)
	var mult_eff := 1.0 + (m - 1.0) * 0.45
	return clampf(base * mult_eff, 9.0, 40.0)
