class_name Hud
extends Control

## 全部 UI 用代码画，风格照用户截图：
## 深色木框面板 + 米色文字 + 橙色高亮。

var main: Node

var _font: Font
var _font_bold: Font

var _hover_btn := -1
var _buttons: Array[Dictionary] = []
var _tooltip := ""
var _tooltip_pos := Vector2.ZERO

var _show_prio := false
var _show_help := false
var _help_tab := "ops"   # 说明面板的页签："ops" 操作 / "rules" 规则
var _help_scroll := 0.0  # 规则页滚动偏移
var _show_log := false
var _show_partner := false
var _show_ledger := false
var _show_guide := false
var _show_caravan := false
## 商铺面板（常驻，随时能开）与战斗面板（战斗场 + 道馆）
var _show_shop := false
var _show_battle := false
var _ask_area := Rect2i()          # 非空 = 正在问「要不要设立工作区」
var _show_area_confirm := false
var _log_scroll := 0
var _ledger_scroll := 0
var _ledger_filter := ""
## 建造菜单当前分类（`GameData.BUILD_CATS` 的 id）。空 = 还没选过，取第一组。
var _build_cat := ""


func setup(m: Node) -> void:
	main = m
	_font = _load_font("res://art/fonts/NotoSansSC.otf")
	_font_bold = _load_font("res://art/fonts/NotoSansSC-Bold.otf")
	mouse_filter = Control.MOUSE_FILTER_PASS
	size = get_viewport_rect().size
	position = Vector2.ZERO
	get_viewport().size_changed.connect(_on_vp_resize)


func _on_vp_resize() -> void:
	size = get_viewport_rect().size
	position = Vector2.ZERO


func _load_font(path: String) -> Font:
	return UiFont.reg()


func _process(_d: float) -> void:
	queue_redraw()


func _draw() -> void:
	_buttons.clear()
	_draw_top_bar()
	_draw_res_panel()
	_draw_todo_panel()
	_draw_bottom_bar()
	if _show_partner and main.selected != null:
		_draw_partner_card()
	if _show_prio:
		_draw_prio_panel()
	if _show_help:
		_draw_help()
	if _show_log:
		_draw_log_panel()
	if _show_ledger:
		_draw_ledger_panel()
	if _show_guide:
		_draw_guide_panel()
	if _show_caravan:
		_draw_caravan_panel()
	if _show_shop:
		_draw_shop_panel()
	if _show_battle:
		_draw_battle_panel()
	if _show_area_confirm:
		_draw_area_confirm()
	_draw_hover_tag()
	_draw_toast()
	# 战场画在**所有面板之上**（含 toast/tooltip）：战斗中不该被任何东西挡。
	# 它是最后一道，所以也不再接受点击穿透 —— 输入处理里 battle 非空时直接吞掉事件。
	_draw_battle_field()
	_draw_tooltip()


## 底部居中的操作提示（toast）。
##
## 为什么放在 HUD 而不是 main._draw()：main 是 Node2D，它的 _draw 用**世界坐标**，
## 而 toast 需要的是**屏幕坐标**（永远贴在窗口底部）。原来写在 main 里等于把
## 屏幕坐标当世界坐标用，相机一移动提示框就飘走。HUD 是 CanvasLayer 下的 Control，
## 天然就是屏幕空间。
func _draw_toast() -> void:
	if main == null:
		return
	var t := String(main._toast)
	var left := float(main._toast_t)
	if left <= 0.0 or t == "":
		return
	var fs := 14
	var font := _font_bold
	var sz := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var box := Rect2(Vector2((size.x - sz.x) * 0.5 - 16, size.y - 130),
		Vector2(sz.x + 32, sz.y + 18))
	var a := clampf(left, 0.0, 1.0)
	draw_rect(box, Color(0.08, 0.07, 0.06, 0.95 * a), true)
	draw_rect(box, Color(0.75, 0.62, 0.36, 0.9 * a), false, 1.0)
	draw_string(font, box.position + Vector2(16, sz.y + 5), t,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.93, 0.89, 0.80, a))


## 需求 6：鼠标下的可交互目标，在鼠标旁显示「动词 + 名字」的小标签。
##
## 为什么要单独做：高亮圈只能说明「这块地特殊」，不能说明「点了会发生什么」。
## 加了动作词之后，玩家扫过树就看到「采集 树」，扫过床就看到「睡觉 木床」，
## 不用先点一下试错。只在有选中精灵时显示（见 main._update_build_preview）。
func _draw_hover_tag() -> void:
	if main == null:
		return
	var verb := String(main._hover_verb)
	if verb == "":
		return
	var nm := String(main._hover_name)
	var label := ("%s · %s" % [verb, nm]) if nm != "" else verb
	var mp: Vector2 = get_local_mouse_position()
	var fs := 11
	var tw := _font_bold.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var r := Rect2(mp + Vector2(16, 14), Vector2(tw + 16.0, 22.0))
	# 贴边时翻到鼠标另一侧，别被屏幕裁掉
	if r.end.x > size.x - 4:
		r.position.x = mp.x - r.size.x - 16
	if r.end.y > size.y - 4:
		r.position.y = mp.y - r.size.y - 14
	draw_rect(r, Color(0.10, 0.09, 0.08, 0.94), true)
	draw_rect(r, GameData.C_ACCENT * Color(1, 1, 1, 0.85), false, 1.0)
	_text(r.position + Vector2(8, 15), label, fs, GameData.C_TEXT, true)


# ---------- 基础绘制 ----------

func _panel(r: Rect2, fill: Color = GameData.C_PANEL) -> void:
	draw_rect(r, fill, true)
	draw_rect(r, GameData.C_BORDER, false, 1.0)
	draw_rect(r.grow(-1), Color(1, 1, 1, 0.045), false, 1.0)


func _titlebar(r: Rect2, title: String, right: String = "") -> void:
	draw_rect(Rect2(r.position, Vector2(r.size.x, 20)), GameData.C_TITLEBAR, true)
	_text(r.position + Vector2(8, 15), title, 12, GameData.C_TEXT, true)
	if right != "":
		_text_r(r.end.x - 8, r.position.y + 15, right, 10, GameData.C_TEXT_DIM)


func _text(pos: Vector2, s: String, size: int = 12, col: Color = GameData.C_TEXT, bold: bool = false) -> void:
	var f := _font_bold if bold else _font
	draw_string(f, pos, s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


func _text_c(cx: float, y: float, s: String, size: int = 12, col: Color = GameData.C_TEXT, bold: bool = false) -> void:
	var f := _font_bold if bold else _font
	var w := f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(f, Vector2(cx - w * 0.5, y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


func _text_r(rx: float, y: float, s: String, size: int = 12, col: Color = GameData.C_TEXT, bold: bool = false) -> void:
	var f := _font_bold if bold else _font
	var w := f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(f, Vector2(rx - w, y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


func _bar(r: Rect2, v: float, col: Color) -> void:
	draw_rect(r, Color(0.06, 0.05, 0.04, 0.9), true)
	var w := r.size.x * clampf(v, 0.0, 1.0)
	if w > 0.5:
		draw_rect(Rect2(r.position, Vector2(w, r.size.y)), col, true)
		draw_rect(Rect2(r.position, Vector2(w, minf(2.0, r.size.y))), col.lightened(0.35), true)
	draw_rect(r, Color(0, 0, 0, 0.6), false, 1.0)


func _btn(id: int, r: Rect2, label: String, active: bool = false, enabled: bool = true, tip: String = "") -> void:
	var hov := _hover_btn == id
	var fill := Color(0.19, 0.16, 0.13, 0.97)
	if not enabled:
		fill = Color(0.12, 0.11, 0.10, 0.85)
	elif active:
		fill = Color(0.44, 0.31, 0.13, 0.98)
	elif hov:
		fill = Color(0.30, 0.25, 0.19, 0.98)
	draw_rect(r, fill, true)
	draw_rect(r.grow(-1), Color(1, 1, 1, 0.05), false, 1.0)
	var edge := GameData.C_ACCENT if (active or hov) and enabled else GameData.C_BORDER
	draw_rect(r, edge, false, 1.0)
	var col := GameData.C_TEXT if enabled else GameData.C_TEXT_DIM
	_text_c(r.position.x + r.size.x * 0.5, r.position.y + r.size.y * 0.5 + 4, label, 12, col, active)
	_buttons.append({"id": id, "rect": r, "enabled": enabled, "tip": tip})


func _draw_tooltip() -> void:
	if _tooltip == "":
		return
	var fs := 11
	var sz := _font.get_string_size(_tooltip, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var r := Rect2(_tooltip_pos + Vector2(16, 18), Vector2(sz.x + 12, sz.y + 8))
	if r.end.x > size.x - 4:
		r.position.x = size.x - 4 - r.size.x
	if r.end.y > size.y - 4:
		r.position.y = _tooltip_pos.y - r.size.y - 8
	draw_rect(r, Color(0.05, 0.04, 0.03, 0.97), true)
	draw_rect(r, GameData.C_BORDER, false, 1.0)
	draw_string(_font, r.position + Vector2(6, sz.y + 2), _tooltip, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
		GameData.C_TEXT)


# ---------- 顶栏 ----------

func _draw_top_bar() -> void:
	draw_rect(Rect2(0, 0, size.x, 34), Color(0.08, 0.07, 0.06, 0.97), true)
	draw_line(Vector2(0, 34), Vector2(size.x, 34), GameData.C_BORDER, 1.0)

	var p: Partner = main.selected
	if p == null and main.partners.size() > 0:
		p = main.partners[0]

	# ---- 左侧：一排精灵头像（照参考图）----
	# 参考图顶栏是一排头像，点谁选谁。这里最多显示 MAX_AV 个，超出用「+N」收尾，
	# 否则伙伴一多就会把右边的需求条挤爆。
	var MAX_AV := 8
	var av_x := 6.0
	var av_n: int = mini(main.partners.size(), MAX_AV)
	for i in av_n:
		var q: Partner = main.partners[i]
		var cr := Rect2(av_x, 4, 26, 26)
		var sel: bool = (q == p)
		draw_rect(cr, Color(0.14, 0.18, 0.13), true)
		draw_rect(cr, Species.star_color(q.stars) if sel else GameData.C_BORDER,
			false, 2.0 if sel else 1.0)
		_tex_fit(SpriteSet.fit_tex(q.key, Vector2i(cr.size - Vector2(6, 6))), cr.grow(-3))
		_buttons.append({"id": 700 + i, "rect": cr, "enabled": true,
			"tip": "%s · Lv.%d · %s" % [q.nickname, q.level, q.status_text()]})
		av_x += 30.0
	if main.partners.size() > MAX_AV:
		_text(Vector2(av_x, 21), "+%d" % (main.partners.size() - MAX_AV), 10,
			GameData.C_TEXT_DIM)

	if p == null:
		return

	# ---- 中间：当前选中精灵的名字 / 等级 / 状态 ----
	var ix := av_x + 10.0
	_text(Vector2(ix, 16), p.nickname, 13, GameData.C_TEXT, true)
	_text(Vector2(ix, 29), "Lv.%d · %s · %s" % [p.level, p.element, Species.star_text(p.stars)], 10,
		Species.star_color(p.stars))

	# 状态胶囊
	var st := p.status_text()
	var stw := _font.get_string_size(st, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
	var st_r := Rect2(ix + 116, 9, stw + 16, 17)
	draw_rect(st_r, Color(0.24, 0.19, 0.11, 0.95), true)
	draw_rect(st_r, GameData.C_ACCENT, false, 1.0)
	_text_c(st_r.position.x + st_r.size.x * 0.5, st_r.position.y + 13, st, 11, GameData.C_ACCENT)

	# 三条需求（跟在状态胶囊右边，避免和头像挤在一起）
	var bx := st_r.end.x + 12.0
	_need(bx, "饱食", p.hunger, GameData.C_GOOD)
	_need(bx + 116, "精力", p.energy, Color("6aa6d8"))
	_need(bx + 232, "心情", p.mood, Color("c9a0d8"))

	# 右侧速度
	var rx := size.x - 8.0
	var bw := 36.0
	var items := [["暂停", 100], ["1x", 101], ["2x", 102], ["3x", 103]]
	var x := rx
	for i in range(items.size() - 1, -1, -1):
		var lb: String = items[i][0]
		var id: int = items[i][1]
		x -= bw
		var active: bool = (id == 100 and Game.paused) or \
			(id != 100 and not Game.paused and absf(Game.speed - float(id - 100)) < 0.01)
		_btn(id, Rect2(x, 6, bw - 2, 22), lb, active)
		x -= 2
	x -= 10
	_text_r(x, 15, Game.time_string(), 13, GameData.C_TEXT, true)
	_text_r(x, 29, "第 %d 天" % Game.day, 10, GameData.C_TEXT_DIM)


func _need(x: float, label: String, v: float, col: Color) -> void:
	_text(Vector2(x, 14), label, 10, GameData.C_TEXT_DIM)
	_bar(Rect2(x + 30, 7, 66, 9), v, col)
	_text_r(x + 112, 29, "%d%%" % int(v * 100.0), 10, GameData.C_TEXT_DIM)


# ---------- 右上：营地物资 ----------

## 物资面板。
##
## 布局约束：右下角有伙伴详情卡（高 452），所以物资面板必须**压到 y≈206 以上**。
## 8 种物资用「单列 + 分组标题」会撑到 300px 高，把详情卡顶掉一半。
## 所以改成**两列网格 + 分类色条**：分类信息用每格左侧的 2px 色条表达，
## 不再占一整行标题 —— 既省高度，又保住了「分类可见」。
func _draw_res_panel() -> void:
	var groups := GameData.res_groups(Game.res)
	# 摊平成一维列表（保持分组顺序，分类色条跟着走）
	var flat: Array = []
	for g in groups:
		for it in g["items"]:
			flat.append({"id": String(it["id"]), "name": String(it["name"]),
				"color": it["color"], "cat": String(g["id"]), "cat_col": g["color"]})

	var w := 168.0
	var cols := 2
	var row_h := 18.0
	var nrows := int(ceil(float(flat.size()) / float(cols)))
	# +40 = 仓储行(16) + 账本按钮(16) + 商队按钮(18) 的合计高度（见函数末尾的 by/by+16/by+34）
	var h := 24.0 + float(nrows) * row_h + 8.0 + 58.0
	# 口粮天数（照参考图的「口粮约 32.1 天」）。算法：食物 1 份 = 1 单位，
	# 树果 3 份 = 1 单位，除以「伙伴数 × 每人每天 10 单位」。
	var days := Game.ration_days()
	if days >= 0:
		h += 15.0
	var r := Rect2(size.x - w - 8, 42, w, h)
	_panel(r)
	_titlebar(r, "营地物资", "共 %d 种" % flat.size())

	# 口粮行：标题栏下面单独一条，带分隔线，不和物资格挤在一起
	var top := 24.0
	if days >= 0:
		var dcol := GameData.C_GOOD
		if days <= 1:
			dcol = GameData.C_WARN
		elif days <= 3:
			dcol = Color("d8a24a")
		var ry := r.position.y + 24.0 + 11.0
		_text(Vector2(r.position.x + 8, ry), "口粮", 10, GameData.C_TEXT_DIM)
		_text_r(r.end.x - 8, ry, "约 %d 天" % days, 11, dcol, true)
		draw_line(Vector2(r.position.x + 6, ry + 4), Vector2(r.end.x - 6, ry + 4),
			Color(1, 1, 1, 0.06), 1.0)
		top += 15.0

	var col_w := (w - 12.0) / float(cols)
	for i in flat.size():
		var it: Dictionary = flat[i]
		var cx := r.position.x + 6.0 + float(i % cols) * col_w
		var cy := r.position.y + top + float(i / cols) * row_h
		var cell := Rect2(cx, cy, col_w - 2.0, row_h - 1.0)
		# 分类色条
		draw_rect(Rect2(cell.position, Vector2(2, cell.size.y - 3)), it["cat_col"], true)
		var id := String(it["id"])
		var n := int(Game.res.get(id, 0))
		var ico := GameData.res_icon(id, Vector2i(13, 13))
		if ico:
			_tex_fit(ico, Rect2(cx + 5, cy + 2, 13, 13))
		else:
			draw_circle(Vector2(cx + 11, cy + 8), 4.0, it["color"])
		_text(Vector2(cx + 21, cy + 12), String(it["name"]), 10,
			GameData.C_TEXT if n > 0 else Color(0.5, 0.47, 0.43))
		var nc := GameData.C_TEXT if n > 0 else Color(0.45, 0.42, 0.38)
		_text_r(cx + col_w - 8.0, cy + 12, str(n), 10, nc, n > 0)

	# 底部：仓储上限 + 账本按钮
	var by := r.end.y - 38.0
	draw_line(Vector2(r.position.x + 6, by - 4), Vector2(r.end.x - 6, by - 4), Color(1, 1, 1, 0.07), 1.0)
	_text(Vector2(r.position.x + 8, by + 11), "仓储", 10, GameData.C_TEXT_DIM)
	if Game.store_cap > 0:
		var used := 0
		for k in Game.res.keys():
			if GameData.res_cat(String(k)) == "food":
				used += int(Game.res[k])
		var over := used > Game.store_cap
		_text_r(r.end.x - 8, by + 11, "%d / %d" % [used, Game.store_cap], 10,
			GameData.C_WARN if over else GameData.C_GOOD, true)
	else:
		_text_r(r.end.x - 8, by + 11, "无上限", 10, GameData.C_TEXT_DIM)
	_btn(230, Rect2(r.position.x + 6, by + 16, w - 12, 16), "物资账本",
		_show_ledger, true, "查看每种物资的来源与去向（最近 100 条）")

	# 商队入口。没商队时按钮变灰 —— 玩家一眼就知道「现在卖不了」，
	# 不用点进去看空面板才知道。
	var act := Caravan.is_active(Game.day, Game.hour)
	var until := Caravan.hours_until_next(Game.day, Game.hour)
	_btn(233, Rect2(r.position.x + 6, by + 34, w - 12, 16),
		("商队 · 可交易" if act else "商队 · %d 小时后" % until),
		_show_caravan, act,
		("商队正在营地，点击卖东西换金币" if act else
			"下一支商队还有 %d 游戏小时（约 %d 分钟）" % [until, until]))


func _tex_fit(t: Texture2D, r: Rect2) -> void:
	if t == null:
		return
	var isz := t.get_size()
	if isz.x <= 0 or isz.y <= 0:
		return
	var sc := minf(r.size.x / isz.x, r.size.y / isz.y)
	var ds := isz * sc
	draw_texture_rect(t, Rect2(r.position + (r.size - ds) * 0.5, ds), false)


# ---------- 左上：待办 ----------

func _draw_todo_panel() -> void:
	var x := 8.0
	var y := 42.0
	var w := 196.0

	var pend := _pending_builds()
	var head := Rect2(x, y, w, 22)
	_panel(head, GameData.C_PANEL_SOFT)
	_text(Vector2(x + 8, y + 15), "营地待办 · %d 项" % pend, 12, GameData.C_ACCENT, true)
	if pend > 0:
		_text_r(x + w - 8, y + 15, "建造中 %d" % pend, 10, GameData.C_TEXT_DIM)

	var lines := _todo_lines()
	var body := Rect2(x, y + 24, w, 12.0 + lines.size() * 17.0)
	_panel(body)
	var ty := body.position.y + 15
	for ln in lines:
		_text(Vector2(x + 9, ty), "·", 11, GameData.C_ACCENT)
		_text(Vector2(x + 19, ty), String(ln), 11, GameData.C_TEXT_DIM)
		ty += 17


func _pending_builds() -> int:
	var n := 0
	for c in main.world.buildings.keys():
		var b: Dictionary = main.world.buildings[c]
		if b["cell"] == c and not b["done"]:
			n += 1
	return n


func _todo_lines() -> Array:
	var out := []
	var p: Partner = main.selected
	if p == null and main.partners.size() > 0:
		p = main.partners[0]
	if p == null:
		return ["等待伙伴…"]
	if not main.has_bed():
		out.append("建一张木床")
	if main.world.buildings.is_empty():
		out.append("先放一个储物箱")
	if int(Game.res.get("wood", 0)) < 10:
		out.append("木材不足，去砍树")
	if int(Game.res.get("food", 0)) <= 2 and int(Game.res.get("berry", 0)) <= 6:
		out.append("食物不够了")
	if p.hunger < 0.35:
		out.append("%s 饿了" % p.nickname)
	if p.energy < 0.30:
		out.append("%s 很累" % p.nickname)
	if out.is_empty():
		out.append("一切正常")
	return out


# ---------- 右下：精灵详情卡 ----------

## 六维定义：标签 / 字段 / 颜色 / 雷达图角度（从正上方顺时针 60° 一格）
const STAT_DEFS := [
	{"label": "HP", "key": "hp", "col": Color("8fbf6a")},
	{"label": "攻击", "key": "atk", "col": Color("d8624a")},
	{"label": "防御", "key": "def", "col": Color("c9a45c")},
	{"label": "特攻", "key": "spa", "col": Color("5aa8d8")},
	{"label": "特防", "key": "spd", "col": Color("7fa8c9")},
	{"label": "速度", "key": "spe", "col": Color("b07fd8")},
]

## 战力评级：**只用来给数字上色**，不再显示 SS/传说级 这种标签。
##
## 原因（用户 m01581 明确要求）：星级已经由右上角 ★ 系统表达，
## 再挂一个 SS/传说级 是重复信息，而且和星级容易打架。
## 现在只用颜色区分强弱：越高越亮眼。
static func power_color(power: int) -> Color:
	if power >= 40000:
		return Color("f0c040")
	if power >= 15000:
		return Color("e8a0d8")
	if power >= 6000:
		return Color("d8a24a")
	if power >= 2000:
		return Color("7fc25a")
	if power >= 800:
		return Color("5aa8d8")
	return Color("9a9a9a")


func _draw_partner_card() -> void:
	var p: Partner = main.selected
	if p == null:
		return
	var sp := Species.info(p.key)
	if sp.is_empty():
		return

	var w := 320.0
	var h := 452.0
	var x := size.x - w - 8
	var y := size.y - h - 62
	var r := Rect2(x, y, w, h)
	_panel(r)

	var el := Species.element_color(p.element)
	var scol := Species.star_color(p.stars)

	# 标题栏：名字 + 星级
	draw_rect(Rect2(r.position, Vector2(r.size.x, 22)), GameData.C_TITLEBAR, true)
	draw_rect(Rect2(r.position, Vector2(4, 22)), el, true)
	_text(Vector2(x + 10, y + 16), "%s" % p.nickname, 13, GameData.C_TEXT, true)
	_text_r(r.end.x - 8, y + 16, Species.star_text(p.stars), 12, scol, true)

	# ---- 立绘 + 基本信息 ----
	var box := Rect2(x + 8, y + 28, 84, 84)
	draw_rect(box, Color(0.13, 0.17, 0.12), true)
	draw_rect(box, Color(0.30, 0.27, 0.22, 0.9), false, 1.0)
	_tex_fit(SpriteSet.fit_tex(p.key, Vector2i(box.size - Vector2(8, 8))), box.grow(-4))

	var ix := x + 100
	_text(Vector2(ix, y + 42), "属性", 10, GameData.C_TEXT_DIM)
	var chip := Rect2(ix + 34, y + 32, 40, 15)
	draw_rect(chip, Color(el.r * 0.35, el.g * 0.35, el.b * 0.35, 0.95), true)
	draw_rect(chip, el, false, 1.0)
	_text_c(chip.position.x + 20, chip.position.y + 12, p.element, 10, el, true)
	_text(Vector2(ix, y + 64), "等级", 10, GameData.C_TEXT_DIM)
	_text(Vector2(ix + 34, y + 64), "Lv.%d" % p.level, 11, GameData.C_TEXT, true)
	_text(Vector2(ix, y + 82), "星级", 10, GameData.C_TEXT_DIM)
	_text(Vector2(ix + 34, y + 82), "%d 星" % p.stars, 11, scol, true)
	_text(Vector2(ix, y + 100), "特性", 10, GameData.C_TEXT_DIM)
	_text(Vector2(ix + 34, y + 100), String(sp.get("ability", "—")), 10, GameData.C_TEXT)

	# ---- 战力条：只显示数字，不显示 SS/传说级 标签 ----
	# 数字用等宽感强的粗体，右对齐到面板右边缘，越强颜色越亮。
	var power := Species.power(sp)
	var pcol := power_color(power)
	var pw_y := y + 120
	var pr := Rect2(x + 8, pw_y, w - 16, 30)
	draw_rect(pr, Color(0.14, 0.12, 0.10, 0.85), true)
	draw_rect(Rect2(pr.position, Vector2(3, pr.size.y)), pcol, true)
	# 一行放完：左「战力」标签，右大数字。不写副标题，避免和下面的「六维」标题挤在一起。
	_text(Vector2(x + 18, pw_y + 20), "战力", 11, GameData.C_ACCENT, true)
	_text_r(r.end.x - 10, pw_y + 23, str(power), 20, pcol, true)

	# ---- 六维雷达图 ----
	# 布局：左半边雷达（圆心 x+56，半径 38），右半边六行数值（x+116 起，行高 15）。
	# 雷达不画文字标签，所以半径可以放大到 38 而不会与列表重叠。
	var ry := y + 164
	_text(Vector2(x + 8, ry), "六维", 11, GameData.C_ACCENT, true)
	_text_r(r.end.x - 8, ry, "合计 %d / %d" % [Species.stat_total(sp), Species.MAX_TOTAL], 10,
		GameData.C_TEXT_DIM)
	draw_line(Vector2(x + 8, ry + 4), Vector2(x + w - 8, ry + 4), Color(1, 1, 1, 0.07), 1.0)

	_draw_radar(Vector2(x + 56, ry + 50), 38.0, sp, scol)

	var lx := x + 116
	var ly := ry + 10
	for i in STAT_DEFS.size():
		var d: Dictionary = STAT_DEFS[i]
		var v := int(sp.get(String(d["key"]), 0))
		var col: Color = d["col"]
		# 底槽 + 填充：条本身用提亮后的颜色，深色底上才看得清
		var br := Rect2(lx + 28, ly + 1, 98, 8)
		draw_rect(br, Color(0.07, 0.06, 0.05, 0.95), true)
		var fw := br.size.x * clampf(float(v) / float(Species.MAX_STAT), 0.0, 1.0)
		if fw > 0.5:
			draw_rect(Rect2(br.position, Vector2(fw, br.size.y)), col.lightened(0.18), true)
			draw_rect(Rect2(br.position, Vector2(fw, 2.0)), col.lightened(0.55), true)
		draw_rect(br, Color(0, 0, 0, 0.55), false, 1.0)
		_text(Vector2(lx, ly + 9), String(d["label"]), 10, GameData.C_TEXT_DIM)
		_text_r(lx + 170, ly + 9, str(v), 10, GameData.C_TEXT, true)
		ly += 15

	# ---- 状态条 ----
	var ny := y + 268
	_text(Vector2(x + 8, ny), "状态", 11, GameData.C_ACCENT, true)
	draw_line(Vector2(x + 8, ny + 4), Vector2(x + w - 8, ny + 4), Color(1, 1, 1, 0.07), 1.0)
	_card_bar2(x + 8, ny + 10, "饱食", p.hunger, GameData.C_GOOD, w - 62)
	_card_bar2(x + 8, ny + 28, "精力", p.energy, Color("6aa6d8"), w - 62)
	_card_bar2(x + 8, ny + 46, "心情", p.mood, Color("c9a0d8"), w - 62)

	# ---- 营地生存：生活技能 ----
	# 参考图的详情卡是「战斗档案 + 营地生存」两段式，第二段里有生活技能 /
	# 专长岗位 / 排班 / 特质。这里先把最能驱动玩法的一项 —— 生活技能 —— 放进来，
	# 用一行小胶囊表示，不额外占高度（卡片高度已经被物资面板卡死了）。
	var sy := y + 322
	_text(Vector2(x + 8, sy + 9), "生活技能", 10, GameData.C_ACCENT, true)
	var chip_x := x + 62.0
	for wid in ["harvest", "build", "farm"]:
		var lv := int(p.skills.get(wid, 0))
		var cw := 62.0
		var cr := Rect2(chip_x, sy, cw, 13)
		draw_rect(cr, Color(0.16, 0.14, 0.11, 0.95), true)
		draw_rect(cr, GameData.work_color(wid).darkened(0.25), false, 1.0)
		_text(Vector2(cr.position.x + 4, sy + 10), GameData.work_name(wid), 9, GameData.C_TEXT_DIM)
		_text_r(cr.end.x - 4, sy + 10, "Lv.%d" % lv, 9, GameData.C_TEXT, true)
		chip_x += cw + 4.0

	# ---- 图鉴 ----
	# 按钮改成两行后底部只剩 2 行图鉴的高度，所以这里限 2 行（原来 3 行会被按钮压住）。
	var dy := y + 352
	_text(Vector2(x + 8, dy), "图鉴", 11, GameData.C_ACCENT, true)
	draw_line(Vector2(x + 8, dy + 4), Vector2(x + w - 8, dy + 4), Color(1, 1, 1, 0.07), 1.0)
	_wrapped(Vector2(x + 8, dy + 15), String(sp.get("desc", "")), w - 16, 10,
		GameData.C_TEXT_DIM, 13, 2)

	# ---- 按钮 ----
	# 需求：四个按钮下面要加「喂食 / 强制休息」。
	# 6 个按钮挤一行会窄到点不准，所以排成两行三列（每格 96 宽，8 间隙，
	# 刚好 96*3+8*2 = 304 = 卡片内宽）。
	var bw2 := 96.0
	var gap2 := 8.0
	var bx0 := x + 8.0
	var by1 := y + h - 52.0
	var by2 := y + h - 28.0
	_btn(204, Rect2(bx0, by1, bw2, 20), "喂食",
		false, p.hunger < 0.999,
		"立刻喂它：有食物用食物（饱食+55%），没有就用 3 树果（+38%）。")
	_btn(205, Rect2(bx0 + bw2 + gap2, by1, bw2, 20), "强制休息",
		p.state == Partner.State.SLEEP, p.energy < 0.999,
		"立刻躺下休息，不需要床，也不管现在在干什么。精力回满后自动起身。")
	_btn(200, Rect2(bx0 + (bw2 + gap2) * 2.0, by1, bw2, 20), "优先级", _show_prio)

	_btn(201, Rect2(bx0, by2, bw2, 20), "说明", _show_help)
	_btn(203, Rect2(bx0 + bw2 + gap2, by2, bw2, 20), "放生",
		false, true, "放归这只伙伴。它会离开营地，建筑归属会一并解除。")
	_btn(202, Rect2(bx0 + (bw2 + gap2) * 2.0, by2, bw2, 20), "关闭", false)


## 数字格式化：12345 → 1.2万
func _fmt_num(n: int) -> String:
	if n >= 100000:
		return "%d万" % int(n / 10000)
	if n >= 10000:
		return "%.1f万" % (float(n) / 10000.0)
	return str(n)


## 六边形雷达图。
##
## 为什么用六边形而不是条形图：六维是**六个互相独立的维度**，条形图只能比大小，
## 六边形能一眼看出「形状」—— 是速攻型（速度尖）还是坦克型（防御厚）。
##
## 填充色用**星级色**（需求要求），边框用同色加亮，网格线保持低对比度不抢视线。
func _draw_radar(center: Vector2, radius: float, sp: Dictionary, fill: Color) -> void:
	var n := 6
	# 背景：3 层网格六边形 + 6 条轴线
	for ring in [0.33, 0.66, 1.0]:
		var pts := PackedVector2Array()
		for i in n:
			# 从正上方开始，顺时针每 60° 一个顶点
			var a := -PI * 0.5 + TAU * float(i) / float(n)
			pts.append(center + Vector2(cos(a), sin(a)) * radius * float(ring))
		pts.append(pts[0])
		draw_polyline(pts, Color(1, 1, 1, 0.10 if ring < 1.0 else 0.18), 1.0, true)
	for i in n:
		var a := -PI * 0.5 + TAU * float(i) / float(n)
		draw_line(center, center + Vector2(cos(a), sin(a)) * radius, Color(1, 1, 1, 0.08), 1.0)

	# 数据多边形
	var poly := PackedVector2Array()
	for i in n:
		var d: Dictionary = STAT_DEFS[i]
		var v := clampf(float(int(sp.get(String(d["key"]), 0))) / float(Species.MAX_STAT), 0.0, 1.0)
		# 给个下限，免得 0 值时多边形塌成一个点看不见
		v = maxf(v, 0.04)
		var a := -PI * 0.5 + TAU * float(i) / float(n)
		poly.append(center + Vector2(cos(a), sin(a)) * radius * v)
	# 填充（半透明，用星级色）
	var fill_c := Color(fill.r, fill.g, fill.b, 0.32)
	draw_colored_polygon(poly, fill_c)
	# 描边（星级色不透明）
	var outline := poly.duplicate()
	outline.append(poly[0])
	draw_polyline(outline, Color(fill.r, fill.g, fill.b, 0.95), 1.5, true)
	# 顶点小圆点
	for pt in poly:
		draw_circle(pt, 1.8, fill)

	# 不画文字标签：右侧数值列表已经逐行列出「HP 攻击 防御 特攻 特防 速度」，
	# 雷达上再标一遍会与列表文字重叠。雷达负责「看形状」，列表负责「看数值」。


## 状态条（优化版）：圆角槽 + 渐变色填充 + 中间百分比 + 右侧数值
func _card_bar2(x: float, y: float, label: String, v: float, col: Color, w: float) -> void:
	_text(Vector2(x, y + 10), label, 10, GameData.C_TEXT_DIM)
	var bx := x + 34.0
	var bw := w - 34.0 - 34.0
	# 槽
	draw_rect(Rect2(bx, y + 2, bw, 9), Color(0.08, 0.07, 0.06, 0.9), true)
	draw_rect(Rect2(bx, y + 2, bw, 9), Color(1, 1, 1, 0.10), false, 1.0)
	# 填充：左深右亮，做出一点立体感
	var vv := clampf(v, 0.0, 1.0)
	if vv > 0.001:
		var fill_w := bw * vv
		draw_rect(Rect2(bx + 1, y + 3, fill_w - 2, 7), col, true)
		draw_rect(Rect2(bx + 1, y + 3, fill_w - 2, 3), Color(col.r, col.g, col.b, 1.0).lightened(0.22), true)
	# 25/50/75 刻度（细线，不抢视线）
	for t in [0.25, 0.5, 0.75]:
		var tx := bx + bw * float(t)
		draw_line(Vector2(tx, y + 2), Vector2(tx, y + 11), Color(0, 0, 0, 0.35), 1.0)
	# 数值
	var pct := int(round(vv * 100.0))
	var col_t := GameData.C_TEXT if vv > 0.3 else GameData.C_WARN
	_text_r(x + w, y + 10, "%d%%" % pct, 10, col_t, true)


## 简易自动换行（按字符宽度切，中文没有空格也能断）
func _wrapped(pos: Vector2, s: String, max_w: float, fs: int, col: Color, line_h: float, max_lines: int) -> void:
	if s == "":
		return
	var cur := ""
	var lines: Array[String] = []
	for i in s.length():
		var ch := s[i]
		var test := cur + ch
		if _font.get_string_size(test, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > max_w and cur != "":
			lines.append(cur)
			cur = ch
			if lines.size() >= max_lines:
				break
		else:
			cur = test
	if cur != "" and lines.size() < max_lines:
		lines.append(cur)
	var y := pos.y
	for i in lines.size():
		var ln := lines[i]
		if i == max_lines - 1 and i < lines.size() - 1:
			ln += "…"
		draw_string(_font, Vector2(pos.x, y), ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
		y += line_h


func _card_bar(x: float, y: float, label: String, v: float, col: Color, w: float) -> void:
	_text(Vector2(x, y + 9), label, 10, GameData.C_TEXT_DIM)
	_bar(Rect2(x + 34, y, w - 34, 10), v, col)


# ---------- 工作优先级 ----------

func _draw_prio_panel() -> void:
	var p: Partner = main.selected
	if p == null:
		return
	# 需求 1：**所有工作都要列出来**。列清单来自 GameData.WORK_IDS，
	# 所以以后在 data.gd 里加一种工作，这个面板自动多一列，不用改 UI 代码。
	var keys: Array = GameData.WORK_IDS
	var w := 560.0
	var h := 300.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.5), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.10, 0.09, 0.08, 0.99))
	_titlebar(r, "工作优先级 · %s" % p.nickname, "")
	_btn(210, Rect2(x + w - 58, y + 2, 50, 16), "关闭", false)

	var cw := (w - 96.0) / float(keys.size())
	var hy := y + 46
	_text(Vector2(x + 12, hy), "伙伴", 11, GameData.C_TEXT_DIM)
	for i in keys.size():
		var wid: String = keys[i]
		var wcol: Color = GameData.work_color(wid)
		_text_c(x + 88 + cw * i + cw * 0.5, hy, GameData.work_name(wid), 11, wcol, true)

	var ry := hy + 12
	_text(Vector2(x + 12, ry + 16), p.nickname, 11)
	for i in keys.size():
		var k: String = keys[i]
		var v := int(p.priorities.get(k, GameData.work_default_prio(k)))
		var label: String = ["不做", "高", "中", "低"][clampi(v, 0, 3)]
		var bx := x + 88 + cw * i + 4
		_btn(300 + i, Rect2(bx, ry, cw - 8, 24), label, v == 1,
			true, GameData.work_desc(k))

	# 每种工作一行说明（需求 2：要让玩家知道精灵在干什么、按什么逻辑挑）
	var ly := ry + 46
	_text(Vector2(x + 12, ly), "每种工作做什么", 11, GameData.C_ACCENT, true)
	ly += 4
	for k in keys:
		ly += 17
		var wcol2: Color = GameData.work_color(k)
		draw_rect(Rect2(x + 12, ly - 9, 3, 11), wcol2, true)
		_text(Vector2(x + 20, ly), GameData.work_name(k), 10, wcol2, true)
		_text(Vector2(x + 74, ly), GameData.work_desc(k), 10, GameData.C_TEXT_DIM)

	var fy := y + h - 46
	draw_line(Vector2(x + 12, fy - 8), Vector2(x + w - 12, fy - 8), Color(1, 1, 1, 0.07), 1.0)
	_text(Vector2(x + 12, fy), "点击切换：高 → 中 → 低 → 不做。优先级高的工作先做，「不做」完全不参与。", 10, GameData.C_TEXT_DIM)
	_text(Vector2(x + 12, fy + 16), "挑活公式：得分 = 优先级×10 + 距离 + 冷却×7，取分最低的。", 10, GameData.C_TEXT_DIM)
	_text(Vector2(x + 12, fy + 32), "饿了(<14%)会打断一切先吃饭；没吃的就去做饭，做不了才去睡。", 10, GameData.C_TEXT_DIM)


# ---------- 纪事 ----------

func _draw_log_panel() -> void:
	var w := 420.0
	var h := 380.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.5), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.10, 0.09, 0.08, 0.99))
	_titlebar(r, "纪事", "共 %d 条" % Game.logs.size())
	_btn(220, Rect2(x + w - 58, y + 2, 50, 16), "关闭", false)

	var logs: Array = Game.logs
	if logs.is_empty():
		_text(Vector2(x + 14, y + 48), "还没有任何记录。", 11, GameData.C_TEXT_DIM)
		return

	var list := Rect2(x + 8, y + 26, w - 16, h - 62)
	draw_rect(list, Color(0.06, 0.05, 0.04, 0.75), true)
	draw_rect(list, Color(0.22, 0.19, 0.16, 0.9), false, 1.0)

	var line_h := 17.0
	var visible := int(list.size.y / line_h)
	var total := logs.size()
	var max_scroll := maxi(0, total - visible)
	_log_scroll = clampi(_log_scroll, 0, max_scroll)
	var start := max_scroll - _log_scroll
	if start < 0:
		start = 0
	var ty := list.position.y + 14
	for i in range(start, mini(total, start + visible)):
		var e: Dictionary = logs[i]
		var kind := String(e.get("kind", "info"))
		var col := GameData.C_TEXT_DIM
		match kind:
			"harvest": col = Color("a8cf82")
			"build": col = Color("8fc0e0")
			"farm": col = Color("d8a8c8")
			"cook": col = Color("e8c88a")
			"day": col = Color("e8b070")
			"story": col = Color("d8c8a8")
			"order": col = Color("f0c060")
			"warn": col = Color("e08a6a")
			_:
				col = GameData.C_TEXT_DIM
		var stamp := "%02d:%02d" % [int(e.get("hour", 0)), int(e.get("minute", 0))]
		_text(Vector2(list.position.x + 6, ty), stamp, 9, Color(0.55, 0.50, 0.44))
		_text(Vector2(list.position.x + 44, ty), String(e.get("text", "")), 11, col)
		ty += line_h

	_text(Vector2(x + 12, y + h - 10), "滚轮翻页 · 记录自动保留最近 200 条", 9, GameData.C_TEXT_DIM)


# ---------- 物资账本 ----------

## 物资账本：每种物资的每一次进出都记一行，可溯源到「谁、什么时候、为什么」。
##
## 为什么需要它：物资种类一多，玩家会困惑「我的木材去哪了」。
## 账本把「不可见的数值变化」变成「可见的流水」，这是模拟经营类游戏的核心可信度来源。
func _draw_ledger_panel() -> void:
	var w := 520.0
	var h := 400.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.5), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.10, 0.09, 0.08, 0.99))
	_titlebar(r, "物资账本", "最近 %d 条" % Game.ledger.size())
	_btn(231, Rect2(x + w - 58, y + 2, 50, 16), "关闭", false)

	# 筛选条：全部 + 各资源
	var fx := x + 8.0
	_btn(240, Rect2(fx, y + 24, 46, 18), "全部", _ledger_filter == "")
	fx += 50
	for rid in GameData.RES_DEFS.keys():
		var nm := GameData.res_name(String(rid))
		var bw := _font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x + 16.0
		if fx + bw > x + w - 8:
			break
		var idx := GameData.RES_DEFS.keys().find(rid)
		_btn(250 + idx, Rect2(fx, y + 24, bw, 18), nm, _ledger_filter == String(rid))
		fx += bw + 4

	var list := Rect2(x + 8, y + 48, w - 16, h - 86)
	draw_rect(list, Color(0.06, 0.05, 0.04, 0.75), true)
	draw_rect(list, Color(0.22, 0.19, 0.16, 0.9), false, 1.0)

	var rows: Array = Game.ledger_of(_ledger_filter, Game.LEDGER_MAX)
	if rows.is_empty():
		_text(Vector2(list.position.x + 10, list.position.y + 20), "还没有任何物资变动记录。",
			11, GameData.C_TEXT_DIM)
		_text(Vector2(x + 12, y + h - 10), "滚轮翻页", 9, GameData.C_TEXT_DIM)
		return

	var line_h := 17.0
	var visible := int(list.size.y / line_h)
	var total := rows.size()
	var max_scroll := maxi(0, total - visible)
	_ledger_scroll = clampi(_ledger_scroll, 0, max_scroll)
	var start := max_scroll - _ledger_scroll
	if start < 0:
		start = 0

	# 表头
	var hy := list.position.y + 13
	_text(Vector2(list.position.x + 6, hy), "时间", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(list.position.x + 58, hy), "物资", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(list.position.x + 116, hy), "变化", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(list.position.x + 176, hy), "余额", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(list.position.x + 228, hy), "来源 / 去向", 9, Color(0.50, 0.46, 0.40))
	draw_line(Vector2(list.position.x + 4, hy + 5), Vector2(list.end.x - 4, hy + 5),
		Color(1, 1, 1, 0.10), 1.0)

	var ty := hy + 20
	for i in range(start, mini(total, start + visible - 1)):
		var e: Dictionary = rows[i]
		var rid := String(e.get("res", ""))
		var delta := int(e.get("delta", 0))
		var before := int(e.get("before", 0))
		var after := int(e.get("after", 0))
		var dcol := GameData.C_GOOD if delta > 0 else GameData.C_WARN
		var sign_s := ("+%d" % delta) if delta > 0 else str(delta)
		var stamp := "D%d %02d:%02d" % [int(e.get("day", 1)),
			int(e.get("hour", 0)), int(e.get("minute", 0))]
		_text(Vector2(list.position.x + 6, ty), stamp, 9, Color(0.55, 0.50, 0.44))
		# 物资名 + 色点
		draw_circle(Vector2(list.position.x + 62, ty - 3), 3.0,
			GameData.RES_DEFS.get(rid, {}).get("color", Color("8a8a8a")))
		_text(Vector2(list.position.x + 69, ty), GameData.res_name(rid), 10, GameData.C_TEXT)
		_text(Vector2(list.position.x + 116, ty), sign_s, 10, dcol, true)
		_text(Vector2(list.position.x + 176, ty), "%d→%d" % [before, after], 9, GameData.C_TEXT_DIM)
		var why := String(e.get("reason", ""))
		var who := String(e.get("src", ""))
		var line := why if who == "" else "%s · %s" % [why, who]
		_text(Vector2(list.position.x + 228, ty), line, 10, Color(0.72, 0.68, 0.62))
		ty += line_h

	_text(Vector2(x + 12, y + h - 10),
		"滚轮翻页 · 每种物资的来源与去向都在这里 · 保留最近 %d 条" % Game.LEDGER_MAX,
		9, GameData.C_TEXT_DIM)


# ---------- 商队 ----------

## 商队面板。**只在商队停留期内能打开**，所以这里不用判断「有没有商队」——
## 打开按钮本身在营地物资面板里，没商队时是灰的。
##
## 布局：一行一种物资 = 图标 + 名字 + 单价 + 库存 + 「卖 N」按钮。
## 为什么不做「输入数量」：这个原型的输入处理全在 _gui_input 里手写，
## 加文本框要处理焦点/光标/退格，收益远小于成本。
## 用「卖 1 / 卖满」两个按钮已经覆盖真实用法（凑够钱就走，或者一次清空）。
func _draw_caravan_panel() -> void:
	var w := 420.0
	# 高度按内容算死：6 行收购（22/行）+ 2 行货架（34/行）+ 标题与页脚。
	# 之前是 330，加了货架之后必须跟着长，否则货架会被页脚盖住。
	var h := 362.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.5), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.10, 0.09, 0.08, 0.99))

	var n := Caravan.number_at(Game.day, Game.hour)
	# **不要用 _titlebar 的右侧文字**：它右对齐到 r.end.x-8，而「关闭」按钮
	# 就占着那块（x+w-58 .. x+w-8），两者必然重叠、文字被按钮盖掉。
	# 金币改放到下面那行的右端。
	_titlebar(r, "商队 · 第 %d 次" % n)
	_btn(232, Rect2(x + w - 58, y + 2, 50, 16), "关闭", false)

	# 一句话说明这次收什么（文案来自 Caravan.pitch）
	_text(Vector2(x + 10, y + 40), Caravan.pitch(n), 10, Color(0.72, 0.68, 0.62))
	_text_r(r.end.x - 10, y + 40, "你有 %d 金" % int(Game.res.get("gold", 0)),
		10, GameData.C_ACCENT, true)
	draw_line(Vector2(x + 8, y + 47), Vector2(x + w - 8, y + 47), Color(1, 1, 1, 0.10), 1.0)

	# ---------------- 上半：卖 ----------------
	_text(Vector2(x + 10, y + 58), "收购", 9, GameData.C_ACCENT, true)
	_text_r(r.end.x - 10, y + 58, "本次收货额度剩 %d 金" % Game.caravan_gold_left(),
		9, GameData.C_TEXT_DIM)
	# 表头
	var hy := y + 76.0
	_text(Vector2(x + 12, hy), "物资", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(x + 150, hy), "单价", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(x + 200, hy), "库存", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(x + 268, hy), "最多能卖", 9, Color(0.50, 0.46, 0.40))

	var left := Game.caravan_gold_left()
	var ty := hy + 18.0
	var row := 0
	for rid in GameData.RES_DEFS.keys():
		var id := String(rid)
		if not Caravan.accepts(id):
			continue
		var have := int(Game.res.get(id, 0))
		var pr := Caravan.price(id)
		var can := Caravan.max_sellable(id, have, left)
		var col := GameData.C_TEXT if have > 0 else Color(0.45, 0.42, 0.38)
		draw_circle(Vector2(x + 18, ty - 3), 3.0,
			GameData.RES_DEFS.get(id, {}).get("color", Color("8a8a8a")))
		_text(Vector2(x + 25, ty), GameData.res_name(id), 11, col)
		_text(Vector2(x + 150, ty), "%d 金" % pr, 10, GameData.C_TEXT_DIM)
		_text(Vector2(x + 200, ty), str(have), 10, col)
		_text(Vector2(x + 268, ty), str(can), 10,
			GameData.C_GOOD if can > 0 else GameData.C_TEXT_DIM, can > 0)
		# 两个按钮：卖 1 / 卖满。卖满用 can 而不是 have —— 钱包不够时按库存卖会失败。
		_btn(260 + row * 2, Rect2(x + 320, ty - 12, 34, 15), "卖1",
			false, can >= 1, "卖 1 个，得 %d 金" % pr)
		_btn(261 + row * 2, Rect2(x + 358, ty - 12, 46, 15), "卖满",
			false, can >= 1, "卖 %d 个，得 %d 金" % [can, Caravan.payout(id, can)])
		ty += 22.0
		row += 1

	# ---------------- 下半：买 ----------------
	#
	# 这一段是金币**唯一的主动出口**。设计要点（详见 caravan.gd 的 SHELF 注释）：
	# 只卖营地造不出来的东西，否则「卖木材 → 买木材」就成套利了。
	var dy := ty + 2.0
	draw_line(Vector2(x + 8, dy), Vector2(x + w - 8, dy), Color(1, 1, 1, 0.10), 1.0)
	_text(Vector2(x + 10, dy + 15), "货架", 9, GameData.C_ACCENT, true)
	_text(Vector2(x + 40, dy + 15), "只卖营地造不出来的东西 · 买蛋直接得一只伙伴",
		9, GameData.C_TEXT_DIM)

	var gold := int(Game.res.get("gold", 0))
	var sy := dy + 30.0
	var srow := 0
	for gid in Caravan.SHELF_ORDER:
		var good: Dictionary = Caravan.SHELF[gid]
		var gpr := int(good.get("price", 0))
		var afford := gold >= gpr
		var gc := GameData.C_TEXT if afford else Color(0.45, 0.42, 0.38)
		_text(Vector2(x + 25, sy), String(good.get("name", gid)), 11, gc, true)
		_text(Vector2(x + 25, sy + 13), String(good.get("desc", "")), 9,
			GameData.C_TEXT_DIM)
		_text(Vector2(x + 300, sy), "%d 金" % gpr, 10,
			GameData.C_ACCENT if afford else GameData.C_TEXT_DIM)
		_btn(290 + srow, Rect2(x + 350, sy - 11, 56, 17), "买",
			false, afford,
			("买下 %s，花 %d 金" % [String(good.get("name", gid)), gpr]) if afford
				else "金币不够（要 %d，有 %d）" % [gpr, gold])
		sy += 34.0
		srow += 1

	# 底部：下次来的时间（用游戏小时换算成实时分钟，玩家才有体感）
	var until := Caravan.hours_until_next(Game.day, Game.hour)
	var by := y + h - 12.0
	if until <= 0:
		_text(Vector2(x + 10, by), "商队正在营地，停留到明天 08:00。", 9, GameData.C_GOOD)
	else:
		# 1 游戏小时 = 1 实时分钟（game.gd MIN_PER_SEC）
		_text(Vector2(x + 10, by), "下一支商队还有 %d 游戏小时（约 %d 分钟）。"
			% [until, until], 9, GameData.C_TEXT_DIM)


# ---------- 商铺（常驻） ----------
#
# 和商队面板**刻意长得像**：同样是「上半卖 / 下半买」。玩家学会商队之后
# 不需要重新学商铺，一眼就知道「这是同一个玩法，只是价钱不同」。
#
# 差别体现在两处文案上：
#   · 没有「额度剩多少」（商铺不限额）
#   · 顶部写明「收价 60% / 卖价 +50%」，并在底部提示「等商队能多赚」
# 这样玩家看到 60% 的价钱时不会觉得是 bug，而知道这是自己选的。
func _draw_shop_panel() -> void:
	var w := 420.0
	var h := 362.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.5), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.10, 0.09, 0.08, 0.99))

	_titlebar(r, "商铺")
	_btn(411, Rect2(x + w - 58, y + 2, 50, 16), "关闭", false)

	_text(Vector2(x + 10, y + 40), Shop.pitch(), 10, Color(0.72, 0.68, 0.62))
	_text_r(r.end.x - 10, y + 40, "你有 %d 金" % int(Game.res.get("gold", 0)),
		10, GameData.C_ACCENT, true)
	draw_line(Vector2(x + 8, y + 47), Vector2(x + w - 8, y + 47), Color(1, 1, 1, 0.10), 1.0)

	# ---------------- 上半：卖 ----------------
	_text(Vector2(x + 10, y + 58), "收购", 9, GameData.C_ACCENT, true)
	_text_r(r.end.x - 10, y + 58, Shop.wait_tip(), 9, GameData.C_TEXT_DIM)
	var hy := y + 76.0
	_text(Vector2(x + 12, hy), "物资", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(x + 150, hy), "单价", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(x + 200, hy), "库存", 9, Color(0.50, 0.46, 0.40))
	_text(Vector2(x + 268, hy), "卖满得", 9, Color(0.50, 0.46, 0.40))

	var ty := hy + 18.0
	var row := 0
	for rid in GameData.RES_DEFS.keys():
		var id := String(rid)
		if not Shop.accepts(id):
			continue
		var have := int(Game.res.get(id, 0))
		# 单价用浮点显示（0.6 / 1.2 / 1.8…），因为整批折扣不是整数。
		# 写成「0.6 金/个」比「1 金」诚实 —— 后者会让玩家以为卖 1 个就值 1 金。
		var up := Shop.unit_price(id)
		var can := Shop.max_sellable(id, have)
		var one_pay := Shop.payout(id, 1)
		var col := GameData.C_TEXT if have > 0 else Color(0.45, 0.42, 0.38)
		draw_circle(Vector2(x + 18, ty - 3), 3.0,
			GameData.RES_DEFS.get(id, {}).get("color", Color("8a8a8a")))
		_text(Vector2(x + 25, ty), GameData.res_name(id), 11, col)
		_text(Vector2(x + 150, ty), "%.1f 金" % up, 10, GameData.C_TEXT_DIM)
		_text(Vector2(x + 200, ty), str(have), 10, col)
		_text(Vector2(x + 268, ty), str(Shop.payout(id, can)), 10,
			GameData.C_GOOD if can > 0 else GameData.C_TEXT_DIM, can > 0)
		# id 排布：430+row*2 = 卖1（偶数），431+row*2 = 卖满（奇数）。
		# 和 `_on_button` 里的 `(id - 430) / 2` + `id % 2 == 1` 严格对应。
		#
		# 「卖1」在低价物资上会得 0 金（木材 0.6 金），这种按钮**必须禁用** ——
		# 点了没反应又扣货，玩家会以为遇到 bug。只有 payout(1) >= 1 才给点。
		_btn(430 + row * 2, Rect2(x + 320, ty - 12, 34, 15), "卖1",
			false, can >= 1 and one_pay > 0,
			("卖 1 个，得 %d 金" % one_pay) if one_pay > 0
				else "1 个只值 %.1f 金，攒多了再卖" % up)
		_btn(431 + row * 2, Rect2(x + 358, ty - 12, 46, 15), "卖满",
			false, can >= 1, "卖 %d 个，得 %d 金" % [can, Shop.payout(id, can)])
		ty += 22.0
		row += 1

	# ---------------- 下半：买 ----------------
	var dy := ty + 2.0
	draw_line(Vector2(x + 8, dy), Vector2(x + w - 8, dy), Color(1, 1, 1, 0.10), 1.0)
	_text(Vector2(x + 10, dy + 15), "货架", 9, GameData.C_ACCENT, true)
	_text(Vector2(x + 40, dy + 15), "比商队贵，但随时能买", 9, GameData.C_TEXT_DIM)

	var gold := int(Game.res.get("gold", 0))
	var sy := dy + 30.0
	var srow := 0
	for gid in Caravan.SHELF_ORDER:
		var good: Dictionary = Caravan.SHELF[gid]
		var gpr := Shop.good_price(gid)
		var afford := gold >= gpr
		var gc := GameData.C_TEXT if afford else Color(0.45, 0.42, 0.38)
		_text(Vector2(x + 25, sy), String(good.get("name", gid)), 11, gc, true)
		_text(Vector2(x + 25, sy + 13), String(good.get("desc", "")), 9,
			GameData.C_TEXT_DIM)
		_text(Vector2(x + 300, sy), "%d 金" % gpr, 10,
			GameData.C_ACCENT if afford else GameData.C_TEXT_DIM)
		_btn(450 + srow, Rect2(x + 350, sy - 11, 56, 17), "买",
			false, afford,
			("买下 %s，花 %d 金" % [String(good.get("name", gid)), gpr]) if afford
				else "金币不够（要 %d，有 %d）" % [gpr, gold])
		sy += 34.0
		srow += 1

	_text(Vector2(x + 10, y + h - 12.0), "商铺一直开门；商队每 %d 天来一次，给的是全价。"
		% GameData.CARAVAN_CYCLE_DAYS, 9, GameData.C_TEXT_DIM)


# ---------- 战斗（战斗场 / 道馆） ----------
#
# 这个面板**不是战场**：战场是 main 里的 `battle` 对象，由 `_draw_battle_field`
# 画成覆盖层。这个面板只是「开打前的选择」—— 今天还剩几场、哪座道馆没通。
func _draw_battle_panel() -> void:
	var w := 480.0
	var h := 300.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.5), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.10, 0.09, 0.08, 0.99))

	_titlebar(r, "战斗")
	_btn(486, Rect2(x + w - 58, y + 2, 50, 16), "关闭", false)

	var has_arena: bool = main._has_done("arena")
	var has_gym: bool = main._has_done("gym")
	var left: int = Game.arena_left()

	# ---------------- 战斗场 ----------------
	_text(Vector2(x + 12, y + 42), "战斗场", 11, GameData.C_ACCENT, true)
	_text_r(r.end.x - 12, y + 42, "今天还剩 %d / %d 场" % [left, GameData.ARENA_DAILY],
		10, GameData.C_GOOD if left > 0 else GameData.C_TEXT_DIM)
	_wrapped(Vector2(x + 12, y + 58),
		"随时可以打。赢了拿金币（对手越强给得越多），输了大家掉心情。"
		+ "每天有场次上限 —— 战斗是「给等级一个用处」，不是刷金的地方。",
		w - 24 - 140, 9, GameData.C_TEXT_DIM, 13.0, 2)

	var can_fight: bool = has_arena and left > 0
	_btn(480, Rect2(x + w - 130, y + 56, 118, 20), "打一场战斗场", false, can_fight,
		"开打（今天还剩 %d 场）" % left if can_fight
			else ("今天打满了" if has_arena else "需要先造一座战斗场"))
	if not has_arena:
		_text(Vector2(x + 12, y + 88), "· 还没有战斗场（建造 → 战斗）", 9, GameData.C_WARN)

	draw_line(Vector2(x + 8, y + 100), Vector2(x + w - 8, y + 100), Color(1, 1, 1, 0.10), 1.0)

	# ---------------- 道馆 ----------------
	var cleared := Game.gym_cleared.size()
	var fee := GameData.gym_fee(cleared)
	_text(Vector2(x + 12, y + 118), "道馆", 11, GameData.C_ACCENT, true)
	_text_r(r.end.x - 12, y + 118,
		"已通关 %d / %d" % [cleared, GameData.GYM_ELEMENTS.size()], 10,
		GameData.C_GOOD if cleared >= GameData.GYM_ELEMENTS.size() else GameData.C_TEXT_DIM)
	_text(Vector2(x + 12, y + 133),
		("报名费 %d 金（第一座免费，输了不退）" % fee) if fee > 0
			else "第一座道馆免费",
		9, GameData.C_TEXT_DIM)

	var ge: Array = GameData.GYM_ELEMENTS
	var gy := y + 150.0
	for i in ge.size():
		var el := String(ge[i])
		var done := not Game.gym_available(el)
		var col := Species.element_color(el)
		draw_circle(Vector2(x + 20, gy - 4), 5.0, col)
		_text(Vector2(x + 32, gy), "%s属性道馆" % el, 11,
			GameData.C_TEXT_DIM if done else GameData.C_TEXT, not done)
		if done:
			_text(Vector2(x + 130, gy), "已通关", 10, GameData.C_GOOD)
		else:
			_text(Vector2(x + 130, gy), "馆主 Lv.%d · %d 只"
				% [main._team_top_level() + GameData.GYM_LEVEL_BONUS, GameData.GYM_TEAM_SIZE],
				9, GameData.C_TEXT_DIM)
		_btn(481 + i, Rect2(x + w - 130, gy - 12, 118, 17),
			"已通关" if done else "挑战", false, has_gym and not done,
			"%s属性道馆已通关" % el if done
				else ("挑战%s属性道馆" % el if has_gym else "需要先造一座道馆"))
		gy += 24.0

	if not has_gym:
		_text(Vector2(x + 12, y + h - 12.0), "· 还没有道馆（建造 → 战斗，材料需求较高）",
			9, GameData.C_WARN)
	else:
		_text(Vector2(x + 12, y + h - 12.0),
			"打赢道馆会记入通关进度；五座全通之后，这座营地就算立住了。",
			9, GameData.C_TEXT_DIM)


# ---------- 战场（覆盖层） ----------
#
# 画在屏幕中央的一块独立网格上（`Battle.ARENA_W × ARENA_H`），
# 和营地地图**没有任何关系** —— 战斗是覆盖层，打完就消失。
#
# 为什么在 HUD 里画而不是在 main 的 world 里：战场是屏幕空间的 UI，
# 跟着相机缩放会变得难以看清；而且营地的精灵/建筑不该被战场遮住后还要处理 z 序。
const _BF_TILE := 34.0

func _draw_battle_field() -> void:
	if main == null or main.battle == null:
		return
	var b: Battle = main.battle
	var gw := float(Battle.ARENA_W) * _BF_TILE
	var gh := float(Battle.ARENA_H) * _BF_TILE
	var log_h := 96.0
	var top_h := 26.0
	var w := gw + 24.0
	var h := top_h + gh + log_h + 16.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5

	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.62), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.09, 0.08, 0.07, 0.99))

	# 标题栏：左边是标题，右边放计时。
	# **存活数不能画在 y+15** —— 那里正好是标题栏文字的位置，会和标题重叠。
	# 改成放进场地内的左上角（半透明底），那里本来就是空的。
	var ours_n := b.team_alive(0)
	var theirs_n := b.team_alive(1)
	_titlebar(r, "战斗 · %s" % ("道馆" if main._battle_kind == "gym" else "战斗场"),
		"%.0f / %.0f 秒" % [b.elapsed, Battle.TIME_LIMIT])

	# 场地
	var fx := x + 12.0
	var fy := y + top_h
	draw_rect(Rect2(fx, fy, gw, gh), Color(0.16, 0.14, 0.11), true)
	draw_rect(Rect2(fx, fy, gw, gh), GameData.C_BORDER, false, 1.0)
	# 存活数：场地左上角的浮层
	draw_rect(Rect2(fx + 4, fy + 4, 104, 17), Color(0, 0, 0, 0.42), true)
	_text(Vector2(fx + 9, fy + 16), "我方 %d  ·  敌方 %d" % [ours_n, theirs_n], 10,
		GameData.C_TEXT)
	# 中线
	draw_line(Vector2(fx + gw * 0.5, fy), Vector2(fx + gw * 0.5, fy + gh),
		Color(1, 1, 1, 0.06), 1.0)

	# 先算每个斗士的名字标签位置，再统一避让。
	#
	# 为什么不能只靠「我方朝上、敌方朝下」：双方近战时会挤到同一片区域，
	# 四只精灵的名字会在几像素内互相盖住。真正的解法是**按屏幕空间排队**：
	# 从左上到右下依次放置，撞上已占的矩形就往下让一格。
	# 这是 UI 里最常见也最稳的做法，而且对任意队伍规模都成立。
	var _labels: Array[Rect2] = []
	var _label_info: Array = []
	for f in b.fighters:
		var p := Vector2(fx + f.pos.x * _BF_TILE, fy + f.pos.y * _BF_TILE)
		var nm2 := "%s Lv.%d" % [f.name, f.level]
		var nw2 := _font.get_string_size(nm2, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x
		var lw := nw2 + 6.0
		var lh := 12.0
		# 初始位置：我方在上、敌方在下，各留 6px 空隙
		var ly := (p.y - 22.0) if f.team == 0 else (p.y + 14.0)
		var lr := Rect2(p.x - lw * 0.5, ly, lw, lh)
		# 避让：最多往下挪 4 次（12px/次），再撞就接受重叠
		for _try in 5:
			var hit := false
			for used in _labels:
				if used.intersects(lr):
					hit = true
					break
			if not hit:
				break
			lr.position.y += lh
		_labels.append(lr)
		_label_info.append([f, p, nm2, lr])

	for f in b.fighters:
		var p := Vector2(fx + f.pos.x * _BF_TILE, fy + f.pos.y * _BF_TILE)
		var team_col: Color = Battle.TEAM_COLORS[f.team]
		# 影子
		draw_circle(p + Vector2(0, 8), 7.0, Color(0, 0, 0, 0.35))
		# 身体（存活实心，死亡灰掉并留个浅坑）
		if f.alive:
			draw_circle(p, 9.0, team_col)
			draw_circle(p + Vector2(-2, -2), 3.5, team_col.lightened(0.4))
		else:
			draw_circle(p, 9.0, Color(0.25, 0.24, 0.22, 0.55))
			draw_line(p + Vector2(-4, -4), p + Vector2(4, 4), Color(0.5, 0.2, 0.2), 1.5)
			draw_line(p + Vector2(4, -4), p + Vector2(-4, 4), Color(0.5, 0.2, 0.2), 1.5)
		# 血条：固定贴在精灵正上方（和名字脱钩 —— 名字会避让挪位，
		# 血条要是跟着挪，就分不清哪根血条是谁的了）
		var bw2 := 30.0
		var br := Rect2(p.x - bw2 * 0.5, p.y - 11, bw2, 3)
		var frac := 0.0 if f.max_hp <= 0 else float(f.hp) / float(f.max_hp)
		_bar(br, frac, Color("8fbf6a") if frac > 0.35 else Color("c9524b"))

	# 名字标签（在身体之后画，保证盖在场地之上）
	for li in _label_info:
		var lf: Battle.Fighter = li[0]
		var lr2: Rect2 = li[3]
		draw_rect(lr2, Color(0, 0, 0, 0.62), true)
		_text(lr2.position + Vector2(3, 9), String(li[2]), 9,
			GameData.C_TEXT if lf.alive else GameData.C_TEXT_DIM)

	# 伤害跳字
	for ev in b.hit_events:
		var ep := Vector2(fx + float((ev["pos"] as Vector2).x) * _BF_TILE,
			fy + float((ev["pos"] as Vector2).y) * _BF_TILE)
		var dmg_col := GameData.C_TEXT
		var mul := float(ev.get("mul", 1.0))
		if mul > 1.01:
			dmg_col = Color("f0a040")
		elif mul < 0.99:
			dmg_col = Color("8a9aa8")
		_text_c(ep.x, ep.y - 22, "-%d" % int(ev.get("amount", 0)), 11, dmg_col, true)

	# 战斗日志（最后 6 条）
	var ly := fy + gh + 14.0
	draw_line(Vector2(x + 8, ly - 8), Vector2(x + w - 8, ly - 8), Color(1, 1, 1, 0.10), 1.0)
	var lines: Array = b.log_lines
	var start := maxi(0, lines.size() - 6)
	for i in range(start, lines.size()):
		var ln: Dictionary = lines[i]
		var kind := String(ln.get("kind", ""))
		var lcol := GameData.C_TEXT_DIM
		match kind:
			"ours": lcol = Color("9fc8e0")
			"theirs": lcol = Color("e0a09f")
			"win": lcol = GameData.C_GOOD
			"lose": lcol = GameData.C_BAD
			"down": lcol = GameData.C_WARN
			"sys": lcol = GameData.C_ACCENT
		_text(Vector2(x + 12, ly + float(i - start) * 13.0),
			String(ln.get("text", "")), 9, lcol)

	# 结束态：一行大字 + 提示「点任意处关闭」
	if b.is_over():
		_text_c(x + w * 0.5, fy + gh * 0.5, b.result_text, 16,
			GameData.C_GOOD if b.winner() == 1 else GameData.C_BAD, true)
		_text_c(x + w * 0.5, fy + gh * 0.5 + 22, "点任意处继续", 10, GameData.C_TEXT_DIM)


# ---------- 新手引导 ----------
func _draw_guide_panel() -> void:
	var w := 560.0
	var h := 380.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.55), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.10, 0.09, 0.08, 0.99))
	_titlebar(r, "新手引导", "")
	_btn(234, Rect2(x + w - 58, y + 2, 50, 16), "关闭", false)

	var steps: Array = Guide.STEPS
	var done: Array = Guide.done_steps()
	var ty := y + 32

	for i in steps.size():
		var st: Dictionary = steps[i]
		var is_done := i in done
		var cur := (i == Guide.current_index())
		var mark := "✓" if is_done else ("▶" if cur else "○")
		var mcol := GameData.C_GOOD if is_done else (GameData.C_ACCENT if cur else GameData.C_TEXT_DIM)
		_text(Vector2(x + 14, ty), mark, 13, mcol, true)
		var tcol := GameData.C_TEXT_DIM if is_done else GameData.C_TEXT
		_text(Vector2(x + 34, ty), String(st.get("title", "")), 12, tcol, not is_done)
		_text_r(r.end.x - 14, ty, String(st.get("hint", "")), 9,
			GameData.C_GOOD if is_done else GameData.C_TEXT_DIM)
		ty += 20

	# 当前这一步的详细说明
	var ci := Guide.current_index()
	if ci >= 0 and ci < steps.size():
		var st: Dictionary = steps[ci]
		var dy := y + 32 + steps.size() * 20 + 10
		draw_line(Vector2(x + 10, dy - 6), Vector2(r.end.x - 10, dy - 6), Color(1, 1, 1, 0.10), 1.0)
		_text(Vector2(x + 14, dy + 8), "当前目标", 11, GameData.C_ACCENT, true)
		_wrapped(Vector2(x + 14, dy + 26), String(st.get("desc", "")), w - 28, 11,
			GameData.C_TEXT, 16, 3)
		# 进度条
		var pct := float(done.size()) / float(steps.size())
		var pr := Rect2(x + 14, y + h - 34, w - 28, 8)
		draw_rect(pr, Color(0.08, 0.07, 0.06, 0.9), true)
		draw_rect(Rect2(pr.position, Vector2(pr.size.x * pct, pr.size.y)), GameData.C_ACCENT, true)
		_text_r(r.end.x - 14, y + h - 12,
			"已完成 %d / %d" % [done.size(), steps.size()], 10, GameData.C_TEXT_DIM)
	else:
		_text(Vector2(x + 14, y + h - 40), "全部目标已完成，营地走上正轨了。", 11, GameData.C_GOOD)


# ---------- 工作区确认框 ----------
#
# 需求 3：左键框选一片空地时，**不要**直接把它设成永久工作区，
# 而是弹这个确认框问一句。玩家可能是想框一块地方准备下指令，
# 直接霸占操作会很烦；而且「永久」这件事本来就该显式同意。
func ask_work_area(area: Rect2i) -> void:
	_ask_area = area
	_show_area_confirm = true


func _draw_area_confirm() -> void:
	var w := 360.0
	var h := 150.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.45), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.10, 0.09, 0.08, 0.99))
	_titlebar(r, "设立工作区", "")
	_btn(217, Rect2(x + w - 58, y + 2, 50, 16), "关闭", false)

	_text(Vector2(x + 14, y + 44), "你框选了 %d×%d 格空地。" % [_ask_area.size.x, _ask_area.size.y],
		12, GameData.C_TEXT, true)
	_wrapped(Vector2(x + 14, y + 66),
		"要把它设为优先工作区吗？设好之后，伙伴会优先来这片区域找活干。",
		w - 28, 11, GameData.C_TEXT_DIM, 16, 3)

	var by := y + h - 34
	_btn(218, Rect2(x + 14, by, 150, 24), "设立工作区", false, true,
		"把这块地设成永久工作区。之后按 H 可以取消。")
	_btn(219, Rect2(x + w - 164, by, 150, 24), "取消", false, true,
		"什么都不做。这次框选只当作取消选择。")


## 说明面板。分两个页签：操作 / 规则。
##
## 为什么要有「规则」页：状态条（饱食/精力/心情）原来只显示数值，
## 玩家完全不知道它们怎么涨怎么掉、掉到多少会出事。用户 m01581 第 4 条
## 明确要求把规则写给玩家看。规则文本全部由 GameData.status_rules() 提供，
## 和 Partner.tick 里真正的数值是同一份来源，不会出现「说明和实际不一致」。
func _draw_help() -> void:
	var w := 520.0
	# 两个页签内容量差很多：规则页要 552，操作页 340 就够。
	# 用同一个高度会让操作页空出大半屏，看起来像没加载完。
	var h := 552.0 if _help_tab == "rules" else 340.0
	var x := (size.x - w) * 0.5
	var y := (size.y - h) * 0.5
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0, 0, 0, 0.5), true)
	var r := Rect2(x, y, w, h)
	_panel(r, Color(0.10, 0.09, 0.08, 0.99))
	_titlebar(r, "说明", "")
	_btn(211, Rect2(x + w - 58, y + 2, 50, 16), "关闭", false)

	# 页签
	var tabs := [["ops", "操作", 212], ["flow", "玩法", 216], ["rules", "规则", 213]]
	var tx := x + 6
	for t in tabs:
		var tid := String(t[0])
		var tw := _font.get_string_size(String(t[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x + 18.0
		_btn(int(t[2]), Rect2(tx, y + 2, tw, 16), String(t[1]), _help_tab == tid, true, "")
		tx += tw + 4

	var ty := y + 44
	if _help_tab == "ops":
		var lines := [
			"左键点精灵 → 选中，打开详情卡",
			"左键拖拽 → 框选精灵；框空地 → 询问是否设立工作区",
			"选中后点地面 → 前往；点树/石/灌木 → 采集",
			"点已完工的建筑 → 让伙伴执行它的功能（睡床、做饭、休息…）",
			"点农田 → 照料；点未完工建筑 → 建造",
			"详情卡底部：喂食 / 强制休息 / 优先级 / 说明 / 放生",
			"建造页签可切「拆除」（返还 50% 材料）与「分配归属」",
			"右键 / Esc 取消指令与工具；H 取消工作区",
			"Tab 循环切换精灵，WASD 移动视角",
			"滚轮缩放，中键拖动，空格暂停；1/2/3 切换速度",
		]
		for ln in lines:
			_text(Vector2(x + 14, ty), ln, 11, GameData.C_TEXT_DIM)
			ty += 21
		return

	# ---- 玩法页：资源循环 + 伙伴行动逻辑（需求 2、5）----
	if _help_tab == "flow":
		var secs := GameData.play_loop_rules() + GameData.behavior_rules()
		var fy := ty - _help_scroll
		for sec in secs:
			if fy > y + 22 and fy < y + h - 20:
				_text(Vector2(x + 14, fy), String(sec["title"]), 11, GameData.C_ACCENT, true)
			fy += 16
			for ln in sec["lines"]:
				var wl := _wrap_lines(String(ln), w - 46, 10)
				for k in wl:
					if fy > y + 22 and fy < y + h - 8:
						_text(Vector2(x + 22, fy), k, 10, GameData.C_TEXT_DIM)
					fy += 15
			fy += 6
		_text_r(r.end.x - 10, y + h - 6, "滚轮翻页", 9, Color(0.42, 0.40, 0.36))
		return

	# ---- 规则页 ----
	var rules := GameData.status_rules()
	var cy := ty - _help_scroll
	for sec in rules:
		_text(Vector2(x + 14, cy), String(sec["title"]), 11, GameData.C_ACCENT, true)
		cy += 16
		for ln in sec["lines"]:
			# 自动换行，避免长句被面板右边裁掉
			var wrapped := _wrap_lines(String(ln), w - 46, 10)
			for k in wrapped:
				if cy > y + 22 and cy < y + h - 8:
					_text(Vector2(x + 22, cy), k, 10, GameData.C_TEXT_DIM)
				cy += 15
		cy += 6
	_text_r(r.end.x - 10, y + h - 6, "滚轮翻页", 9, Color(0.42, 0.40, 0.36))


## 按像素宽度把一段文本切成多行（规则页用）。
func _wrap_lines(s: String, max_w: float, fs: int) -> Array:
	var out: Array = []
	var cur := ""
	for ch in s:
		var nxt := cur + ch
		if _font.get_string_size(nxt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > max_w:
			if cur != "":
				out.append(cur)
			cur = String(ch)
		else:
			cur = nxt
	if cur != "":
		out.append(cur)
	return out


# ---------- 底部 ----------

func _draw_bottom_bar() -> void:
	draw_rect(Rect2(0, size.y - 54, size.x, 54), Color(0.08, 0.07, 0.06, 0.98), true)
	draw_line(Vector2(0, size.y - 54), Vector2(size.x, size.y - 54), GameData.C_BORDER, 1.0)

	var items := [["build", "建造"], ["partner", "伙伴"], ["shop", "商铺"],
		["battle", "战斗"], ["ledger", "账本"],
		["guide", "引导"], ["log", "纪事"], ["help", "说明"],
		["save", "保存"], ["load", "读档"]]
	var bw := 62.0
	var x := 8.0
	for it in items:
		var id: String = it[0]
		var nm: String = it[1]
		var active: bool = String(main.tool) == id or (id == "help" and _show_help) \
			or (id == "log" and _show_log) or (id == "partner" and _show_partner) \
			or (id == "ledger" and _show_ledger) or (id == "guide" and _show_guide) \
			or (id == "shop" and _show_shop) or (id == "battle" and _show_battle) \
			or (id == "build" and String(main.tool) in ["build", "demolish", "assign"])
		var w := bw
		if id == "save" or id == "load":
			w = 48.0
		_btn(_tool_id(id), Rect2(x, size.y - 46, w, 38), nm, active, true, _tool_tip(id))
		x += w + 4

	# 精灵快捷栏：显示所有精灵的小头像
	var px := x + 14
	for i in main.partners.size():
		var p: Partner = main.partners[i]
		var cr := Rect2(px, size.y - 46, 38, 38)
		var sel: bool = (main.selected == p)
		draw_rect(cr, Color(0.15, 0.13, 0.11, 0.95), true)
		draw_rect(cr, Species.star_color(p.stars) if sel else GameData.C_BORDER, false, 2.0 if sel else 1.0)
		_tex_fit(SpriteSet.fit_tex(p.key, Vector2i(cr.size - Vector2(8, 8))), cr.grow(-4))
		_buttons.append({"id": 600 + i, "rect": cr, "enabled": true, "tip": p.nickname})
		px += 42

	# 时间条 + 季节天气（参考图右下角：「第 121 天 10:00 春季·多云」）
	_text_r(size.x - 12, size.y - 34, Game.time_string(), 14, GameData.C_TEXT, true)
	_text_r(size.x - 12, size.y - 18, Game.season_weather_string(), 11, _weather_color())
	_text_r(size.x - 12, size.y - 5, _day_phase(), 10, GameData.C_TEXT_DIM)

	if main.tool in ["build", "demolish", "assign"]:
		_draw_build_menu()


func _tool_tip(id: String) -> String:
	match id:
		"build":
			return "建造设施。设施有实际功能，悬停可看完整规则。"
		"partner":
			return "查看伙伴详情：六维雷达、战力、状态、放生。"
		"ledger":
			return "物资账本：每一样东西从哪来、到哪去。"
		"guide":
			return "新手引导：下一步该做什么。"
		"log":
			return "纪事：营地发生过的所有事件。"
		"help":
			return "操作说明。"
		"save":
			return "保存到自动存档槽。"
		"load":
			return "从自动存档槽读取。"
	return ""


func _day_phase() -> String:
	var h := Game.hour
	if h < 5:
		return "深夜"
	if h < 8:
		return "清晨"
	if h < 11:
		return "上午"
	if h < 14:
		return "正午"
	if h < 17:
		return "下午"
	if h < 20:
		return "黄昏"
	return "夜晚"


## 天气对应的颜色。晴天用暖米色，雨天偏蓝，雪天偏白，恶劣天气偏红。
func _weather_color() -> Color:
	match Game.weather:
		"晴": return Color("d9c07a")
		"多云": return Color("a8a89a")
		"小雨": return Color("7fa8c8")
		"雷雨": return Color("8f7fc8")
		"大风": return Color("9ab0a0")
		"小雪": return Color("c8d8e0")
		"严寒": return Color("a8c8e0")
		"闷热": return Color("d89a6a")
		_: return GameData.C_TEXT_DIM


func _tool_id(id: String) -> int:
	match id:
		"build": return 400
		"partner": return 401
		"log": return 402
		"help": return 403
		"save": return 404
		"load": return 405
		"ledger": return 230
		"guide": return 409
		"shop": return 410
		"battle": return 417
	return -1


## 建造菜单：三个页签 —— 建造 / 拆除 / 分配。
##
## 为什么做成页签而不是三个独立按钮：三者都是「对建筑做的事」，
## 放在一起玩家一眼就懂「我要对建筑干嘛」，也省底部栏空间。
##
## 建造页内部再按 `GameData.BUILD_CATS` 分页：建筑从 8 座长到 14 座之后，
## 平铺一行需要 14×98 = 1372px，在 1280 的窗口里直接溢出屏幕。
## **分组列表从 GameData 读，不在这里写死** —— 以后再加建筑只改 data.gd。
func _draw_build_menu() -> void:
	var mode := String(main.tool)
	if mode != "build" and mode != "demolish" and mode != "assign":
		return

	var groups: Array = GameData.build_groups()
	# 分类可能一个都没有（data.gd 被改坏时）—— 兜底成一个「全部」组，别让菜单消失
	if groups.is_empty():
		groups = [{"id": "", "name": "全部", "ids": GameData.BUILD_DEFS.keys()}]
	if _build_cat == "" or not _has_group(groups, _build_cat):
		_build_cat = String(groups[0]["id"])
	var cur_ids: Array = _group_ids(groups, _build_cat)

	var cols := 6
	var bw := 92.0
	var bh := 76.0
	var tab_h := 20.0
	var rows := maxi(1, int(ceil(float(cur_ids.size()) / float(cols))))
	var total := float(cols) * (bw + 6) + 8
	var body_h := float(rows) * (bh + 4)
	var x := (size.x - total) * 0.5
	var y := size.y - 54 - body_h - tab_h - 12
	_panel(Rect2(x, y, total, body_h + tab_h + 8), Color(0.10, 0.09, 0.08, 0.99))

	# 第一行页签：建造 / 拆除 / 分配归属
	var tabs := [["build", "建造", 406], ["demolish", "拆除", 407], ["assign", "分配归属", 408]]
	var tx := x + 4
	for t in tabs:
		var tid := String(t[0])
		var active: bool = (mode == tid)
		var tw := _font.get_string_size(String(t[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x + 18.0
		_btn(int(t[2]), Rect2(tx, y + 2, tw, tab_h - 4), String(t[1]), active, true,
			_tab_tip(tid))
		tx += tw + 4

	# 第二行页签：建筑分类（只在「建造」页显示，拆除/分配不需要）
	var cy := y + tab_h + 2
	if mode == "build":
		var gx := x + 4
		for gi in groups.size():
			var g: Dictionary = groups[gi]
			var gid := String(g["id"])
			var gname := String(g["name"])
			var gactive: bool = (gid == _build_cat)
			var gw := _font.get_string_size(gname, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x + 16.0
			_btn(420 + gi, Rect2(gx, cy, gw, 17), gname, gactive, true,
				"建造分类：%s（%d 种）" % [gname, (g["ids"] as Array).size()])
			gx += gw + 4
		cy += 20.0

	var by := cy + 2

	if mode == "demolish":
		_text_c(x + total * 0.5, by + bh * 0.5 - 4, "点地图上的建筑即可拆除", 11, GameData.C_WARN)
		_text_c(x + total * 0.5, by + bh * 0.5 + 14, "返还 50%% 建造材料", 10, GameData.C_TEXT_DIM)
		return
	if mode == "assign":
		var who := "（未选中伙伴）"
		if main.selected != null:
			who = "→ " + String(main.selected.nickname)
		_text_c(x + total * 0.5, by + bh * 0.5 - 4, "点建筑，把它分配给选中的伙伴", 11, GameData.C_ACCENT)
		_text_c(x + total * 0.5, by + bh * 0.5 + 14, who, 11, GameData.C_TEXT)
		_text_c(x + total * 0.5, by + bh * 0.5 + 30,
			"已分配的建筑只有主人能用；再点一次可改回公共", 9, GameData.C_TEXT_DIM)
		return

	# 建造页签：当前分类的格子（按 cols 换行）
	var all_ids: Array = GameData.BUILD_DEFS.keys()
	for i in cur_ids.size():
		var id: String = cur_ids[i]
		var d: Dictionary = GameData.BUILD_DEFS[id]
		var cost: Dictionary = d["cost"]
		var afford := Game.res_can_afford(cost)
		var col := i % cols
		var row := i / cols
		var cell_r := Rect2(x + 4 + col * (bw + 6), by + 2 + row * (bh + 4), bw, bh)
		# **按钮 id 必须用「全局下标」而不是分类内下标**：
		# `_on_button` 里拿 id-500 去查 BUILD_DEFS.keys()，用分类下标会串到别的建筑。
		var gid_i: int = all_ids.find(id)
		var btn_id: int = 500 + maxi(0, gid_i)
		var hov := _hover_btn == btn_id
		var sel: bool = String(main.build_id) == id
		var fill := Color(0.15, 0.13, 0.11, 0.95)
		if sel:
			fill = Color(0.42, 0.30, 0.13, 0.98)
		elif hov:
			fill = Color(0.26, 0.22, 0.17, 0.98)
		draw_rect(cell_r, fill, true)
		draw_rect(cell_r, GameData.C_ACCENT if sel else GameData.C_BORDER, false, 1.0)

		_draw_build_icon(id, cell_r, afford)

		_text_c(cell_r.position.x + bw * 0.5, cell_r.position.y + 52, String(d["name"]), 10,
			GameData.C_TEXT if afford else GameData.C_TEXT_DIM)
		var parts := []
		for k in cost.keys():
			parts.append("%s%d" % [String(GameData.RES_DEFS.get(k, {}).get("name", k)), int(cost[k])])
		_text_c(cell_r.position.x + bw * 0.5, cell_r.position.y + 66, " ".join(parts), 9,
			GameData.C_GOOD if afford else GameData.C_BAD)

		# tooltip 里带上完整规则 —— 玩家在点之前就知道这东西到底干嘛
		var tip := "%s\n%s\n规则：%s" % [String(d["name"]), String(d.get("desc", "")),
			GameData.build_rules(id)]
		_buttons.append({"id": btn_id, "rect": cell_r, "enabled": afford, "tip": tip})


func _has_group(groups: Array, gid: String) -> bool:
	for g in groups:
		if String((g as Dictionary).get("id", "")) == gid:
			return true
	return false


## 战斗面板里点第 i 个道馆。抽成函数是因为 match 分支里写 5 段一样的代码
## 会让 `_on_button` 长到看不清哪些 id 在用。
func _gym_click(i: int) -> void:
	var ge: Array = GameData.GYM_ELEMENTS
	if i < ge.size():
		main.start_gym(String(ge[i]))


func _group_ids(groups: Array, gid: String) -> Array:
	for g in groups:
		var gd: Dictionary = g
		if String(gd.get("id", "")) == gid:
			return gd.get("ids", [])
	return []


func _tab_tip(tid: String) -> String:
	match tid:
		"build":
			return "建造新设施。选中后点空地放下，伙伴会自动施工。"
		"demolish":
			return "拆除已有建筑，返还 50% 建造材料。"
		"assign":
			return "把建筑分配给某只伙伴，之后只有它能用。再点一次改回公共。"
	return ""


## 建造图标：有图集的直接切，没有的自绘（孵化器/繁殖基地/果园）
func _draw_build_icon(id: String, cell_r: Rect2, afford: bool) -> void:
	var alpha := 1.0 if afford else 0.4
	var ico := GameData.build_tex(id)
	if ico:
		_tex_fit(ico, Rect2(cell_r.position + Vector2(cell_r.size.x * 0.5 - 16, 5),
			Vector2(32, 32)))
		return
	var cx := cell_r.position.x + cell_r.size.x * 0.5
	var cy := cell_r.position.y + 5
	match id:
		"farm":
			var soil := GameWorld._soil_tex(0, 0, Vector2i(2, 2))
			for gy in 2:
				for gx in 2:
					draw_texture_rect(soil, Rect2(cx - 15 + gx * 15, cy + 1 + gy * 15, 15, 15),
						false, Color(1, 1, 1, alpha))
			var crop := Art.px_tex(Art.P_TILES + "Basic_Plants.png", 65, 0, 15, 15)
			draw_texture_rect(crop, Rect2(cx - 8, cy + 9, 16, 16), false, Color(1, 1, 1, alpha))
		"incubator":
			# 石台 + 玻璃罩 + 蛋
			for gy in 2:
				for gx in 2:
					draw_texture_rect(GameWorld._stone_pad_tex(gx, gy, Vector2i(2, 1)),
						Rect2(cx - 15 + gx * 15, cy + 12, 15, 15), false, Color(1, 1, 1, alpha))
			draw_texture_rect(GameWorld._dome_tex(), Rect2(cx - 14, cy - 2, 28, 26), false,
				Color(1, 1, 1, alpha))
			draw_texture_rect(GameWorld._egg_tex(), Rect2(cx - 6, cy + 8, 13, 16), false,
				Color(1, 1, 1, alpha))
		"breeder":
			for gy in 2:
				for gx in 2:
					draw_texture_rect(GameWorld._nest_tex(gx, gy, Vector2i(2, 2)),
						Rect2(cx - 15 + gx * 15, cy + 1 + gy * 15, 15, 15), false,
						Color(1, 1, 1, alpha))
			draw_texture_rect(GameWorld._heart_tex(), Rect2(cx - 6, cy + 9, 12, 12), false,
				Color(1, 1, 1, alpha))



# ---------- 输入 ----------

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_hover_btn = -1
		_tooltip = ""
		for b in _buttons:
			if (b["rect"] as Rect2).has_point(event.position):
				_hover_btn = b["id"]
				_tooltip = b["tip"]
				_tooltip_pos = event.position
				break
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if _tooltip != "" else Control.CURSOR_ARROW

	elif event is InputEventMouseButton:
		# 纪事面板滚轮翻页
		if _show_log and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			if event.pressed:
				_log_scroll += 3 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -3
				_log_scroll = maxi(0, _log_scroll)
			accept_event()
			return
		# 账本面板滚轮翻页
		if _show_ledger and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			if event.pressed:
				_ledger_scroll += 3 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -3
				_ledger_scroll = maxi(0, _ledger_scroll)
			accept_event()
			return
		# 说明 → 规则页滚轮翻页
		if _show_help and _help_tab == "rules" \
				and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			if event.pressed:
				_help_scroll += 18.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -18.0
				_help_scroll = clampf(_help_scroll, 0.0, 220.0)
			accept_event()
			return
		if event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			for b in _buttons:
				if (b["rect"] as Rect2).has_point(event.position):
					if b["enabled"]:
						_on_button(b["id"])
					accept_event()
					return
			# 点在弹窗外面 = 关闭弹窗
			if _show_ledger:
				_show_ledger = false
				accept_event()
			elif _show_guide:
				_show_guide = false
				accept_event()
			elif _show_log:
				_show_log = false
				accept_event()
			elif _show_prio:
				_show_prio = false
				accept_event()
			elif _show_help:
				_show_help = false
				accept_event()


func _on_button(id: int) -> void:
	match id:
		100: main.set_pause(true)
		101: main.set_speed(1.0)
		102: main.set_speed(2.0)
		103: main.set_speed(3.0)
		200: _show_prio = not _show_prio
		201: _show_help = not _show_help
		202: _show_partner = false
		203: main.hud_release_partner()
		204:
			# 喂食：直接作用于选中的伙伴
			if main.selected != null:
				main.selected.command_feed()
		205:
			# 强制休息：直接作用于选中的伙伴
			if main.selected != null:
				main.selected.command_force_rest()
		210: _show_prio = false
		211: _show_help = false
		212: _help_tab = "ops"
		213: _help_tab = "rules"
		216: _help_tab = "flow"
		214:
			# 「设立工作区」确认框的关闭（等同取消）
			_show_area_confirm = false
			main.cancel_work_area()
		217:
			_show_area_confirm = false
			main.cancel_work_area()
		218:
			_show_area_confirm = false
			main.confirm_work_area()
		219:
			_show_area_confirm = false
			main.cancel_work_area()
		220: _show_log = false
		230:
			_show_ledger = not _show_ledger
			Guide.mark("ledger_opened")
		231: _show_ledger = false
		232: _show_caravan = false
		234: _show_guide = false
		233:
			if Caravan.is_active(Game.day, Game.hour):
				_show_caravan = not _show_caravan
			else:
				main._toast_msg("商队还没到（还有 %d 游戏小时）"
					% Caravan.hours_until_next(Game.day, Game.hour))
		240: _ledger_filter = ""
		241: _ledger_scroll = 0
		400: main.toggle_tool("build")
		406: main.toggle_tool("build")
		407: main.toggle_tool("demolish")
		408: main.toggle_tool("assign")
		401:
			# 伙伴：打开详情卡；没有选中就先选第一只
			if main.selected == null and main.partners.size() > 0:
				main.select_partner(main.partners[0])
			_show_partner = not _show_partner
		402: _show_log = not _show_log
		403: _show_help = not _show_help
		404: main.hud_save()
		405: main.hud_load()
		409: _show_guide = not _show_guide
		410: _show_shop = not _show_shop
		411: _show_shop = false
		412: _show_battle = false
		413: _show_shop = false
		414: _show_shop = false
		415: _show_shop = false
		416: _show_shop = false
		417: _show_battle = not _show_battle
		_:
			if id >= 420 and id < 430:
				# 建造分类页签：直接取 build_groups() 的第 (id-420) 组。
				# 用「组下标」而不是组 id 传值，是因为按钮 id 只能是整数。
				# **上限 10 组**（420..429），当前 5 组够用；再多就该改成左右翻页了。
				var gs: Array = GameData.build_groups()
				var gi: int = id - 420
				if gi < gs.size():
					_build_cat = String((gs[gi] as Dictionary).get("id", ""))
			elif id >= 430 and id < 450:
				# 商铺「卖1 / 卖满」：和商队同一套 id 排布，只是走 Game.shop_sell。
				# 行号 → 物资 id 重新走一遍 Shop.accepts 过滤，保证顺序和绘制一致。
				# **偶数 = 卖1，奇数 = 卖满**（和商队的 260/261 相反 ——
				# 那边 260 是卖1、261 是卖满，这里为了不撞 420 段改成 430 起步，
				# 就顺手用了「偶数卖1」，两边都写在各自的绘制处，注释对齐即可）。
				var srow_i: int = (id - 430) / 2
				var s_sell_all: bool = (id % 2) == 1
				var sidx := 0
				for rid in GameData.RES_DEFS.keys():
					var s := String(rid)
					if not Shop.accepts(s):
						continue
					if sidx == srow_i:
						var want := 999999 if s_sell_all else 1
						if Game.shop_sell(s, want) <= 0:
							main._toast_msg("卖不出去：没货")
						break
					sidx += 1
			elif id >= 450 and id < 470:
				# 商铺货架「买」
				var sgi: int = id - 450
				if sgi < Caravan.SHELF_ORDER.size():
					main.shop_buy_good(String(Caravan.SHELF_ORDER[sgi]))
			elif id >= 480 and id < 490:
				# 战斗面板：480 = 打一场战斗场，481..485 = 挑战对应道馆，486 = 关闭
				match id:
					480: main.start_arena()
					481: _gym_click(0)
					482: _gym_click(1)
					483: _gym_click(2)
					484: _gym_click(3)
					485: _gym_click(4)
					486: _show_battle = false
			elif id >= 500 and id < 600:
				var ids := GameData.BUILD_DEFS.keys()
				main.select_build(ids[id - 500])
			elif id >= 300 and id < 310:
				var keys: Array = GameData.WORK_IDS
				var ki: int = id - 300
				if ki < keys.size():
					main.cycle_priority(String(keys[ki]))
			elif id >= 250 and id < 260:
				# 账本筛选按钮
				var rids := GameData.RES_DEFS.keys()
				var ri: int = id - 250
				if ri < rids.size():
					_ledger_filter = String(rids[ri])
					_ledger_scroll = 0
			elif id >= 600 and id < 700:
				var i: int = id - 600
				if i < main.partners.size():
					main.select_partner(main.partners[i])
					_show_partner = true
			elif id >= 700 and id < 800:
				# 顶栏头像：只切换选中，不弹详情卡（顶栏是快速切换用的）
				var i: int = id - 700
				if i < main.partners.size():
					main.select_partner(main.partners[i])
			elif id >= 260 and id < 290:
				# 商队「卖1 / 卖满」：每行占 2 个 id，所以 (id-260)/2 是行号。
				# 行号 → 物资 id 要重新走一遍 accepts 过滤，保证和绘制时的顺序一致。
				var row_i: int = (id - 260) / 2
				var sell_all: bool = (id % 2) == 1
				var idx := 0
				for rid in GameData.RES_DEFS.keys():
					var s := String(rid)
					if not Caravan.accepts(s):
						continue
					if idx == row_i:
						var want := 999999 if sell_all else 1
						if Game.caravan_sell(s, want) <= 0:
							main._toast_msg("卖不出去：钱包空了或没货")
						break
					idx += 1
			elif id >= 290 and id < 300:
				# 商队货架「买」：行号直接是 SHELF_ORDER 的下标 ——
				# 和卖那边不同，货架是固定顺序的常量数组，不会因为过滤而错位。
				var gi: int = id - 290
				if gi < Caravan.SHELF_ORDER.size():
					main.buy_good(String(Caravan.SHELF_ORDER[gi]))
