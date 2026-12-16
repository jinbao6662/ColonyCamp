class_name Art
extends RefCounted

## 素材访问层：直接读磁盘上的 PNG，切出任意像素区域。
## 不用 Godot 的 import 管线，避免 headless/首帧导入时序问题。
## 纹理全部缓存（ImageTexture 每帧新建会浪费并可能画不出来）。

const TILE := 16
const P_TILES := "res://art/tiles/"

static var _cache: Dictionary = {}
static var _tex_cache: Dictionary = {}


static func _raw(path: String) -> Image:
	if _cache.has(path):
		return _cache[path]
	var img: Image = null
	var ap := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(ap):
		img = Image.load_from_file(ap)
	if img == null:
		var t = load(path)
		if t is Texture2D:
			img = t.get_image()
	if img == null:
		push_error("Art: 无法读取 " + path)
		img = Image.create_empty(TILE, TILE, false, Image.FORMAT_RGBA8)
	img.convert(Image.FORMAT_RGBA8)
	_cache[path] = img
	return img


## 按 16px 格子切图。cx/cy 是格子坐标，cw/ch 是格子数。
static func tile(sheet: String, cx: int, cy: int, cw: int = 1, ch: int = 1) -> Image:
	return px(P_TILES + sheet, cx * TILE, cy * TILE, cw * TILE, ch * TILE)


## 按像素切图（PMD 帧尺寸不是 16 的倍数）。
static func px(path: String, x: int, y: int, w: int, h: int) -> Image:
	var src := _raw(path)
	var r := Rect2i(x, y, w, h).intersection(Rect2i(Vector2i.ZERO, src.get_size()))
	if r.size.x <= 0 or r.size.y <= 0:
		return Image.create_empty(maxi(w, 1), maxi(h, 1), false, Image.FORMAT_RGBA8)
	return src.get_region(r)


static func tex(img: Image) -> ImageTexture:
	return ImageTexture.create_from_image(img)


static func tile_tex(sheet: String, cx: int, cy: int, cw: int = 1, ch: int = 1) -> ImageTexture:
	var key := "%s|%d|%d|%d|%d" % [sheet, cx, cy, cw, ch]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var t := tex(tile(sheet, cx, cy, cw, ch))
	_tex_cache[key] = t
	return t


static func px_tex(path: String, x: int, y: int, w: int, h: int) -> ImageTexture:
	var key := "%s|%d|%d|%d|%d" % [path, x, y, w, h]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var t := tex(px(path, x, y, w, h))
	_tex_cache[key] = t
	return t


# ---------- 整张图（素材参考里给的单图素材） ----------

const P_ICONS := "res://art/icons/"


## 读一整张图并**预缩放到目标像素尺寸**，返回可直接用的纹理。
##
## 为什么不用最近邻：图标素材原图 32x32，UI 里画成 14x14，
## 最近邻会丢一半像素、边缘出现锯齿。这里用 Lanczos 缩一次然后缓存，
## 相当于把「缩小」这一步烘焙掉，运行时只是贴图。
##
## 缓存键带目标尺寸，同一张图在不同尺寸下互不干扰。
static func fit_file(path: String, px: Vector2i) -> Texture2D:
	var key := "%s@%dx%d" % [path, px.x, px.y]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var img := _raw(path).duplicate() as Image
	if img == null:
		return null
	if img.get_width() != px.x or img.get_height() != px.y:
		img.resize(maxi(px.x, 1), maxi(px.y, 1), Image.INTERPOLATE_LANCZOS)
	var t := ImageTexture.create_from_image(img)
	_tex_cache[key] = t
	return t


## 读 art/icons/<name>.png（不带扩展名）
static func icon(name: String, px: Vector2i) -> Texture2D:
	return fit_file(P_ICONS + name + ".png", px)
