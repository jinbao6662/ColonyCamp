class_name Guide
extends RefCounted

## 新手引导。
##
## 设计原则：
##
## 1. **不是弹窗教学，是目标清单**。原版《环世界》式的引导会让人烦躁，
##    而「当前该做什么」的清单式引导既不打断玩家，又永远指得出下一步。
##
## 2. **每一步都是可自动检测的条件**，不是「点过这个按钮」。
##    检测条件写在 `check` 里，是个字符串 key，由 `is_step_done()` 解释。
##    为什么不用 lambda：GDScript 的静态类里存 Callable 很容易出循环引用，
##    而且存档里没法序列化。字符串 key 简单、可存、可调试。
##
## 3. **引导状态存进存档**。完成过的不再提示，重开新局才重置。

## 引导步骤。顺序即推荐顺序。
##
## 注意：**不要用「拥有某建筑」当条件** —— 开局营地白送床/桌/果园，
## 那样一进游戏就有 3 步自动打勾，引导形同虚设。
## 所以条件都用「玩家做过什么」（统计计数 / 运行时 flag）。
##
##   id     稳定标识（存进存档，改了会让老存档丢进度，所以别改）
##   title  一行标题
##   desc   详细说明（显示在引导面板里）
##   hint   检测条件的简短描述
##   check  检测条件的 key，见 is_step_done()
const STEPS := [
	{
		"id": "select",
		"title": "选中一只伙伴",
		"desc": "点击地图上的宝可梦，或按 Tab 循环切换。选中后右下角会显示它的详细数据。",
		"hint": "点一下伙伴",
		"check": "selected",
	},
	{
		"id": "harvest",
		"title": "砍几棵树，攒下木材",
		"desc": "选中伙伴后，点击地图上的树。伙伴会走过去砍树，木材进营地仓库。"
			+ "木材是建造的基础，先砍 3 棵。",
		"hint": "累计采集 3 次",
		"check": "harvest3",
	},
	{
		"id": "build",
		"title": "亲手建成一座建筑",
		"desc": "点底部「建造」→ 选一个设施 → 点空地放下。放下后伙伴会自动去施工。"
			+ "开局送的营地不算，得自己建一座。",
		"hint": "建成 1 座建筑",
		"check": "built1",
	},
	{
		"id": "sleep",
		"title": "让伙伴睡一觉",
		"desc": "精力低于 8% 时伙伴会自动去找床。你也可以选中它后点床，"
			+ "手动命令它去休息。睡醒后精力回满，心情也会变好。",
		"hint": "有伙伴睡过床",
		"check": "slept",
	},
	{
		"id": "cook",
		"title": "把树果做成食物",
		"desc": "木桌能把 6 个树果做成 3 份食物。食物回复饱食度比生树果多得多。"
			+ "造好桌子后，伙伴空闲时会自动去做饭。",
		"hint": "做过 1 次饭",
		"check": "cooked",
	},
	{
		"id": "ledger",
		"title": "查看物资账本",
		"desc": "点「账本」记录每一样东西从哪来、到哪去。"
			+ "东西莫名其妙变少时，先来这里查。",
		"hint": "打开过账本",
		"check": "ledger_opened",
	},
	{
		"id": "breed",
		"title": "孵出第一只新伙伴",
		"desc": "造「繁殖基地」，两只**同星级 + 同属性**的伙伴会自动配对产蛋；"
			+ "再造「孵化器」把蛋放进去，就能孵出新伙伴。这是扩充队伍的主要途径。",
		"hint": "孵出 1 只新伙伴",
		"check": "hatched1",
	},
]

## 已完成步骤的 id 列表（存进存档）
static var _done: Array[String] = []
## 运行时标记（不存档，每次进游戏重置）
static var _flags: Dictionary = {}


static func reset() -> void:
	_done.clear()
	_flags.clear()


static func done_steps() -> Array:
	var out: Array = []
	for i in STEPS.size():
		if String(STEPS[i]["id"]) in _done:
			out.append(i)
	return out


## 当前应该做的那一步的下标；全做完返回 -1
static func current_index() -> int:
	for i in STEPS.size():
		if not (String(STEPS[i]["id"]) in _done):
			return i
	return -1


## 标记某个运行时 flag（比如「打开过账本」）
static func mark(flag: String) -> void:
	_flags[flag] = true


static func has(flag: String) -> bool:
	return bool(_flags.get(flag, false))


## 检查某一步是否达成。达成则记入 _done 并返回 true。
##
## 注意：这里需要访问 Game / main 的运行时状态，所以由调用方（main.gd）
## 把上下文传进来，而不是 Guide 自己去抓全局单例 —— 这样 Guide 是纯函数式的，
## 可以单独测试。
static func check_step(index: int, ctx: Dictionary) -> bool:
	if index < 0 or index >= STEPS.size():
		return false
	var id := String(STEPS[index]["id"])
	if id in _done:
		return true
	var ok := false
	match String(STEPS[index]["check"]):
		"selected":
			ok = bool(ctx.get("has_selection", false))
		"wood20":
			ok = int(ctx.get("wood", 0)) >= 20
		"harvest3":
			ok = int(ctx.get("harvested", 0)) >= 3
		"built1":
			ok = int(ctx.get("built", 0)) >= 1
		"bed1":
			ok = int(ctx.get("beds", 0)) >= 1
		"slept":
			ok = bool(ctx.get("slept", false))
		"cooked":
			ok = int(ctx.get("cooked", 0)) >= 1
		"ledger_opened":
			ok = has("ledger_opened")
		"farm1":
			ok = int(ctx.get("farms", 0)) >= 1
		"hatched1":
			ok = int(ctx.get("hatched", 0)) >= 1
		_:
			ok = false
	if ok:
		_done.append(id)
	return ok


## 每帧调一次：把当前所有能达成的步骤都标完成（允许跳步 —— 玩家可能先造了桌子）。
## 返回「这一帧新完成的步骤下标」，调用方用它弹提示。
static func poll(ctx: Dictionary) -> Array:
	var newly: Array = []
	for i in STEPS.size():
		var id := String(STEPS[i]["id"])
		if id in _done:
			continue
		if check_step(i, ctx):
			newly.append(i)
	return newly


# ---------------------------------------------------------------- 存档

static func to_dict() -> Dictionary:
	return {"done": _done.duplicate()}


static func from_dict(d: Dictionary) -> void:
	_done.clear()
	_flags.clear()
	if not (d is Dictionary):
		return
	var raw = d.get("done", [])
	if raw is Array:
		for e in raw:
			var s := String(e)
			# 只认还在 STEPS 里的 id —— 删掉的步骤不会污染存档
			for st in STEPS:
				if String(st["id"]) == s:
					_done.append(s)
					break
