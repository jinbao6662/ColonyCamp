class_name GameWorld
extends Node2D

## 世界渲染。地面烘焙成一张大图；装饰/建筑/伙伴都是 y-sort 的 Sprite2D。
## 所有精灵底边对齐所在格子的底边，水平居中 —— 这样树的根、人的脚都在格子上。

const TILE := 16

var terrain: Terrain
var grid: PathGrid

var _ground_tex: ImageTexture
var _ground_frames: Array[ImageTexture] = []

# 每格 -> 建筑 dict（同一建筑的所有格子指向同一个 dict）
var buildings: Dictionary = {}
var _build_nodes: Dictionary = {}    # 建筑原点 -> Sprite2D
var _decor_nodes: Dictionary = {}    # 装饰格 index -> Sprite2D

var _hl: Node2D
var _hl_cells: Array[Vector2i] = []
var _hl_ok := true

var water_frame := 0
var _water_t := 0.0
var _water_dirty := false
var _farm_t := 0.0


func setup(t: Terrain, g: PathGrid) -> void:
	terrain = t
	grid = g
	for f in 4:
		_bake_ground(f)
	_ground_tex = _ground_frames[0]
	_spawn_all_decor()
	_hl = Node2D.new()
	_hl.z_index = 200
	add_child(_hl)
	_hl.draw.connect(_draw_hl)


# ---------- 地面 ----------

func _bake_ground(frame: int) -> void:
	if _ground_frames.size() > frame and _ground_frames[frame] != null:
		_ground_tex = _ground_frames[frame]
		return
	var w := Terrain.W * TILE
	var h := Terrain.H * TILE
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in Terrain.H:
		for x in Terrain.W:
			var src := terrain.ground_image(x, y, frame)
			if src.get_size() != Vector2i(TILE, TILE):
				src = src.duplicate()
				src.resize(TILE, TILE, Image.INTERPOLATE_NEAREST)
			img.blit_rect(src, Rect2i(0, 0, TILE, TILE), Vector2i(x * TILE, y * TILE))
	_ground_tex = ImageTexture.create_from_image(img)
	while _ground_frames.size() <= frame:
		_ground_frames.append(null)
	_ground_frames[frame] = _ground_tex


func _draw() -> void:
	if _ground_tex:
		draw_texture_rect(_ground_tex, Rect2(0, 0, Terrain.W * TILE, Terrain.H * TILE), false)


func tick(delta: float) -> void:
	_water_t += delta
	var nf := int(_water_t / 0.42) % 4
	if nf != water_frame:
		water_frame = nf
		_ground_tex = _ground_frames[water_frame]
		queue_redraw()
	_grow_farms(delta)
	_regrow_decor(delta)


## 作物自己也会长（很慢），伙伴的照料只是加速。没有这一步，照料一次就熟一次，
## 田会变成无限产出的树果机器（实测 240 秒刷出 3000+ 树果）。
func _grow_farms(delta: float) -> void:
	_farm_t += delta
	if _farm_t < 1.0:
		return
	_farm_t = 0.0
	# 水井的 farm_boost：每口井 +50% 生长速度，多口叠加。
	# **每帧现算而不是缓存**：水井可能刚建好/刚拆掉，缓存就要额外维护失效逻辑，
	# 而 fx_total 只遍历一次建筑字典，这点开销远小于维护缓存的一致性成本。
	var boost := fx_total("farm_boost")
	var rate := 0.012 * (1.0 + maxf(0.0, boost))
	for c in buildings.keys():
		var b: Dictionary = buildings[c]
		if b["id"] != "farm" or b["cell"] != c or not bool(b.get("done", false)):
			continue
		var g := float(b.get("growth", 0.0))
		if g >= 1.0:
			continue
		g = minf(1.0, g + rate)
		b["growth"] = g
		refresh_building(c)


# ---------- 资源再生 ----------
#
# 被采掉的装饰不会永久消失：按格计时，到点原地长回来。
#
# 候选格的判据是「生成时这里该有装饰、现在却是 0」，也就是被采集过的格子。
# 这样**不需要往存档里加字段**：decor 的差分本来就会存，读档后扫一遍就能
# 把待再生列表重建出来（没长回来的格子，差分里就是 0）。
#
# 注意：建筑占住的格子不长回来 —— 否则树会长在床头。

const REGROW_MIN := 55.0
const REGROW_MAX := 150.0

var _regrow_t: Dictionary = {}      # 格索引 -> 剩余秒
var _regrow_scan_t := 0.0


func _regrow_decor(delta: float) -> void:
	if terrain == null:
		return
	_regrow_scan_t += delta
	if _regrow_scan_t >= 1.0:
		_regrow_scan_t = 0.0
		_scan_harvested()

	var changed := false
	for i in _regrow_t.keys():
		var left := float(_regrow_t[i]) - delta
		if left > 0.0:
			_regrow_t[i] = left
			continue
		_regrow_t.erase(i)
		if _try_regrow(int(i)):
			changed = true
	if changed:
		grid.rebuild(terrain, buildings)


## 扫一遍「本该有装饰、现在没有」的格子，塞进待再生队列。
## 每秒跑一次，3168 格的纯数组比较，开销可以忽略。
func _scan_harvested() -> void:
	var ref := Terrain._reference(terrain.seed_value)
	for i in terrain.decor.size():
		if terrain.decor[i] != 0 or ref.decor[i] == 0:
			continue
		if _regrow_t.has(i):
			continue
		var c := Vector2i(i % Terrain.W, i / Terrain.W)
		if buildings.has(c):
			continue
		_regrow_t[i] = randf_range(REGROW_MIN, REGROW_MAX)


func _try_regrow(i: int) -> bool:
	var x := i % Terrain.W
	var y := i / Terrain.W
	var c := Vector2i(x, y)
	if terrain.decor[i] != 0:
		return false
	if buildings.has(c):
		_regrow_t[i] = 20.0      # 被建筑占着，过会儿再试
		return false

	var ref := Terrain._reference(terrain.seed_value)
	var kind: int = ref.decor[i]
	# 树/灌木/石头按原样长回来；花草蘑菇这种小东西随便换一种，地面更有生气
	if not (kind in GameData.HARVESTABLE):
		kind = [4, 5, 6, 9, 10][randi() % 5]
	if not terrain._can_place_decor(x, y, kind):
		_regrow_t[i] = 8.0
		return false
	spawn_decor_at(c, kind)
	return true


# ---------- 装饰 ----------

func _spawn_all_decor() -> void:
	for y in Terrain.H:
		for x in Terrain.W:
			var d := terrain.decor[terrain.idx(x, y)]
			if d != 0:
				_spawn_decor_at(x, y, d)


## 地形被读档改过之后，把装饰节点和 terrain.decor 重新对齐。
## 只增删有差异的格子 —— 全量重建在 72x44 的地图上会卡一下。
func resync_decor() -> void:
	for y in Terrain.H:
		for x in Terrain.W:
			var i := terrain.idx(x, y)
			var want := terrain.decor[i]
			var has := _decor_nodes.has(i)
			if want == 0 and has:
				(_decor_nodes[i] as Node).queue_free()
				_decor_nodes.erase(i)
			elif want != 0 and not has:
				_spawn_decor_at(x, y, want)


func _spawn_decor_at(x: int, y: int, d: int) -> void:
	var info: Dictionary = GameData.DECOR_ART.get(d, {})
	if info.is_empty():
		return
	var a: Array = info["art"]
	var tex := Art.px_tex(Art.P_TILES + String(a[0]), a[1], a[2], a[3], a[4])
	var gw: int = info.get("w", 1)
	var gh: int = info.get("h", 1)
	# y-sort 用节点 y 作排序键：锚点放在**占地最下排**，这样站在树后面的人会被树挡住
	var holder := Node2D.new()
	holder.y_sort_enabled = true
	holder.position = Vector2(x * TILE, (y + gh - 1) * TILE)
	add_child(holder)

	# 影子：贴在格子底边的一条椭圆，给物件落地感
	var shadow := Sprite2D.new()
	shadow.texture = _blob_shadow(a[3], 7)
	shadow.centered = false
	shadow.modulate = Color(1, 1, 1, 0.22 if info.get("solid", false) else 0.12)
	shadow.position = Vector2((gw * TILE - a[3]) * 0.5 + a[3] * 0.12, TILE - a[4] + 4)
	holder.add_child(shadow)

	var sp := Sprite2D.new()
	sp.texture = tex
	sp.centered = false
	# 底边贴最下排格底边，水平居中于 gw 格
	sp.position = Vector2((gw * TILE - a[3]) * 0.5, TILE - a[4])
	holder.add_child(sp)
	_decor_nodes[terrain.idx(x, y)] = holder


static var _shadow_cache: Dictionary = {}


static func _blob_shadow(w: int, h: int) -> ImageTexture:
	var key := "%d|%d" % [w, h]
	if _shadow_cache.has(key):
		return _shadow_cache[key]
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var dx := (float(x) - float(w - 1) * 0.5) / (float(w) * 0.5)
			var dy := (float(y) - float(h - 1) * 0.5) / (float(h) * 0.5)
			var d := dx * dx + dy * dy
			var a := clampf(1.0 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(0.03, 0.06, 0.02, a))
	var t := ImageTexture.create_from_image(img)
	_shadow_cache[key] = t
	return t


func refresh_decor_after_harvest(cell: Vector2i) -> void:
	var idx := terrain.idx(cell.x, cell.y)
	if _decor_nodes.has(idx):
		(_decor_nodes[idx] as Node).queue_free()
		_decor_nodes.erase(idx)


func spawn_decor_at(cell: Vector2i, which: int) -> void:
	refresh_decor_after_harvest(cell)
	terrain.decor[terrain.idx(cell.x, cell.y)] = which
	_spawn_decor_at(cell.x, cell.y, which)


# ---------- 建筑 ----------

func can_place(id: String, cell: Vector2i) -> bool:
	var def: Dictionary = GameData.BUILD_DEFS.get(id, {})
	if def.is_empty():
		return false
	var size: Vector2i = def["size"]
	for dy in size.y:
		for dx in size.x:
			var c := cell + Vector2i(dx, dy)
			if not terrain.in_bounds(c.x, c.y):
				return false
			if buildings.has(c):
				return false
			if not terrain.is_ground_walkable(c.x, c.y):
				return false
			if terrain.decor[terrain.idx(c.x, c.y)] != 0:
				return false
			# 田不能建在水边格（简化：只检查不是水）
	return true


func place_building(id: String, cell: Vector2i, instant: bool = false,
		owner_id: String = "") -> Dictionary:
	if not can_place(id, cell):
		return {}
	var def: Dictionary = GameData.BUILD_DEFS.get(id, {})
	var size: Vector2i = def["size"]
	var b := {
		"id": id,
		"cell": cell,
		"size": size,
		"done": instant,
		"work_left": 0.0 if instant else float(5 + size.x * size.y * 3),
		"hp": 100.0,
		"growth": 0.0,
		# 木桌的烹饪进度（0~1）。放 0 起步，被动 tick 会自己推。
		"cook": 0.0,
		# v3：归属。空字符串 = 公共设施（谁都能用）；有值 = 只有该伙伴能用。
		# 这是需求「每个建造物都可以分配给某只宝可梦」的落点。
		"owner": owner_id,
	}
	for dy in size.y:
		for dx in size.x:
			buildings[cell + Vector2i(dx, dy)] = b
	_spawn_building_visual(b)
	grid.rebuild(terrain, buildings)
	return b


func _spawn_building_visual(b: Dictionary) -> void:
	var origin: Vector2i = b["cell"]
	if _build_nodes.has(origin):
		(_build_nodes[origin] as Node).queue_free()
		_build_nodes.erase(origin)

	var size: Vector2i = b["size"]
	var node := Node2D.new()
	# y-sort 锚点放在占地最下排
	node.position = Vector2(origin.x * TILE, (origin.y + size.y - 1) * TILE)
	node.y_sort_enabled = true
	add_child(node)

	if b["id"] == "farm":
		_build_farm_visual(node, b, size)
	elif b["id"] == "table":
		_build_table_visual(node, b, size)
	elif b["id"] == "incubator":
		_build_incubator_visual(node, b, size)
	elif b["id"] == "breeder":
		_build_breeder_visual(node, b, size)
	elif b["id"] == "shop":
		_build_shop_visual(node, b, size)
	elif b["id"] == "arena":
		_build_arena_visual(node, b, size)
	elif b["id"] == "brazier":
		_build_brazier_visual(node, b, size)
	elif b["id"] == "well":
		_build_well_visual(node, b, size)
	elif b["id"] == "big_chest":
		_build_big_chest_visual(node, b, size)
	elif b["id"] == "gym":
		_build_gym_visual(node, b, size)
	else:
		var def: Dictionary = GameData.BUILD_DEFS.get(b["id"], {})
		var a: Array = def.get("art", [])
		if a.is_empty():
			return
		var sp := Sprite2D.new()
		sp.texture = Art.px_tex(Art.P_TILES + String(a[0]), a[1], a[2], a[3], a[4])
		sp.centered = false
		sp.position = Vector2((size.x * TILE - a[3]) * 0.5, TILE - a[4])
		if not b["done"]:
			sp.modulate = Color(1, 1, 1, 0.5)
		node.add_child(sp)

	# 归属标记：有小主人的建筑头顶挂一个小色点（颜色 = 该伙伴属性色）
	if String(b.get("owner", "")) != "":
		_add_owner_mark(node, b, size)

	_build_nodes[origin] = node


## 归属标记：建筑右上角一个小菱形，颜色取自主人属性。
## 为什么画在头顶而不是脚下：脚下会和其他建筑/装饰重叠，头顶永远看得见。
func _add_owner_mark(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var owner_key := String(b.get("owner", ""))
	if owner_key == "":
		return
	var col := Color("d8a24a")
	if Species.has(owner_key):
		col = Species.element_color(String(Species.get_field(owner_key, "element", "木")))
	var mark := Node2D.new()
	mark.name = "owner_mark"
	mark.position = Vector2(size.x * TILE - 5, -(size.y - 1) * TILE - 5)
	node.add_child(mark)
	var dot := Sprite2D.new()
	dot.texture = _diamond_tex(col)
	dot.centered = true
	mark.add_child(dot)


static var _diamond_cache: Dictionary = {}


static func _diamond_tex(col: Color) -> ImageTexture:
	var key := col.to_html(false)
	if _diamond_cache.has(key):
		return _diamond_cache[key]
	var n := 9
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	var c := float(n - 1) * 0.5
	for y in n:
		for x in n:
			var d := absf(float(x) - c) + absf(float(y) - c)
			if d > c - 0.5:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
			elif d > c - 2.0:
				img.set_pixel(x, y, Color(0.10, 0.09, 0.08, 0.95))
			else:
				img.set_pixel(x, y, col)
	var t := ImageTexture.create_from_image(img)
	_diamond_cache[key] = t
	return t


## 孵化器：石台 + 玻璃罩 + 里面滚动的蛋。
func _build_incubator_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var root := Node2D.new()
	root.position = Vector2(0, -(size.y - 1) * TILE)
	node.add_child(root)
	for dy in size.y:
		for dx in size.x:
			var sp := Sprite2D.new()
			sp.texture = _stone_pad_tex(dx, dy, size)
			sp.centered = false
			sp.position = Vector2(dx * TILE, dy * TILE)
			root.add_child(sp)
	# 玻璃罩：一个半透明圆顶
	var dome := Sprite2D.new()
	dome.name = "dome"
	dome.texture = _dome_tex()
	dome.centered = false
	dome.position = Vector2((size.x * TILE - 28) * 0.5, TILE * size.y - 30)
	root.add_child(dome)
	# 蛋
	var egg := Sprite2D.new()
	egg.name = "egg"
	egg.texture = _egg_tex()
	egg.centered = true
	egg.position = Vector2(size.x * TILE * 0.5, TILE * size.y - 9)
	root.add_child(egg)
	if not b["done"]:
		root.modulate = Color(1, 1, 1, 0.5)
	_update_incubator_visual(node, b, size)


## 繁殖基地：心形围栏 + 两张小垫子。
func _build_breeder_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var root := Node2D.new()
	root.position = Vector2(0, -(size.y - 1) * TILE)
	node.add_child(root)
	for dy in size.y:
		for dx in size.x:
			var sp := Sprite2D.new()
			sp.texture = _nest_tex(dx, dy, size)
			sp.centered = false
			sp.position = Vector2(dx * TILE, dy * TILE)
			root.add_child(sp)
	var heart := Sprite2D.new()
	heart.name = "heart"
	heart.texture = _heart_tex()
	heart.centered = true
	heart.position = Vector2(size.x * TILE * 0.5, TILE * size.y * 0.5)
	root.add_child(heart)
	if not b["done"]:
		root.modulate = Color(1, 1, 1, 0.5)


func _update_incubator_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var egg := node.get_node_or_null("egg") as Sprite2D
	if egg == null:
		return
	var p := float(b.get("hatch", 0.0))
	# 孵化进度：蛋轻微上下浮动 + 亮度提升
	var bob := sin(float(Time.get_ticks_msec()) * 0.004) * (0.6 + p * 1.8)
	egg.position.y = TILE * size.y - 9 + bob
	egg.modulate = Color(1, 1, 1, 0.35).lerp(Color(1, 1, 1, 1), clampf(p * 2.0, 0.0, 1.0))


static var _pad_cache: Dictionary = {}


# ---------------- 第二批建筑的自绘视觉 ----------------
#
# 这一批全部自绘，不用图集。原因有两个：
#   1. Sprout Lands 的图集里没有「战斗场 / 道馆 / 水井」这类东西，硬凑只会四不像；
#   2. 自绘的尺寸可以按占地精确控制 —— 图集里能用的房子有 73px 高（4.5 格），
#      摆进营地比伙伴高四倍，像一栋楼压在地上。
#
# 统一约定：**所有子节点都挂在 root 上，root 上移 (size.y-1) 格**，
# 这样坐标原点就是占地的左上角，和 `_build_farm_visual` 一致。

## 木纹/条纹贴图（遮阳篷、旗子都用它）。
static func _stripe_tex(w: int, h: int, a: Color, b: Color, step: int) -> ImageTexture:
	var key := "stripe|%d|%d|%s|%s|%d" % [w, h, a.to_html(false), b.to_html(false), step]
	if _misc_cache.has(key):
		return _misc_cache[key]
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			img.set_pixel(x, y, a if (x / step) % 2 == 0 else b)
	var t := ImageTexture.create_from_image(img)
	_misc_cache[key] = t
	return t


## 沙地：浅黄底 + 深浅颗粒。战斗场的地面。
static func _sand_tex(w: int, h: int) -> ImageTexture:
	var key := "sand|%d|%d" % [w, h]
	if _misc_cache.has(key):
		return _misc_cache[key]
	var base := Color(0.82, 0.74, 0.55)
	var dark := Color(0.70, 0.61, 0.43)
	var light := Color(0.91, 0.85, 0.68)
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var c := base
			var n := (x * 17 + y * 31) % 23
			if n == 0:
				c = dark
			elif n == 5:
				c = light
			# 边缘压暗一圈，让沙地有厚度
			if x == 0 or y == 0 or x == w - 1 or y == h - 1:
				c = dark.darkened(0.08)
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_misc_cache[key] = t
	return t


## 火苗：11×13，外焰橙、内焰黄。火盆和道馆火把共用。
static func _flame_tex() -> ImageTexture:
	if _misc_cache.has("flame"):
		return _misc_cache["flame"]
	var w := 11
	var h := 13
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var u := (float(x) - float(w - 1) * 0.5) / (float(w) * 0.5)
			# 上尖下宽的泪滴形：v 从 0（底）到 1（顶），半宽随 v 收窄
			var v := 1.0 - float(y) / float(h - 1)
			var half := 1.0 - pow(v, 1.6)
			if absf(u) > half:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			var c := Color(0.95, 0.55, 0.18)
			if absf(u) < half * 0.55 and v < 0.72:
				c = Color(1.0, 0.86, 0.36)
			if v < 0.16:
				c = Color(0.86, 0.36, 0.14)
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_misc_cache["flame"] = t
	return t


## 水面：深蓝底 + 两道亮波纹。水井的井口。
static func _well_water_tex() -> ImageTexture:
	if _misc_cache.has("well_water"):
		return _misc_cache["well_water"]
	var w := 14
	var h := 8
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var c := Color(0.20, 0.34, 0.46)
			if (x + y * 2) % 7 == 0:
				c = Color(0.38, 0.56, 0.68)
			# 椭圆遮罩，四角透明
			var u := (float(x) - float(w - 1) * 0.5) / (float(w) * 0.5)
			var v := (float(y) - float(h - 1) * 0.5) / (float(h) * 0.5)
			if u * u + v * v > 1.0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_misc_cache["well_water"] = t
	return t


## 商铺：木柜台 + 条纹遮阳篷 + 小招牌。2×2。
##
## 为什么是摊位而不是房子：定位是「随时能买卖的小店」，
## 摊位一眼就能看懂「这里有东西卖」，而房子会让人以为能进去。
func _build_shop_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var root := Node2D.new()
	root.position = Vector2(0, -(size.y - 1) * TILE)
	node.add_child(root)
	var w := size.x * TILE
	var h := size.y * TILE

	# 地面：踩实的土色台子，比周围草地低一档亮度
	var pad := ColorRect.new()
	pad.color = Color(0.55, 0.47, 0.36)
	pad.position = Vector2(1, h - 8)
	pad.size = Vector2(w - 2, 8)
	root.add_child(pad)

	# 柜台：两块木板 + 一条深色台面
	var body := ColorRect.new()
	body.color = Color(0.66, 0.47, 0.30)
	body.position = Vector2(3, h - 18)
	body.size = Vector2(w - 6, 10)
	root.add_child(body)
	var top := ColorRect.new()
	top.color = Color(0.78, 0.60, 0.40)
	top.position = Vector2(2, h - 20)
	top.size = Vector2(w - 4, 3)
	root.add_child(top)

	# 遮阳篷：红白条纹，斜挂在柜台后面
	var awn := Sprite2D.new()
	awn.texture = _stripe_tex(w - 4, 8, Color(0.82, 0.32, 0.28), Color(0.94, 0.91, 0.84), 4)
	awn.centered = false
	awn.position = Vector2(2, h - 30)
	root.add_child(awn)
	# 篷檐的深色边
	var hem := ColorRect.new()
	hem.color = Color(0.45, 0.20, 0.18)
	hem.position = Vector2(2, h - 22)
	hem.size = Vector2(w - 4, 2)
	root.add_child(hem)

	# 两根支撑柱
	for px in [3, w - 5]:
		var post := ColorRect.new()
		post.color = Color(0.48, 0.34, 0.22)
		post.position = Vector2(px, h - 30)
		post.size = Vector2(2, 12)
		root.add_child(post)

	# 招牌：柜台上立一块小牌
	var sign_bg := ColorRect.new()
	sign_bg.color = Color(0.86, 0.80, 0.66)
	sign_bg.position = Vector2(w * 0.5 - 6, h - 27)
	sign_bg.size = Vector2(12, 6)
	root.add_child(sign_bg)
	var sign_edge := ColorRect.new()
	sign_edge.color = Color(0.52, 0.38, 0.24)
	sign_edge.position = Vector2(w * 0.5 - 6, h - 27)
	sign_edge.size = Vector2(12, 1)
	root.add_child(sign_edge)

	# 营业灯：挂在篷檐右端。`_update_shop_visual` 按昼夜调亮度，
	# 没完工时整个 root 半透明，灯也一起暗下去。
	var lamp := Sprite2D.new()
	lamp.name = "lamp"
	lamp.texture = _diamond_tex(Color(0.98, 0.86, 0.44))
	lamp.centered = true
	lamp.position = Vector2(w - 6, h - 20)
	root.add_child(lamp)

	if not b["done"]:
		root.modulate = Color(1, 1, 1, 0.5)
	_update_shop_visual(node, b, size)


## 商铺头顶的「营业中」小灯：已完工才亮。
##
## **不能在这里读 `Game.hour` 做「夜里更亮」**：world.gd 刻意零引用 Game
## （依赖方向是 Main → World 单向，见 main.gd `_tick_cooking` 的注释）。
## 昼夜变暗已经由 Main 的 CanvasModulate 统一处理，灯只要「亮着」就够了。
func _update_shop_visual(node: Node2D, b: Dictionary, _size: Vector2i) -> void:
	var lamp := node.get_node_or_null("lamp") as Sprite2D
	if lamp == null:
		return
	lamp.visible = bool(b.get("done", false))


## 战斗场：沙地 + 四角绳桩 + 两面旗。3×3。
func _build_arena_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var root := Node2D.new()
	root.position = Vector2(0, -(size.y - 1) * TILE)
	node.add_child(root)
	var w := size.x * TILE
	var h := size.y * TILE

	var sand := Sprite2D.new()
	sand.texture = _sand_tex(w, h)
	sand.centered = false
	root.add_child(sand)

	# 四角绳桩：深色木桩 + 一格绳
	var corners := [Vector2(2, 2), Vector2(w - 4, 2), Vector2(2, h - 6), Vector2(w - 4, h - 6)]
	for c in corners:
		var post := ColorRect.new()
		post.color = Color(0.42, 0.30, 0.20)
		post.position = c
		post.size = Vector2(2, 6)
		root.add_child(post)
	# 绳：上下两条横线
	for ry in [3, h - 5]:
		var rope := ColorRect.new()
		rope.color = Color(0.72, 0.64, 0.46)
		rope.position = Vector2(3, ry)
		rope.size = Vector2(w - 6, 1)
		root.add_child(rope)

	# 场地中央的圆圈：白灰细线，标出「站这里打」
	var ring := _arena_ring_tex()
	var rs := Sprite2D.new()
	rs.texture = ring
	rs.centered = true
	rs.position = Vector2(w * 0.5, h * 0.5)
	root.add_child(rs)

	# 两面旗：金 / 红，挂在左右桩上
	for i in 2:
		var flag := Sprite2D.new()
		var col := Color(0.85, 0.66, 0.24) if i == 0 else Color(0.74, 0.28, 0.26)
		flag.texture = _stripe_tex(6, 8, col, col.darkened(0.25), 3)
		flag.centered = false
		flag.position = Vector2(3 if i == 0 else w - 9, 4)
		root.add_child(flag)

	if not b["done"]:
		root.modulate = Color(1, 1, 1, 0.5)


## 战斗场中央的圆圈（虚线，避免像靶子）。
static func _arena_ring_tex() -> ImageTexture:
	if _misc_cache.has("arena_ring"):
		return _misc_cache["arena_ring"]
	var n := 20
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	var c := float(n - 1) * 0.5
	for y in n:
		for x in n:
			var d := Vector2(float(x) - c, (float(y) - c) * 1.0).length()
			# 只在半径 8.0~9.0 之间画，再按角度打虚线
			if d < 8.0 or d > 9.0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			var ang := atan2(float(y) - c, float(x) - c)
			if int((ang + PI) / (PI / 8.0)) % 2 == 0:
				img.set_pixel(x, y, Color(0.96, 0.94, 0.86, 0.85))
			else:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	var t := ImageTexture.create_from_image(img)
	_misc_cache["arena_ring"] = t
	return t


## 火盆：铁盆 + 三条腿 + 跳动的火苗。1×1。
##
## 火苗用 `_tick_flame` 每帧上下抖一点 —— 静态的火看着像贴纸。
func _build_brazier_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var root := Node2D.new()
	root.position = Vector2(0, -(size.y - 1) * TILE)
	node.add_child(root)
	var h := size.y * TILE

	# 三条腿
	for lx in [3, 7, 11]:
		var leg := ColorRect.new()
		leg.color = Color(0.30, 0.28, 0.26)
		leg.position = Vector2(lx, h - 5)
		leg.size = Vector2(1, 4)
		root.add_child(leg)
	# 铁盆：上宽下窄，用三行不同宽度拼
	var bowl_rows := [[1, 12], [2, 10], [3, 8]]
	for r in bowl_rows:
		var row := ColorRect.new()
		row.color = Color(0.36, 0.33, 0.31)
		row.position = Vector2(int(r[0]) + 1, h - 10 + bowl_rows.find(r) * 2)
		row.size = Vector2(int(r[1]), 2)
		root.add_child(row)
	# 盆口一圈亮边
	var rim := ColorRect.new()
	rim.color = Color(0.50, 0.46, 0.43)
	rim.position = Vector2(2, h - 11)
	rim.size = Vector2(12, 1)
	root.add_child(rim)

	var flame := Sprite2D.new()
	flame.name = "flame"
	flame.texture = _flame_tex()
	flame.centered = false
	flame.position = Vector2(2, h - 22)
	root.add_child(flame)

	if not b["done"]:
		root.modulate = Color(1, 1, 1, 0.5)


## 水井：石圈 + 井水 + 木架 + 小顶棚。2×2。
func _build_well_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var root := Node2D.new()
	root.position = Vector2(0, -(size.y - 1) * TILE)
	node.add_child(root)
	var w := size.x * TILE
	var h := size.y * TILE

	# 石圈：两圈砖，外深内浅
	var outer := ColorRect.new()
	outer.color = Color(0.56, 0.57, 0.58)
	outer.position = Vector2(w * 0.5 - 12, h - 14)
	outer.size = Vector2(24, 12)
	root.add_child(outer)
	var inner := ColorRect.new()
	inner.color = Color(0.70, 0.71, 0.72)
	inner.position = Vector2(w * 0.5 - 11, h - 13)
	inner.size = Vector2(22, 10)
	root.add_child(inner)
	# 井水
	var water := Sprite2D.new()
	water.texture = _well_water_tex()
	water.centered = true
	water.position = Vector2(w * 0.5, h - 8)
	root.add_child(water)
	# 砖缝
	for bx in [4, 9, 14, 19]:
		var seam := ColorRect.new()
		seam.color = Color(0.48, 0.49, 0.50)
		seam.position = Vector2(w * 0.5 - 12 + bx, h - 13)
		seam.size = Vector2(1, 10)
		root.add_child(seam)

	# 木架：两根立柱
	for px in [w * 0.5 - 13, w * 0.5 + 11]:
		var post := ColorRect.new()
		post.color = Color(0.52, 0.37, 0.24)
		post.position = Vector2(px, h - 30)
		post.size = Vector2(2, 18)
		root.add_child(post)
	# 顶棚：双坡
	var roof_l := ColorRect.new()
	roof_l.color = Color(0.70, 0.35, 0.30)
	roof_l.position = Vector2(w * 0.5 - 15, h - 33)
	roof_l.size = Vector2(15, 4)
	root.add_child(roof_l)
	var roof_r := ColorRect.new()
	roof_r.color = Color(0.70, 0.35, 0.30)
	roof_r.position = Vector2(w * 0.5, h - 33)
	roof_r.size = Vector2(15, 4)
	root.add_child(roof_r)
	# 横梁 + 吊桶
	var beam := ColorRect.new()
	beam.color = Color(0.46, 0.32, 0.20)
	beam.position = Vector2(w * 0.5 - 13, h - 28)
	beam.size = Vector2(26, 1)
	root.add_child(beam)
	var rope := ColorRect.new()
	rope.color = Color(0.80, 0.76, 0.62)
	rope.position = Vector2(w * 0.5, h - 27)
	rope.size = Vector2(1, 5)
	root.add_child(rope)
	var bucket := ColorRect.new()
	bucket.color = Color(0.58, 0.44, 0.30)
	bucket.position = Vector2(w * 0.5 - 2, h - 22)
	bucket.size = Vector2(5, 4)
	root.add_child(bucket)

	if not b["done"]:
		root.modulate = Color(1, 1, 1, 0.5)


## 大仓库：把图集里的小箱子放大两倍 —— 视觉上「和储物箱是同一类东西，但更大」。
##
## 为什么用放大而不是另画一个：玩家必须一眼认出「这也是箱子」，
## 放大两倍既保留了辨识度，又直观表达了「容量更大」。
func _build_big_chest_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var sp := Sprite2D.new()
	sp.texture = Art.px_tex(Art.P_TILES + "Chest.png", 16, 18, 16, 14)
	sp.centered = false
	sp.scale = Vector2(2.0, 2.0)
	sp.position = Vector2((size.x * TILE - 32) * 0.5, TILE - 28)
	if not b["done"]:
		sp.modulate = Color(1, 1, 1, 0.5)
	node.add_child(sp)
	# 盖子上压一排金边，强调「这是高级箱子」
	var trim := ColorRect.new()
	trim.color = Color(0.94, 0.78, 0.34)
	trim.position = Vector2((size.x * TILE - 32) * 0.5 + 4, TILE - 28 + 2)
	trim.size = Vector2(24, 1)
	node.add_child(trim)


## 道馆：石台 + 双层瓦顶 + 门 + 属性旗。3×3。
func _build_gym_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var root := Node2D.new()
	root.position = Vector2(0, -(size.y - 1) * TILE)
	node.add_child(root)
	var w := size.x * TILE
	var h := size.y * TILE

	# 石台：整块占地
	for dy in size.y:
		for dx in size.x:
			var sp := Sprite2D.new()
			sp.texture = _stone_pad_tex(dx, dy, size)
			sp.centered = false
			sp.position = Vector2(dx * TILE, dy * TILE)
			root.add_child(sp)

	# 墙体：木色，从石台往上两层
	var wall := ColorRect.new()
	wall.color = Color(0.58, 0.42, 0.28)
	wall.position = Vector2(6, h - 30)
	wall.size = Vector2(w - 12, 16)
	root.add_child(wall)
	# 门
	var door := ColorRect.new()
	door.color = Color(0.28, 0.20, 0.14)
	door.position = Vector2(w * 0.5 - 5, h - 22)
	door.size = Vector2(10, 12)
	root.add_child(door)
	# 门上的横楣
	var lintel := ColorRect.new()
	lintel.color = Color(0.78, 0.62, 0.36)
	lintel.position = Vector2(w * 0.5 - 8, h - 24)
	lintel.size = Vector2(16, 2)
	root.add_child(lintel)

	# 双层瓦顶：下宽上窄，颜色偏红
	var eave := ColorRect.new()
	eave.color = Color(0.66, 0.30, 0.26)
	eave.position = Vector2(2, h - 34)
	eave.size = Vector2(w - 4, 5)
	root.add_child(eave)
	var ridge := ColorRect.new()
	ridge.color = Color(0.78, 0.38, 0.32)
	ridge.position = Vector2(7, h - 39)
	ridge.size = Vector2(w - 14, 5)
	root.add_child(ridge)
	var peak := ColorRect.new()
	peak.color = Color(0.86, 0.48, 0.40)
	peak.position = Vector2(w * 0.5 - 6, h - 42)
	peak.size = Vector2(12, 3)
	root.add_child(peak)
	# 屋脊上的小圆珠
	var orb := Sprite2D.new()
	orb.texture = _diamond_tex(Color(0.96, 0.84, 0.42))
	orb.centered = true
	orb.position = Vector2(w * 0.5, h - 44)
	root.add_child(orb)

	# 两侧属性旗：颜色取自道馆的挑战属性（存在 b["gym_element"]，默认金）。
	# `Species.element_color` 对未知属性有兜底色，所以这里不用先判断 Species.has。
	var el := String(b.get("gym_element", "金"))
	var fcol := Species.element_color(el)
	for i in 2:
		var fx: float = 4.0 if i == 0 else w - 10.0
		var pole := ColorRect.new()
		pole.color = Color(0.42, 0.30, 0.20)
		pole.position = Vector2(fx, h - 34)
		pole.size = Vector2(1, 12)
		root.add_child(pole)
		var flag := Sprite2D.new()
		flag.texture = _stripe_tex(6, 7, fcol, fcol.darkened(0.28), 3)
		flag.centered = false
		flag.position = Vector2(fx + 1, h - 33)
		root.add_child(flag)

	if not b["done"]:
		root.modulate = Color(1, 1, 1, 0.5)


static func _stone_pad_tex(dx: int, dy: int, size: Vector2i) -> ImageTexture:
	var key := "stone|%d|%d|%d|%d" % [dx, dy, size.x, size.y]
	if _pad_cache.has(key):
		return _pad_cache[key]
	var base := Color(0.62, 0.63, 0.64)
	var dark := Color(0.44, 0.45, 0.47)
	var light := Color(0.76, 0.77, 0.78)
	var img := Image.create_empty(TILE, TILE, false, Image.FORMAT_RGBA8)
	for y in TILE:
		for x in TILE:
			var c := base
			# 砖缝：每 8 格一条
			if (x + (0 if dy % 2 == 0 else 4)) % 8 == 0 or y % 8 == 0:
				c = dark
			elif (x * 5 + y * 3 + dx * 11 + dy * 7) % 29 == 0:
				c = light
			img.set_pixel(x, y, c)
	for i in TILE:
		if dy == 0:
			img.set_pixel(i, 0, dark.darkened(0.15))
		if dy == size.y - 1:
			img.set_pixel(i, TILE - 1, dark.darkened(0.15))
		if dx == 0:
			img.set_pixel(0, i, dark.darkened(0.15))
		if dx == size.x - 1:
			img.set_pixel(TILE - 1, i, dark.darkened(0.15))
	var t := ImageTexture.create_from_image(img)
	_pad_cache[key] = t
	return t


static func _nest_tex(dx: int, dy: int, size: Vector2i) -> ImageTexture:
	var key := "nest|%d|%d|%d|%d" % [dx, dy, size.x, size.y]
	if _pad_cache.has(key):
		return _pad_cache[key]
	var base := Color(0.55, 0.42, 0.32)
	var dark := Color(0.40, 0.30, 0.22)
	var light := Color(0.68, 0.55, 0.42)
	var img := Image.create_empty(TILE, TILE, false, Image.FORMAT_RGBA8)
	for y in TILE:
		for x in TILE:
			# 稻草纹理：斜向条纹
			var c := base
			if (x + y) % 6 == 0:
				c = light
			elif (x - y + 64) % 9 == 0:
				c = dark
			elif (x * 13 + y * 7 + dx * 5 + dy * 3) % 37 == 0:
				c = dark
			img.set_pixel(x, y, c)
	for i in TILE:
		if dy == 0:
			img.set_pixel(i, 0, dark.darkened(0.2))
		if dy == size.y - 1:
			img.set_pixel(i, TILE - 1, dark.darkened(0.2))
		if dx == 0:
			img.set_pixel(0, i, dark.darkened(0.2))
		if dx == size.x - 1:
			img.set_pixel(TILE - 1, i, dark.darkened(0.2))
	var t := ImageTexture.create_from_image(img)
	_pad_cache[key] = t
	return t


static var _misc_cache: Dictionary = {}


static func _dome_tex() -> ImageTexture:
	if _misc_cache.has("dome"):
		return _misc_cache["dome"]
	var w := 28
	var h := 30
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var dx := (float(x) - float(w - 1) * 0.5) / (float(w) * 0.5)
			var dy := (float(y) - float(h - 1)) / float(h)
			var d := dx * dx + dy * dy * 0.55
			if d > 1.0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			# 玻璃：边缘亮、内部几乎透明，加一条高光
			var a := 0.10 + (1.0 - d) * 0.10
			var hi := clampf(1.0 - absf(dx + 0.45) * 4.0, 0.0, 1.0) * clampf(1.0 - dy * 1.4, 0.0, 1.0)
			var c := Color(0.72, 0.86, 0.92, a + hi * 0.35)
			if d > 0.86:
				c = Color(0.62, 0.78, 0.86, 0.55)
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_misc_cache["dome"] = t
	return t


static func _egg_tex() -> ImageTexture:
	if _misc_cache.has("egg"):
		return _misc_cache["egg"]
	var w := 13
	var h := 16
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var cx := float(w - 1) * 0.5
	var cy := float(h - 1) * 0.5
	for y in h:
		for x in w:
			# 蛋形：上半窄、下半宽
			var ny := (float(y) - cy) / (float(h) * 0.5)
			var rx := 0.72 + ny * 0.16
			var dxn := (float(x) - cx) / (float(w) * 0.5 * rx)
			if dxn * dxn + ny * ny > 1.0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			var c := Color(0.95, 0.91, 0.80)
			# 斑点
			if (x * 7 + y * 11) % 17 == 0:
				c = Color(0.86, 0.72, 0.58)
			# 底部阴影
			if ny > 0.55:
				c = c.darkened((ny - 0.55) * 0.5)
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_misc_cache["egg"] = t
	return t


static func _heart_tex() -> ImageTexture:
	if _misc_cache.has("heart"):
		return _misc_cache["heart"]
	var n := 11
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var u := (float(x) - float(n - 1) * 0.5) / (float(n) * 0.5)
			var v := (float(y) - float(n - 1) * 0.5) / (float(n) * 0.5)
			# 心形隐函数
			var f := pow(u * u + v * v - 1.0, 3.0) - u * u * v * v * v
			if f > 0.0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
			else:
				var c := Color(0.85, 0.36, 0.42)
				if f > -0.35:
					c = Color(0.62, 0.22, 0.28)
				img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_misc_cache["heart"] = t
	return t



func _build_farm_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	# 田的土块铺满整个占地，所以整体上移 (size.y-1) 格回到左上角
	var soil_root := Node2D.new()
	soil_root.position = Vector2(0, -(size.y - 1) * TILE)
	node.add_child(soil_root)
	for dy in size.y:
		for dx in size.x:
			var sp := Sprite2D.new()
			sp.name = "soil_%d_%d" % [dx, dy]
			sp.texture = _soil_tex(dx, dy, size)
			sp.centered = false
			sp.position = Vector2(dx * TILE, dy * TILE)
			soil_root.add_child(sp)
	var crop := Sprite2D.new()
	crop.name = "crop"
	crop.centered = false
	node.add_child(crop)
	_update_farm_crop(node, b, size)


## 木桌：原图 + 头顶一条进度条，表示「这一轮烹饪攒到哪了」。
##
## 为什么用进度条而不是改桌子贴图：木桌只有一张 14×14 的图，
## 做不出「半成品」的中间态；而进度条对玩家来说更直接 ——
## 一眼就能看出「它在动，只是还没好」，不会误以为坏了。
func _build_table_visual(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var def: Dictionary = GameData.BUILD_DEFS.get("table", {})
	var a: Array = def.get("art", [])
	if not a.is_empty():
		var sp := Sprite2D.new()
		sp.texture = Art.px_tex(Art.P_TILES + String(a[0]), a[1], a[2], a[3], a[4])
		sp.centered = false
		sp.position = Vector2((size.x * TILE - a[3]) * 0.5, TILE - a[4])
		if not b["done"]:
			sp.modulate = Color(1, 1, 1, 0.5)
		node.add_child(sp)
	# 进度条：底 + 前景两段，**只建一次**，之后只改前景宽度。
	# （每秒重建子节点会一直产生待释放节点，白白拖慢帧。）
	var w := float(TILE - 4)
	var bar := Node2D.new()
	bar.name = "cook_bar"
	bar.position = Vector2(2, -(size.y - 1) * TILE - 6)
	var bg := ColorRect.new()
	bg.name = "bg"
	bg.color = Color(0.10, 0.09, 0.08, 0.75)
	bg.size = Vector2(w, 3)
	bar.add_child(bg)
	var fg := ColorRect.new()
	fg.name = "fg"
	fg.color = Color(0.96, 0.80, 0.36, 1.0)
	fg.size = Vector2(0, 3)
	bar.add_child(fg)
	node.add_child(bar)
	_update_table_visual(node, b, size)


func _update_table_visual(node: Node2D, b: Dictionary, _size: Vector2i) -> void:
	var bar := node.get_node_or_null("cook_bar") as Node2D
	if bar == null:
		return
	# 只有已完工的桌子才显示进度条；没建好的显示半透明图就够了
	if not bool(b.get("done", false)):
		bar.visible = false
		return
	var p := clampf(float(b.get("cook", 0.0)), 0.0, 1.0)
	# 攒满但料不够时会停在 1.0 —— 条是满的，玩家能看出「在等树果」
	bar.visible = p > 0.01
	var fg := bar.get_node_or_null("fg") as ColorRect
	if fg != null:
		fg.size = Vector2(float(TILE - 4) * p, 3)


static var _soil_cache: Dictionary = {}


## 田土：土黄底 + 横向犁沟 + 深色土埂边框。Tilled_Dirt 的 (0,0) 是纯色，
## 直接铺成 2x2 会像一块塑料板，所以这里现画。
static func _soil_tex(dx: int, dy: int, size: Vector2i) -> ImageTexture:
	var key := "%d|%d|%d|%d" % [dx, dy, size.x, size.y]
	if _soil_cache.has(key):
		return _soil_cache[key]
	var base := Color(0.906, 0.804, 0.643)
	var dark := Color(0.780, 0.639, 0.463)
	var light := Color(0.957, 0.878, 0.741)
	var img := Image.create_empty(TILE, TILE, false, Image.FORMAT_RGBA8)
	for y in TILE:
		for x in TILE:
			var c := base
			# 犁沟：每 5 行一条暗线 + 下方一条亮线
			var m := y % 5
			if m == 3:
				c = dark
			elif m == 4:
				c = light
			# 颗粒
			if (x * 7 + y * 13 + dx * 31 + dy * 17) % 23 == 0:
				c = c.darkened(0.06)
			img.set_pixel(x, y, c)
	# 外边框：田的边缘压一圈深色土埂
	for i in TILE:
		if dy == 0:
			img.set_pixel(i, 0, dark.darkened(0.10))
		if dy == size.y - 1:
			img.set_pixel(i, TILE - 1, dark.darkened(0.10))
		if dx == 0:
			img.set_pixel(0, i, dark.darkened(0.10))
		if dx == size.x - 1:
			img.set_pixel(TILE - 1, i, dark.darkened(0.10))
	var t := ImageTexture.create_from_image(img)
	_soil_cache[key] = t
	return t


func _update_farm_crop(node: Node2D, b: Dictionary, size: Vector2i) -> void:
	var crop := node.get_node_or_null("crop") as Sprite2D
	if crop == null:
		return
	var g := float(b.get("growth", 0.0))
	# Basic_Plants.png 第 0 行是 5 个生长阶段
	var stage := clampi(int(g * 5.0), 0, 4)
	var rects := [
		[2, 2, 12, 13], [17, 7, 13, 8], [33, 3, 15, 12], [49, 1, 15, 14], [65, 0, 15, 15]
	]
	var r: Array = rects[stage]
	crop.texture = Art.px_tex(Art.P_TILES + "Basic_Plants.png", r[0], r[1], r[2], r[3])
	# 作物种在整块田的正中（node 锚点在占地最下排，所以 y 要往上抬）
	var cx: float = (size.x * TILE - int(r[2])) * 0.5
	var cy: float = TILE - int(r[3]) - float(size.y - 1) * TILE * 0.5
	crop.position = Vector2(cx, cy)


func refresh_building(cell: Vector2i) -> void:
	var b: Dictionary = buildings.get(cell, {})
	if b.is_empty():
		return
	var origin: Vector2i = b["cell"]
	if b["id"] == "farm":
		if _build_nodes.has(origin):
			_update_farm_crop(_build_nodes[origin], b, b["size"])
		return
	if b["id"] == "table":
		if _build_nodes.has(origin):
			_update_table_visual(_build_nodes[origin], b, b["size"])
		return
	if b["id"] == "incubator":
		if _build_nodes.has(origin):
			_update_incubator_visual(_build_nodes[origin], b, b["size"])
		return
	_spawn_building_visual(b)


## 拆除建筑。返回被拆掉的建筑字典（调用方拿它算返还、清归属）。
func remove_building(cell: Vector2i) -> Dictionary:
	var b: Dictionary = buildings.get(cell, {})
	if b.is_empty():
		return {}
	var size: Vector2i = b["size"]
	var origin: Vector2i = b["cell"]
	for dy in size.y:
		for dx in size.x:
			buildings.erase(origin + Vector2i(dx, dy))
	if _build_nodes.has(origin):
		(_build_nodes[origin] as Node).queue_free()
		_build_nodes.erase(origin)
	grid.rebuild(terrain, buildings)
	return b


## 找所有某类建筑（按原点去重）
func buildings_of(id: String) -> Array:
	var out: Array = []
	for c in buildings.keys():
		var b: Dictionary = buildings[c]
		if b.get("cell", Vector2i(-1, -1)) != c:
			continue
		if String(b.get("id", "")) == id:
			out.append(b)
	return out


## 归属查询：这个建筑归谁（"" = 公共）
func owner_of(cell: Vector2i) -> String:
	var b: Dictionary = buildings.get(cell, {})
	return String(b.get("owner", ""))


## 某个伙伴拥有哪些建筑（按原点去重）
func owned_by(owner_key: String) -> Array:
	var out: Array = []
	for c in buildings.keys():
		var b: Dictionary = buildings[c]
		if b.get("cell", Vector2i(-1, -1)) != c:
			continue
		if String(b.get("owner", "")) == owner_key:
			out.append(b)
	return out


## 分配/取消归属。传空字符串 = 改成公共设施。
##
## 注意命名：**不能叫 `set_owner`** —— Node 已经有 `set_owner(Node)`，
## GDScript 会因为签名不匹配直接编译失败（而且这个警告被当成错误）。
func assign_owner(cell: Vector2i, owner_key: String) -> bool:
	var b: Dictionary = buildings.get(cell, {})
	if b.is_empty():
		return false
	b["owner"] = owner_key
	_spawn_building_visual(b)
	return true


## 统计所有已完工建筑提供的某项功能总量（床位数、仓储、烹饪台…）
func fx_total(fx_key: String) -> float:
	var seen := {}
	var total := 0.0
	for c in buildings.keys():
		var b: Dictionary = buildings[c]
		if b.get("cell", Vector2i(-1, -1)) != c:
			continue
		if not bool(b.get("done", false)):
			continue
		var v = GameData.build_fx(String(b.get("id", "")), fx_key, 0)
		if typeof(v) == TYPE_BOOL:
			total += 1.0 if v else 0.0
		elif typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
			total += float(v)
	return total


## 找到某伙伴可以用的建筑（公共的 + 他自己的）
func find_done_for(id: String, who: String = "") -> Dictionary:
	for c in buildings.keys():
		var b: Dictionary = buildings[c]
		if b.get("cell", Vector2i(-1, -1)) != c:
			continue
		if String(b.get("id", "")) != id:
			continue
		if not bool(b.get("done", false)):
			continue
		var ow := String(b.get("owner", ""))
		if ow != "" and who != "" and ow != who:
			continue
		return b
	return {}



func building_at(cell: Vector2i) -> Dictionary:
	return buildings.get(cell, {})


## 真实建筑数（按 cell 去重）。
##
## **不要用 `buildings.size()` 代替**：那个字典是按格存的 —— `_place()` 里
## `for dy in size.y: for dx in size.x: buildings[cell + Vector2i(dx,dy)] = b`
## 把**同一个 dict** 写进它占的每一个格子。所以 `size()` 是「格子数」，
## 一座 2×2 的建筑会被数 4 次。
## 实测（docs/07-金币经济设计提案.md §9.1）：存档里 56 座建筑，`size()` 报 122，
## 虚高 2.18 倍 —— 拿它算维护费会让玩家多交一倍的钱。
##
## done_only=true 只数已完工的（维护费按完工建筑收，在建的不收）。
func count_buildings(done_only: bool = false) -> int:
	var seen := {}
	for c in buildings.keys():
		var b: Dictionary = buildings[c]
		if b.is_empty():
			continue
		if done_only and not bool(b.get("done", false)):
			continue
		seen[b["cell"]] = true
	return seen.size()


# ---------- 高亮 ----------

func _draw_hl() -> void:
	if _hl_cells.is_empty():
		return
	var col := Color(0.45, 0.95, 0.5, 0.28) if _hl_ok else Color(0.95, 0.30, 0.28, 0.28)
	var edge := Color(0.65, 1.0, 0.7, 0.95) if _hl_ok else Color(1.0, 0.45, 0.4, 0.95)
	for c in _hl_cells:
		_hl.draw_rect(Rect2(c.x * TILE, c.y * TILE, TILE, TILE), col, true)
		_hl.draw_rect(Rect2(c.x * TILE, c.y * TILE, TILE, TILE), edge, false, 1.0)


func show_highlight(cells: Array[Vector2i], ok: bool) -> void:
	_hl_cells = cells
	_hl_ok = ok
	if _hl:
		_hl.queue_redraw()


func clear_highlight() -> void:
	_hl_cells.clear()
	if _hl:
		_hl.queue_redraw()


func cell_from_pos(p: Vector2) -> Vector2i:
	return Vector2i(int(floor(p.x / TILE)), int(floor(p.y / TILE)))


# ---------- 存档 ----------
#
# 建筑是玩家真正造出来的东西，必须完整存：类型、位置、是否完工、剩余工作量、
# 田地生长度。用 `原点格 "x,y" → 建筑字典` 的形式，**多格建筑只存一次**
# （buildings 字典里同一栋建筑的所有格子指向同一个 dict，直接遍历会存 N 份）。

func to_dict() -> Dictionary:
	var out := {}
	for c in buildings.keys():
		var b: Dictionary = buildings[c]
		# 只处理原点那一格，跳过同一栋建筑的其它格
		if b.get("cell", Vector2i(-1, -1)) != c:
			continue
		out[SaveGame.v2i_key(c)] = {
			"id": String(b.get("id", "")),
			"done": bool(b.get("done", false)),
			"work_left": float(b.get("work_left", 0.0)),
			"hp": float(b.get("hp", 100.0)),
			"growth": float(b.get("growth", 0.0)),
			"watered": bool(b.get("watered", false)),
			# 木桌的烹饪进度。和 growth 一样是「生产类建筑」的自有进度，
			# 所以给它一个正式字段而不是塞进 extra —— extra 是给以后
			# 「储物箱内容 / 孵化器进度」这种真正一次性的状态用的。
			"cook": float(b.get("cook", 0.0)),
			# 建筑上以后会挂更多状态（储物箱内容、孵化器进度…），
			# 这里把额外键也带上，免得加新建筑就要改存档代码。
			"extra": _extra_of(b),
		}
	return out


const _KNOWN_BUILD_KEYS := [
	"id", "cell", "size", "done", "work_left", "hp", "growth", "watered", "cook", "extra",
]


func _extra_of(b: Dictionary) -> Dictionary:
	var out := {}
	for k in b.keys():
		if not (k in _KNOWN_BUILD_KEYS):
			out[k] = b[k]
	return out


## 清空现有建筑，按存档重建。调用方负责在这之后重建 PathGrid。
func from_dict(d: Dictionary) -> void:
	# 先拆干净：包括视觉节点
	for c in buildings.keys():
		var b: Dictionary = buildings[c]
		var origin: Vector2i = b.get("cell", c)
		if _build_nodes.has(origin):
			(_build_nodes[origin] as Node).queue_free()
			_build_nodes.erase(origin)
	buildings.clear()

	if not (d is Dictionary):
		return
	for k in d.keys():
		var cell := SaveGame.parse_v2i_key(String(k))
		if cell.x < 0:
			continue
		var raw = d[k]
		if not (raw is Dictionary):
			continue
		var id := String(raw.get("id", ""))
		if id == "" or not GameData.BUILD_DEFS.has(id):
			push_warning("World: 存档里有未知建筑 %s，跳过" % id)
			continue
		if not terrain.in_bounds(cell.x, cell.y):
			continue
		var size: Vector2i = GameData.BUILD_DEFS[id]["size"]
		var b := {
			"id": id,
			"cell": cell,
			"size": size,
			"done": bool(raw.get("done", false)),
			"work_left": float(raw.get("work_left", 0.0)),
			"hp": float(raw.get("hp", 100.0)),
			"growth": float(raw.get("growth", 0.0)),
			"watered": bool(raw.get("watered", false)),
			"cook": float(raw.get("cook", 0.0)),
		}
		# 额外字段原样盖回去（新建筑的自定义状态）
		var extra = raw.get("extra", {})
		if extra is Dictionary:
			for ek in extra.keys():
				b[ek] = extra[ek]
		for dy in size.y:
			for dx in size.x:
				buildings[cell + Vector2i(dx, dy)] = b
		_spawn_building_visual(b)
