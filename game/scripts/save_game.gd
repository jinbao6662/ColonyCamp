class_name SaveGame
extends RefCounted

## 存档系统。
##
## ## 设计目标
## 用户的原话是「如果我们后面要加很多属性、很多新玩法的话，这个存档也要兼容」。
## 这句话落到代码上就是三条硬要求：
##
## **一、老存档能被新代码读。**
## 存档带 `version`，加载时从存档版本一路迁移到 `VERSION`。
## 每一步迁移是一个小函数（`_m1_to_2` 之类），只做「把旧字段变成新字段」。
## 迁移函数一旦发布就**不要再改**，否则老玩家的存档会被迁移两次。
##
## **二、新字段不会让老代码炸。**
## 每个结构体都按「已知字段 + 未知字段」两部分读：
##   - 已知字段缺失 → 用默认值，不报错；
##   - 未知字段 → 原样收进 `_unknown`，**保存时再写回去**。
## 这样即使玩家用新版存了档再退回旧版，新版加的数据也不会被抹掉。
##
## **三、存档写一半崩了不能毁档。**
## 先写 `xxx.tmp`，fsync 之后 `os.replace` 原子改名；主档损坏时自动回退 `.bak`。
## 三条都失败才返回空字典，由调用方决定是否开新档。
##
## ## 文件布局
## ```
## user://saves/
##   slot1.json      主档
##   slot1.json.bak  上一次成功保存的备份
##   slot1.json.tmp  写入中的临时文件（正常不会留下）
## ```
## `user://` 在 Windows 上是 `%APPDATA%\Godot\app_userdata\ColonyCamp\`，
## 启动器里有「打开存档目录」按钮。

## **改这个数字之前先写迁移函数。** 见 `_MIGRATIONS`。
const VERSION := 1

const DIR := "user://saves"
const EXT := ".json"

## 版本号 → 迁移函数名。函数签名 `func(save: Dictionary) -> Dictionary`。
## 例：VERSION 升到 2 时，在这里加 `1: "_m1_to_2"`，然后写一个
## `static func _m1_to_2(s: Dictionary) -> Dictionary` 把 v1 的结构改成 v2。
const _MIGRATIONS := {
	# 1: "_m1_to_2",
}


# ---------------------------------------------------------------- 路径

static func dir_path() -> String:
	return ProjectSettings.globalize_path(DIR)


static func slot_path(slot: String) -> String:
	return DIR + "/" + _safe_slot(slot) + EXT


static func _safe_slot(slot: String) -> String:
	# 槽位名会拼进文件名，挡掉路径穿越和非法字符
	var out := ""
	for i in slot.length():
		var c := slot[i]
		if c in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
			out += "_"
		else:
			out += c
	out = out.strip_edges()
	return out if out != "" else "slot1"


# ---------------------------------------------------------------- 存

## 保存。payload 由 main.gd 组装，这里只负责版本号、校验和原子写。
## 返回 true 表示已经落盘。
static func save(slot: String, payload: Dictionary) -> bool:
	var data := payload.duplicate(true)
	data["version"] = VERSION
	data["saved_at"] = Time.get_datetime_string_from_system(false, true)
	data["engine"] = Engine.get_version_info().get("string", "")
	data["save_id"] = String(data.get("save_id", _new_id()))

	DirAccess.make_dir_recursive_absolute(dir_path())

	var text := JSON.stringify(data, "  ", false)
	var path := slot_path(slot)
	var tmp := path + ".tmp"

	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("SaveGame: 打不开临时文件 " + tmp)
		return false
	f.store_string(text)
	f.flush()
	f.close()

	# 主档先挪成 .bak，再把临时文件改名成主档。
	# 顺序反了会有一个瞬间「主档没了、备份也没了」。
	var ap := ProjectSettings.globalize_path(path)
	var bak := ap + ".bak"
	var had_old := FileAccess.file_exists(ap)
	if had_old:
		DirAccess.copy_absolute(ap, bak)

	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ap)
	if err != OK:
		push_error("SaveGame: 改名失败 %d" % err)
		return false
	# 第一次保存时没有「上一版」可当备份，那就把刚写好的这份也留一份 .bak。
	# 否则第一次存档之后主档一坏就彻底没得救。
	if not had_old:
		DirAccess.copy_absolute(ap, bak)
	return true


static func _new_id() -> String:
	return "%d-%d" % [Time.get_unix_time_from_system(), randi() % 100000]


# ---------------------------------------------------------------- 读

## 读取。返回空字典 = 没有存档 / 全部损坏。
## 顺序：主档 → .bak → 放弃。
static func load_slot(slot: String) -> Dictionary:
	var ap := ProjectSettings.globalize_path(slot_path(slot))
	var data := _read_one(ap)
	if data.is_empty():
		data = _read_one(ap + ".bak")
		if not data.is_empty():
			push_warning("SaveGame: 主档损坏，已回退到备份")
	if data.is_empty():
		return {}

	return _migrate(data)


static func _read_one(ap: String) -> Dictionary:
	if not FileAccess.file_exists(ap):
		return {}
	var f := FileAccess.open(ap, FileAccess.READ)
	if f == null:
		return {}
	var txt := f.get_as_text()
	f.close()
	if txt.strip_edges() == "":
		return {}
	var parsed = JSON.parse_string(txt)
	if not (parsed is Dictionary):
		push_warning("SaveGame: 存档不是合法 json: " + ap)
		return {}
	return parsed


## 从存档版本一路迁移到当前版本。迁移函数必须是纯函数（不改入参）。
static func _migrate(data: Dictionary) -> Dictionary:
	var v := int(data.get("version", 0))
	if v <= 0:
		# 没有版本号 = 远古存档。当作 v1 处理，交给后续迁移。
		v = 1
		data["version"] = 1
	if v > VERSION:
		# 存档来自更新版本的游戏。这里的东西我们读不懂，
		# 硬读会把不认识的字段当默认值，一保存就把新数据抹平。
		push_error("SaveGame: 存档版本 v%d 高于当前 v%d，拒绝加载（请升级游戏）" % [v, VERSION])
		return {}
	var guard := 0
	while v < VERSION:
		guard += 1
		if guard > 64:
			push_error("SaveGame: 迁移次数异常，放弃")
			return {}
		var fn_name = _MIGRATIONS.get(v, "")
		if String(fn_name) == "":
			# 没有对应迁移函数：说明这个版本号我们根本没见过。
			# 与其猜，不如报错，让玩家至少知道存档没被静默改坏。
			push_error("SaveGame: 缺少 v%d → v%d 的迁移函数" % [v, v + 1])
			return {}
		var callable := Callable(SaveGame, fn_name)
		if not callable.is_valid():
			push_error("SaveGame: 迁移函数 %s 不存在" % fn_name)
			return {}
		data = callable.call(data)
		v += 1
		data["version"] = v
	return data


# ---------------------------------------------------------------- 槽位管理

static func exists(slot: String) -> bool:
	return FileAccess.file_exists(ProjectSettings.globalize_path(slot_path(slot)))


## 列出所有槽位，带摘要（天数、精灵数、保存时间），给读档界面用。
static func list_slots() -> Array:
	var out: Array = []
	var d := DirAccess.open(DIR)
	if d == null:
		return out
	d.list_dir_begin()
	var fn := d.get_next()
	while fn != "":
		if not d.current_is_dir() and fn.ends_with(EXT):
			var slot := fn.substr(0, fn.length() - EXT.length())
			var info := peek(slot)
			if not info.is_empty():
				info["slot"] = slot
				out.append(info)
		fn = d.get_next()
	d.list_dir_end()
	out.sort_custom(func(a, b): return String(a.get("saved_at", "")) > String(b.get("saved_at", "")))
	return out


## 只读头部信息，不完整加载（读档界面用）。
static func peek(slot: String) -> Dictionary:
	var data := _read_one(ProjectSettings.globalize_path(slot_path(slot)))
	if data.is_empty():
		return {}
	var game: Dictionary = data.get("game", {})
	var partners: Array = data.get("partners", [])
	return {
		"saved_at": String(data.get("saved_at", "")),
		"version": int(data.get("version", 0)),
		"day": int(game.get("day", 1)),
		"time": String(game.get("time_text", "")),
		"partners": partners.size(),
		"built": int(game.get("stat_built", 0)),
	}


static func delete(slot: String) -> void:
	var ap := ProjectSettings.globalize_path(slot_path(slot))
	for p in [ap, ap + ".bak", ap + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


# ---------------------------------------------------------------- 未知字段

## 从 raw 里挑出 known 之外的键，收进 `_unknown`。
## 用法：`d = SaveGame.keep_unknown(d, raw, ["hp","atk"])`
static func keep_unknown(dst: Dictionary, raw: Dictionary, known: Array) -> Dictionary:
	var unk := {}
	var prev = dst.get("_unknown", {})
	if prev is Dictionary:
		unk = prev.duplicate()
	for k in raw.keys():
		if k in known:
			continue
		unk[k] = raw[k]
	if not unk.is_empty():
		dst["_unknown"] = unk
	return dst


## 把 `_unknown` 里的键摊回顶层（保存时用），让新版本写的字段原样传下去。
static func merge_unknown(d: Dictionary) -> Dictionary:
	var out := d.duplicate(true)
	var unk = out.get("_unknown", {})
	out.erase("_unknown")
	if unk is Dictionary:
		for k in unk.keys():
			if not out.has(k):
				out[k] = unk[k]
	return out


# ---------------------------------------------------------------- 类型转换
#
# JSON 没有 Vector2i，也没有 int/float 之分。这两个函数把边界收在一处，
# 免得每个模块都写一遍 `Vector2i(int(a[0]), int(a[1]))`。

static func v2i(v: Vector2i) -> Array:
	return [v.x, v.y]


static func to_v2i(v, fallback: Vector2i = Vector2i.ZERO) -> Vector2i:
	if v is Vector2i:
		return v
	if v is Array and v.size() >= 2:
		return Vector2i(int(v[0]), int(v[1]))
	return fallback


## 字典的键是 Vector2i 时（建筑表），json 里只能用字符串键。
static func v2i_key(c: Vector2i) -> String:
	return "%d,%d" % [c.x, c.y]


static func parse_v2i_key(s: String) -> Vector2i:
	var parts := s.split(",")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))
