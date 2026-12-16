class_name Terrain
extends RefCounted

## 地形数据。素材 Sprout Lands（Cup Nooble，CC BY-NC，原型非商用）。
##
## 图集实测（PIL 连通域 + alpha 逐格统计）：
##   Grass.png   10x8 格 —— (0,0)..(5,1) 共 12 种纯草变体（全不透明）；
##                          (0,2)..(5,2) 圆形草丛/石子装饰；
##                          (6,2)..(9,5) 是 4x4 blob 圆角边（透明底）
##   Water.png   4x1  —— 4 帧水面，每帧全不透明
##   Tilled_Dirt.png 8x8 —— (0,0) 满格土黄 #e8cfa6

## 地图尺寸（格）。**只在这里改，全项目都跟着变** ——
## PathGrid / World 的烘焙 / 相机边界 / 工作区判定全部读这两个常量。
##
## v2 从 72x44（3168 格）扩到 112x76（8512 格，2.7 倍面积）。
## 为什么不直接做「无限地图」：真正无限要按 chunk 流式加载地形、装饰、寻路和存档，
## 是另一套架构（见 docs/06 提案）。这里先做「够大 + 有地貌分区」的一步，
## 并把尺寸收敛成常量，将来换 chunk 时只替换 Terrain 的生成与查询接口。
const W := 112
const H := 76
const TILE := 16

## 营地中心（开局空地、初始精灵、相机都落在这里）
const CAMP := Vector2i(56, 38)

enum T { GRASS, WATER, PATH }

var type := PackedByteArray()
var variant := PackedByteArray()
var decor := PackedByteArray()      # 0 无 / 1 树 / 2 灌木 / 3 石头 / 4 花 / 5 蘑菇 / 6 草丛
var trample := PackedByteArray()    # 0..3 踩踏程度（草地上的土斑）

## 12 种草地变体的格子坐标
const GRASS_CELLS := [
	Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0), Vector2i(5, 0),
	Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1), Vector2i(3, 1), Vector2i(4, 1), Vector2i(5, 1),
]

var _rng := RandomNumberGenerator.new()
var path_variants: Array[Image] = []
var _water_cache: Dictionary = {}
var _trample_cache: Dictionary = {}

## 生成用的种子。存档里要存它 —— 地图是程序生成的，存种子比存整张图省得多，
## 而且以后改了生成算法，老存档至少还能靠种子重放（算法版本另存，见 from_dict）。
var seed_value := 20261214
var gen_version := 1


func _init(seed_value: int = 20261214) -> void:
	self.seed_value = seed_value
	_rng.seed = seed_value
	var n := W * H
	type.resize(n)
	variant.resize(n)
	decor.resize(n)
	trample.resize(n)
	_generate()
	_build_path_variants()
	_water_cache.clear()


## 土路：Tilled_Dirt 的 (0,0) 是一块纯色土黄，直接铺会很假。
## 预生成 4 个带噪声/斑点的变体，按格子哈希挑一个。
func _build_path_variants() -> void:
	var base := Art.tile("Tilled_Dirt.png", 0, 0)
	for v in 4:
		var im := base.duplicate()
		var r := RandomNumberGenerator.new()
		r.seed = 7717 + v * 31
		for py in TILE:
			for px in TILE:
				var c: Color = im.get_pixel(px, py)
				var f := 1.0 + r.randf_range(-0.045, 0.045)
				if r.randf() < 0.055:
					f *= 0.90
				im.set_pixel(px, py, Color(c.r * f, c.g * f, c.b * f, c.a))
		path_variants.append(im)


func idx(x: int, y: int) -> int:
	return y * W + x


func in_bounds(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < W and y < H


func get_type(x: int, y: int) -> int:
	if not in_bounds(x, y):
		return T.WATER
	return type[idx(x, y)]


func is_ground_walkable(x: int, y: int) -> bool:
	if not in_bounds(x, y):
		return false
	return type[idx(x, y)] != T.WATER


func is_walkable(x: int, y: int) -> bool:
	if not is_ground_walkable(x, y):
		return false
	return not solid_at(x, y)


## 多格装饰会占住 w x h 个格子，锚点是左上角。
func solid_at(x: int, y: int) -> bool:
	for dy in 2:
		for dx in 2:
			var ax := x - dx
			var ay := y - dy
			if not in_bounds(ax, ay):
				continue
			var d := decor[idx(ax, ay)]
			if d == 0:
				continue
			var info: Dictionary = GameData.DECOR_ART.get(d, {})
			if info.is_empty() or not info.get("solid", false):
				continue
			var w := int(info.get("w", 1))
			var h := int(info.get("h", 1))
			if dx < w and dy < h:
				return true
	return false


func decor_w(which: int) -> int:
	var info: Dictionary = GameData.DECOR_ART.get(which, {})
	return int(info.get("w", 1))


func decor_h(which: int) -> int:
	var info: Dictionary = GameData.DECOR_ART.get(which, {})
	return int(info.get("h", 1))


## 地图生成。**确定性**：同一个 seed 一定生成同一张图（存档只存 seed + 差分）。
##
## v2 起按「地貌分区」生成，而不是全图撒同样的噪声：
##   中心    营地草原（清空，玩家在这建设）
##   西北    密林（树多、灌木多，木材产地）
##   西南    大湖 + 湖岸（水，视觉重心）
##   东侧    碎石丘陵（石头多）
##   南侧    花甸（花/蘑菇多，心情/装饰产地）
##   其余    过渡草原
## 这样玩家一开局就能靠「往哪个方向走」判断去哪采什么，而不是随机乱撞。
func _generate() -> void:
	var camp := CAMP
	for y in H:
		for x in W:
			var i := idx(x, y)
			type[i] = T.GRASS
			variant[i] = _rng.randi_range(0, GRASS_CELLS.size() - 1)

	# --- 地貌权重：每个格子算一个 (forest, rock, flower) 权重，后面撒装饰时用 ---
	# 用大尺度值噪声做「区域」，再叠小尺度噪声让边缘不规整。
	var forest := PackedFloat32Array()
	var rock := PackedFloat32Array()
	var flower := PackedFloat32Array()
	forest.resize(W * H)
	rock.resize(W * H)
	flower.resize(W * H)
	for y in H:
		for x in W:
			var i := idx(x, y)
			# 西北密林：越靠左上越浓
			var f_nw := clampf(1.0 - (float(x) / float(W) * 0.75 + float(y) / float(H) * 0.9), 0.0, 1.0)
			# 东侧丘陵：越靠右越浓
			var f_e := clampf((float(x) / float(W) - 0.62) / 0.38, 0.0, 1.0)
			# 南侧花甸
			var f_s := clampf((float(y) / float(H) - 0.58) / 0.42, 0.0, 1.0)
			var n1 := _vnoise(11, float(x) * 0.16, float(y) * 0.16)
			var n2 := _vnoise(23, float(x) * 0.13, float(y) * 0.13)
			# 频率从 0.09 提到 0.16：原来整个西北角是一整块高值，撒出来就是
			# 一堵树墙；提频之后变成一片片「小树林 + 林间空地」，像样得多。
			forest[i] = clampf(f_nw * 1.15 * (0.55 + n1 * 0.9), 0.0, 1.0)
			rock[i] = clampf(f_e * 1.25 * (0.5 + n2 * 1.0), 0.0, 1.0)
			flower[i] = clampf(f_s * 1.1 * (0.45 + n1 * 1.0), 0.0, 1.0)

	# --- 西南大湖 ---
	_lake(float(W) * 0.17, float(H) * 0.68, float(W) * 0.13, float(H) * 0.13)
	# --- 东北小池塘 ---
	_lake(float(W) * 0.80, float(H) * 0.16, float(W) * 0.055, float(H) * 0.07)
	# --- 一条河：从北偏东往南流，绕过营地东侧 ---
	var river_x := float(W) * 0.66
	for y in H:
		var cx := river_x + sin(float(y) * 0.14) * 6.0 + sin(float(y) * 0.05) * 9.0
		var half := 1.6 + _rng.randf_range(-0.3, 0.3)
		for x in W:
			if absf(float(x) - cx) < half:
				type[idx(x, y)] = T.WATER
				decor[idx(x, y)] = 0

	# --- 营地空地：清干净，连水都填成草地（保证能建东西） ---
	# 保持原来的 ±10/±8：再大就会变成一整块光秃秃的草坪（截图验证过，
	# 1280x720 视野下几乎全是空地，看着很荒）。树木密度靠下面的概率调。
	for y in range(camp.y - 8, camp.y + 9):
		for x in range(camp.x - 10, camp.x + 11):
			if not in_bounds(x, y):
				continue
			var i := idx(x, y)
			if type[i] == T.WATER:
				type[i] = T.GRASS
			decor[i] = 0

	# --- 撒装饰 ---
	for y in H:
		for x in W:
			var i := idx(x, y)
			if decor[i] != 0 or type[i] != T.GRASS:
				continue
			# 营地保护（比清空范围再大一圈，避免建筑边缘紧贴树）
			if x >= camp.x - 12 and x <= camp.x + 12 and y >= camp.y - 10 and y <= camp.y + 11:
				continue
			var edge := _edge_factor(x, y)
			var r := _rng.randf()
			# 树：密林区高、边缘也高（林线），其他地方低。
			# 系数调过三轮：0.62（整片树墙，看不见地面）→ 0.34（仍偏密）→ 0.26。
			# 现在密林最深处约 55%、林缘约 30%、平原 2%，留出成片的林间空地，
			# 既像参考图那种「一丛一丛的树」，也保证精灵有路可走、玩家看得见地面。
			var tree_p := 0.018 + edge * 0.14 + forest[i] * 0.26
			if r < tree_p:
				var pick: int = [1, 7, 8][_rng.randi() % 3]
				if _can_place_decor(x, y, pick):
					decor[i] = pick
				continue
			r -= tree_p
			# 石头：丘陵区多，湖边也多一点（碎石滩）
			var stone_p := 0.025 + rock[i] * 0.22 + (0.04 if is_shore(x, y) else 0.0)
			if r < stone_p:
				if _can_place_decor(x, y, 3):
					decor[i] = 3
				continue
			r -= stone_p
			# 灌木（树果来源）：密林与花甸都多
			var bush_p := 0.016 + forest[i] * 0.08 + flower[i] * 0.04
			if r < bush_p:
				if _can_place_decor(x, y, 2):
					decor[i] = 2
				continue
			r -= bush_p
			# 花：花甸多，但不再铺满
			var flower_p := 0.03 + flower[i] * 0.28
			if r < flower_p:
				decor[i] = 4 if _rng.randf() < 0.7 else 9
				continue
			r -= flower_p
			# 蘑菇：密林阴处
			var mush_p := 0.008 + forest[i] * 0.06
			if r < mush_p:
				decor[i] = 5
				continue
			r -= mush_p
			# 草丛（纤维来源）：到处都有
			if r < 0.05:
				decor[i] = 6
				continue
			r -= 0.05
			# 苹果 / 大蘑菇：稀有点缀
			if r < 0.008:
				decor[i] = 10
			elif r < 0.013:
				if _can_place_decor(x, y, 11):
					decor[i] = 11


func _can_place_decor(x: int, y: int, which: int) -> bool:
	var w := decor_w(which)
	var h := decor_h(which)
	for dy in h:
		for dx in w:
			var c := Vector2i(x + dx, y + dy)
			if not in_bounds(c.x, c.y):
				return false
			if type[idx(c.x, c.y)] != T.GRASS:
				return false
			if decor[idx(c.x, c.y)] != 0:
				return false
	return true


func _paint_path(x: int, y: int) -> void:
	if not in_bounds(x, y):
		return
	var i := idx(x, y)
	if type[i] == T.GRASS:
		type[i] = T.PATH
		decor[i] = 0


## 沿 a→b 密采样铺路，half_w 是半径（格）。
func _road(a: Vector2, b: Vector2, half_w: float) -> void:
	var d := b - a
	var steps := int(d.length() * 4.0) + 1
	for s in steps:
		var p := a + d * (float(s) / float(steps))
		var r := int(ceil(half_w))
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				var c := Vector2i(int(round(p.x)) + ox, int(round(p.y)) + oy)
				if Vector2(c.x + 0.5, c.y + 0.5).distance_to(p) <= half_w + 0.25:
					_paint_path(c.x, c.y)


## 椭圆空地，边缘做噪声抖动，避免出现整格的方形轮廓。
func _plaza(center: Vector2, rx: float, ry: float) -> void:
	var r := int(ceil(maxf(rx, ry))) + 1
	for oy in range(-r, r + 1):
		for ox in range(-r, r + 1):
			var c := Vector2i(int(center.x) + ox, int(center.y) + oy)
			var nx := (float(c.x) + 0.5 - center.x) / rx
			var ny := (float(c.y) + 0.5 - center.y) / ry
			var d := nx * nx + ny * ny
			d += _rng.randf_range(-0.10, 0.10)
			if d >= 1.0:
				continue
			if not in_bounds(c.x, c.y):
				continue
			var i := idx(c.x, c.y)
			if type[i] != T.GRASS:
				continue
			decor[i] = 0
			# 中心踩得更狠，边缘只留下淡斑
			var lv := 3 if d < 0.35 else (2 if d < 0.68 else 1)
			trample[i] = maxi(trample[i], lv)


func _edge_factor(x: int, y: int) -> float:
	var dx := minf(float(x), float(W - 1 - x)) / 8.0
	var dy := minf(float(y), float(H - 1 - y)) / 8.0
	var d := minf(dx, dy)
	return clampf(1.0 - d, 0.0, 1.0)


func _lake(cx: float, cy: float, rx: float, ry: float) -> void:
	for y in H:
		for x in W:
			var dx := (float(x) - cx) / rx
			var dy := (float(y) - cy) / ry
			var d := dx * dx + dy * dy
			d += _rng.randf_range(-0.22, 0.22)
			if d < 1.0:
				type[idx(x, y)] = T.WATER
				decor[idx(x, y)] = 0


func _noise(x: float, y: float) -> float:
	var v := sin(x * 1.7 + y * 0.9) * 0.5 + 0.5
	v = v * 0.6 + (sin(x * 3.1 - y * 2.3) * 0.5 + 0.5) * 0.4
	return v


## 地面格子贴图（不含装饰）。frame 是水面动画帧 0..3。
func ground_image(x: int, y: int, frame: int = 0) -> Image:
	match get_type(x, y):
		T.WATER:
			return _water_tile(x, y, frame)
		T.PATH:
			var i := idx(x, y)
			return path_variants[(i * 7 + variant[i]) % path_variants.size()]
		_:
			var i := idx(x, y)
			var t := trample[i]
			if t > 0:
				return _trampled_tile(i, t)
			var c: Vector2i = GRASS_CELLS[variant[i] % GRASS_CELLS.size()]
			return Art.tile("Grass.png", c.x, c.y)


## 草地被踩出泥土：用噪声掩码把土色混进去，边缘是碎的，不像贴上去的方块。
func _trampled_tile(i: int, level: int) -> Image:
	var key := "%d|%d" % [i, level]
	if _trample_cache.has(key):
		return _trample_cache[key]
	var c: Vector2i = GRASS_CELLS[variant[i] % GRASS_CELLS.size()]
	var grass := Art.tile("Grass.png", c.x, c.y)
	var dirt := path_variants[(i * 5) % path_variants.size()]
	var im := grass.duplicate()
	var bias: float = [0.0, 0.22, 0.46, 0.72][clampi(level, 0, 3)]
	for py in TILE:
		for px in TILE:
			# 二维值噪声（双线性插值 + 格点哈希），不会出现竖条纹
			var n := _vnoise(i, float(px) * 0.42, float(py) * 0.42)
			if n < bias:
				var d := dirt.get_pixel(px, py)
				var g := grass.get_pixel(px, py)
				var k := clampf((bias - n) / maxf(bias, 0.001), 0.0, 1.0)
				im.set_pixel(px, py, g.lerp(d, minf(1.0, k * 1.35)))
	_trample_cache[key] = im
	return im


func _hash2(x: int, y: int, salt: int) -> float:
	var h := x * 374761393 + y * 668265263 + salt * 2147483647
	h = (h ^ (h >> 13)) * 1274126177
	return float(absi(h % 100000)) / 100000.0


func _vnoise(salt: int, fx: float, fy: float) -> float:
	var x0 := int(floor(fx))
	var y0 := int(floor(fy))
	var tx := fx - float(x0)
	var ty := fy - float(y0)
	tx = tx * tx * (3.0 - 2.0 * tx)
	ty = ty * ty * (3.0 - 2.0 * ty)
	var a := _hash2(x0, y0, salt)
	var b := _hash2(x0 + 1, y0, salt)
	var c := _hash2(x0, y0 + 1, salt)
	var d := _hash2(x0 + 1, y0 + 1, salt)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), ty)


## 水格：底色 + 朝陆地那一侧压一圈深色浪线，硬边就不会那么刺眼。
func _water_tile(x: int, y: int, frame: int) -> Image:
	var key := "%d|%d|%d" % [x, y, frame]
	if _water_cache.has(key):
		return _water_cache[key]
	var im := Art.tile("Water.png", frame % 4, 0)
	var deep := Color(0.44, 0.70, 0.70, 1.0)
	var foam := Color(0.86, 0.96, 0.93, 1.0)
	var up := get_type(x, y - 1) != T.WATER
	var down := get_type(x, y + 1) != T.WATER
	var left := get_type(x - 1, y) != T.WATER
	var right := get_type(x + 1, y) != T.WATER
	for i in TILE:
		if up:
			im.set_pixel(i, 0, deep)
			im.set_pixel(i, 1, foam)
		if down:
			im.set_pixel(i, TILE - 1, deep)
		if left:
			im.set_pixel(0, i, deep)
		if right:
			im.set_pixel(TILE - 1, i, deep)
	_water_cache[key] = im
	return im


## 岸边：水格朝陆地那一侧画一条浅色浪花（在烘焙时叠加）
func is_shore(x: int, y: int) -> bool:
	if get_type(x, y) != T.WATER:
		return false
	return (get_type(x - 1, y) != T.WATER) or (get_type(x + 1, y) != T.WATER) \
		or (get_type(x, y - 1) != T.WATER) or (get_type(x, y + 1) != T.WATER)


# ---------- 存档 ----------
#
# 地图是程序生成的，所以**只存种子 + 玩家改动**，不存 3168 个格子。
# 改动目前只有两种：被砍掉的装饰（decor 变 0）、被踩出来的土斑（trample）。
#
# 以后加地形玩法（开垦、铺路、挖矿）也走这条路：在 `_collect_changes` 里
# 多记一种差分就行，存档格式不用动 —— 它本来就是 `{格索引: 值}` 的通用形状。

func to_dict() -> Dictionary:
	return {
		"seed": seed_value,
		"gen": gen_version,
		"decor": _diff_decor(),
		"trample": _diff_trample(),
	}


## 差分用的参考地形。**只生成一次并缓存** —— Terrain.new 会重跑整张地图的
## 生成和土路变体烘焙，保存时连做两次会让游戏卡顿一下。
static var _ref_cache: Terrain = null
static var _ref_seed := -1


static func _reference(seed_v: int) -> Terrain:
	if _ref_cache == null or _ref_seed != seed_v:
		_ref_cache = Terrain.new(seed_v)
		_ref_seed = seed_v
	return _ref_cache


## 重新按种子生成一遍，再把差分盖回去。
## 注意：**必须在 from_dict 里重新 _generate()**，因为读档时 Terrain 已经
## 用默认种子生成过一次了，不重放的话地图会和存档不一致。
func from_dict(d: Dictionary) -> void:
	if d.is_empty():
		return
	var sv := int(d.get("seed", seed_value))
	var gv := int(d.get("gen", 1))
	if sv != seed_value or gv != gen_version:
		seed_value = sv
		gen_version = gv
		_rng.seed = sv
		_generate()
		_water_cache.clear()
		_trample_cache.clear()

	var dec = d.get("decor", {})
	if dec is Dictionary:
		for k in dec.keys():
			var c := SaveGame.parse_v2i_key(String(k))
			if in_bounds(c.x, c.y):
				decor[idx(c.x, c.y)] = int(dec[k])

	var tr = d.get("trample", {})
	if tr is Dictionary:
		for k in tr.keys():
			var c2 := SaveGame.parse_v2i_key(String(k))
			if in_bounds(c2.x, c2.y):
				trample[idx(c2.x, c2.y)] = int(tr[k])


## 只记「和刚生成时不一样」的格子。生成是确定性的，所以差分很小。
func _diff_decor() -> Dictionary:
	var ref := _reference(seed_value)
	var out := {}
	for i in decor.size():
		if decor[i] != ref.decor[i]:
			var x := i % W
			var y := i / W
			out[SaveGame.v2i_key(Vector2i(x, y))] = decor[i]
	return out


func _diff_trample() -> Dictionary:
	var ref := _reference(seed_value)
	var out := {}
	for i in trample.size():
		if trample[i] != ref.trample[i]:
			var x := i % W
			var y := i / W
			out[SaveGame.v2i_key(Vector2i(x, y))] = trample[i]
	return out
