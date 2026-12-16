class_name SpriteSet
extends RefCounted

## 精灵贴图访问层。
##
## ## 只有一套美术：立绘 + 世界贴图
##
## 每只精灵在 `art/species/` 下有两张图（都由 `tools/pipeline/import_art.py`
## 从 `_src/<编号>.png` 生成）：
##
##   - `<编号>.png`        立绘，最长边 512，给卡片 / 图鉴 / 头像用；
##   - `<编号>_world.png`  世界贴图，**高分辨率**（默认 192 高），进地图用。
##
## 地图里的显示高度由数据表的「体型 / 体型倍率」算出（`Species.draw_height`），
## 和贴图分辨率**无关**：贴图给得再大也只是更清晰，不会让精灵在图上变大。
## 这就是「不改变最终显示尺寸的前提下更清晰」的实现方式。
##
## ## 关于清晰度
##
## 旧版把世界图压到 44px 高再放大到 59px 显示，配上项目默认的最近邻过滤 = 糊。
## 现在贴图保留 192px 高，游戏里**缩小**到显示尺寸，并给这个 Sprite2D 单独开
## `LINEAR_WITH_MIPMAPS`（见 `Partner._make_visual`）—— 地图瓦片仍然是最近邻，
## 互不影响。
##
## ## 朝向
##
## 单张图没有方向帧，靠**水平翻转**表现左右。朝上/朝下用同一张（俯视 2.5D 视角下
## 差别不大），朝左的三个方向翻转。

## 方向常量。名字保留是为了和旧调用点兼容（`SpriteSet.DIR_DOWN`）。
const DIR_DOWN := 0
const DIR_DOWNRIGHT := 1
const DIR_RIGHT := 2
const DIR_UPRIGHT := 3
const DIR_UP := 4
const DIR_UPLEFT := 5
const DIR_LEFT := 6
const DIR_DOWNLEFT := 7

## 需要水平翻转的方向
const FLIP_DIRS := [DIR_LEFT, DIR_UPLEFT, DIR_DOWNLEFT]

static var _tex_cache: Dictionary = {}
static var _img_cache: Dictionary = {}
static var _size_cache: Dictionary = {}
static var _fit_cache: Dictionary = {}


## 渲染方式：1 = 世界贴图，2 = 立绘直缩，0 = 什么都没有。
## （旧的 PMD 帧动画模式已随素材一起移除，编号沿用 1/2 免得改太多调用点。）
static func mode(key: String) -> int:
	match Species.render_mode(key):
		"world": return 1
		"portrait": return 2
	return 0


## 该模式要不要线性过滤（缩放过的图用线性，像素素材用最近邻）
static func needs_linear(key: String) -> bool:
	return mode(key) != 0


## 这个物种能画出来的贴图尺寸（宽, 高）。没有图时返回 (16,16)。
static func static_size(key: String) -> Vector2i:
	if _size_cache.has(key):
		return _size_cache[key]
	var img := _image(key)
	var sz := Vector2i(16, 16)
	if img != null:
		sz = img.get_size()
	_size_cache[key] = sz
	return sz


static func _path(key: String) -> String:
	match mode(key):
		1: return Species.world_path(key)
		2: return Species.portrait_path(key)
	return ""


static func _image(key: String) -> Image:
	if _img_cache.has(key):
		return _img_cache[key]
	var p := _path(key)
	var img: Image = null
	if p != "":
		img = Art._raw(p)
	_img_cache[key] = img
	return img


## 取图。单张贴图没有帧，anim / frame_idx 都被忽略。
##
## **不做翻转**：翻转交给调用方（`Sprite2D.flip_h`），因为翻转一张 192px 的图
## 每帧做一次很浪费，而且会让纹理缓存翻倍。地图里的朝向由 `Partner` 处理。
static func frame(key: String, _anim: String, _dir: int, _frame_idx: int) -> Image:
	var img := _image(key)
	if img == null:
		return Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	return img


## 取纹理（带缓存，一只精灵只建一次纹理）
static func tex(key: String, anim: String, dir: int, frame_idx: int) -> ImageTexture:
	if _tex_cache.has(key):
		return _tex_cache[key]
	var t := Art.tex(frame(key, anim, dir, frame_idx))
	_tex_cache[key] = t
	return t


## 卡片 / 头像用的立绘。没有独立立绘时退回世界贴图。
static func portrait(key: String) -> Texture2D:
	var p := Species.portrait_path(key)
	if p == "":
		p = Species.world_path(key)
	if p == "":
		return null
	var ck := "portrait|" + p
	if _tex_cache.has(ck):
		return _tex_cache[ck]
	var t := Art.tex(Art._raw(p))
	_tex_cache[ck] = t
	return t


## 把立绘**预先缩放到指定像素尺寸**再当纹理用。
##
## 为什么要这么做：HUD 是 Control，用 `draw_texture_rect` 画图时走的是
## **节点的** texture_filter（项目默认 = 最近邻，为了像素瓦片）。直接拿 512px
## 立绘缩到 88px 显示，最近邻 = 随机丢像素 = 满脸锯齿。
##
## 与其把整个 HUD 改成线性过滤（那样资源图标这些像素画会糊），不如在这里
## 用 LANCZOS 一次性缩到目标尺寸并缓存 —— 之后 1:1 绘制，最近邻也不会糊。
static func fit_tex(key: String, px: Vector2i, use_portrait: bool = true) -> Texture2D:
	var w := maxi(px.x, 1)
	var h := maxi(px.y, 1)
	var ck := "%s|%d|%d|%d" % [key, w, h, 1 if use_portrait else 0]
	if _fit_cache.has(ck):
		return _fit_cache[ck]

	var img: Image = null
	if use_portrait:
		var p := Species.portrait_path(key)
		if p == "":
			p = Species.world_path(key)
		if p != "":
			img = Art._raw(p)
	else:
		img = _image(key)
	if img == null:
		_fit_cache[ck] = null
		return null

	# 保持长宽比，按「装进 w×h」缩小；只缩不放（放大交给最近邻，边缘更硬）
	var isz := img.get_size()
	var sc := minf(float(w) / float(maxi(isz.x, 1)), float(h) / float(maxi(isz.y, 1)))
	if sc >= 1.0:
		var t0 := Art.tex(img)
		_fit_cache[ck] = t0
		return t0
	var nw := maxi(int(round(isz.x * sc)), 1)
	var nh := maxi(int(round(isz.y * sc)), 1)
	var small := img.duplicate()
	small.resize(nw, nh, Image.INTERPOLATE_LANCZOS)
	var t := Art.tex(small)
	_fit_cache[ck] = t
	return t


## 16 方向向量 → 8 方向行号
static func dir_from_vec(v: Vector2) -> int:
	if v.length_squared() < 0.0001:
		return DIR_DOWN
	var ang := atan2(v.x, v.y)
	var oct := int(round(ang / (PI / 4.0)))
	return posmod(oct, 8)


## 单张贴图对任何方向都有表现（靠翻转），永远为 true。
static func has_dir(_key: String, _anim: String, _dir: int) -> bool:
	return true


## 清缓存（换素材后如果要在运行中重载）
static func clear_cache() -> void:
	_tex_cache.clear()
	_img_cache.clear()
	_size_cache.clear()
	_fit_cache.clear()
