class_name GameData
extends RefCounted

## 全局静态数据。所有图集坐标都用「像素矩形」而不是格子坐标，
## 因为这些 Sprout Lands 精灵的包围盒几乎都不对齐 16px 网格
## （比如床是 14x22，跨 1x2 格；树是 24x31，跨 2x2 格）。
## 每个矩形都经 PIL 连通域分析核对过。

# ---------- 资源 ----------
#
# v3 起资源带 `cat`（分类）和 `tier`（稀有度），UI 按分类分组显示。
# 加新资源只要在这里加一行 —— `Game.res` 是自由字典，`RES_DEFS` 只负责
# 「怎么显示、归哪一类」，两者不耦合（存档里读到未知 id 也不会崩）。
#
# cat: material 材料 / food 食物 / currency 货币 / special 特殊
const RES_DEFS := {
	# —— 货币（最底层通用等价物，任何物资都能在集市换成它）——
	"gold": {"name": "金币", "cat": "currency", "tier": 1,
		"img": "gold",
		"color": Color("f0c040"),
		"desc": "营地通用货币。物资可在此换成金币，金币可买万物。"},

	# —— 材料 ——
	"wood": {"name": "木材", "cat": "material", "tier": 1,
		"icon": ["Basic_Grass_Biom_things_1.png", 1, 0, 14, 29],
		"color": Color("b68962"), "desc": "砍树获得。建造的主要材料。"},
	"stone": {"name": "石料", "cat": "material", "tier": 1,
		"icon": ["Basic_Grass_Biom_things_1.png", 128, 18, 16, 12],
		"color": Color("9aa0a6"), "desc": "敲石头获得。高级建筑的骨架。"},
	"fiber": {"name": "纤维", "cat": "material", "tier": 1,
		"icon": ["Basic_Grass_Biom_things_1.png", 97, 18, 8, 5],
		"color": Color("9fbf6a"), "desc": "割草丛获得。做绳索与织物。"},

	# —— 食物 ——
	"berry": {"name": "树果", "cat": "food", "tier": 1,
		"icon": ["Basic_Grass_Biom_things_1.png", 33, 33, 13, 14],
		"color": Color("c96a72"), "desc": "采灌木与果园获得。可直接吃，也能下锅。"},
	"food": {"name": "食物", "cat": "food", "tier": 2,
		"icon": ["Basic_Plants.png", 65, 0, 15, 15],
		"color": Color("e8cfa6"), "desc": "木桌烹饪树果得到。回复饱食度最高。"},
	"egg": {"name": "精灵蛋", "cat": "special", "tier": 3,
		"img": "egg",
		"color": Color("e8dcc0"), "desc": "繁殖基地产出。放进孵化器可孵出新伙伴。"},
}

## 分类显示顺序与标题（UI 用）。没列出的分类排最后。
const RES_CATS := [
	{"id": "currency", "name": "货币", "color": Color("f0c040")},
	{"id": "material", "name": "材料", "color": Color("b68962")},
	{"id": "food", "name": "食物", "color": Color("e8cfa6")},
	{"id": "special", "name": "特殊", "color": Color("c9a8d8")},
]

## 资源 → 分类（未知资源归 "material"，保证 UI 永远有地方放）
static func res_cat(res_id: String) -> String:
	var d: Dictionary = RES_DEFS.get(res_id, {})
	return String(d.get("cat", "material"))


static func res_name(res_id: String) -> String:
	var d: Dictionary = RES_DEFS.get(res_id, {})
	return String(d.get("name", res_id))


## 按分类把资源 id 分组，组内按 RES_DEFS 声明顺序。
## 返回 [{id, name, color, items:[{id, name, color, tier, desc}]}]
static func res_groups(owned: Dictionary) -> Array:
	var out: Array = []
	for cat in RES_CATS:
		var cid := String(cat["id"])
		var items: Array = []
		for rid in RES_DEFS.keys():
			var d: Dictionary = RES_DEFS[rid]
			if String(d.get("cat", "material")) != cid:
				continue
			items.append({
				"id": rid, "name": String(d.get("name", rid)),
				"color": d.get("color", Color("b0a89a")),
				"tier": int(d.get("tier", 1)),
				"desc": String(d.get("desc", "")),
			})
		if items.is_empty():
			continue
		out.append({"id": cid, "name": String(cat["name"]),
			"color": cat["color"], "items": items})
	# 兜底：存档里有、但 RES_DEFS 里没声明的资源，塞进「其他」
	var known := {}
	for rid in RES_DEFS.keys():
		known[rid] = true
	var others: Array = []
	for rid in owned.keys():
		if known.has(rid):
			continue
		others.append({"id": String(rid), "name": String(rid),
			"color": Color("8a8a8a"), "tier": 1, "desc": "未登记的资源"})
	if not others.is_empty():
		out.append({"id": "other", "name": "其他", "color": Color("8a8a8a"), "items": others})
	return out

# ---------- 建筑 ----------
#
# 每个建筑必须有**实际功能**，而且功能要能被玩家看见（UI 里直接写规则）。
# 字段说明：
#   size    占格数
#   cost    建造花费
#   art     [图集,x,y,w,h]，null 表示自绘（农田/孵化器/繁殖基地）
#   desc    一句话说明（显示在建造栏 tooltip）
#   fx      功能效果，**键是效果名、值是数值**。这是「规则」的唯一真相源，
#           伙伴逻辑和 UI 说明都从这里读，不会出现「说明写的和实际跑的不一样」。
#             rest_energy   每秒回复精力（睡觉时）
#             rest_mood     每秒回复心情
#             cook          能否烹饪（true/false）
#             cook_rate     烹饪产出倍率
#             store         仓储容量
#             mood_aura     范围内每秒心情加成
#             breed         是否繁殖基地
#             incubate      是否孵化器
#             farm          是否农田
#   capacity 可容纳伙伴数（一般 0 = 不限）
#   tags    给 UI 分组用：furniture / food / production / special
const BUILD_DEFS := {
	"bed": {
		"name": "木床", "size": Vector2i(1, 2), "cost": {"wood": 120, "fiber": 4},
		"art": ["Basic_Furniture.png", 1, 26, 14, 22],
		"desc": "伙伴睡觉恢复精力。",
		"tags": ["furniture"],
		"fx": {"rest_energy": 0.020, "rest_mood": 0.004},
		"rules": "睡觉时精力 +0.020/秒、心情 +0.004/秒。精力满自动起床。",
	},
	"chest": {
		"name": "储物箱", "size": Vector2i(1, 1), "cost": {"wood": 80, "fiber": 2},
		"art": ["Chest.png", 16, 18, 16, 14],
		"desc": "提升营地仓储上限。",
		"tags": ["furniture"],
		"fx": {"store": 40},
		"rules": "仓储上限 +40。物资超出上限会腐坏（每小时 -2%）。",
	},
	"table": {
		"name": "木桌", "size": Vector2i(1, 1), "cost": {"wood": 60},
		"art": ["Basic_Furniture.png", 49, 49, 14, 14],
		"desc": "把树果做成食物。会自动持续生产。",
		"tags": ["food"],
		"fx": {"cook": true, "cook_rate": 1.0},
		"rules": "像农田一样**自动持续生产**：只要树果 ≥ 6、食物没堆满，就按 COOK_SECONDS 慢慢推进；"
			+ "进度满一次消耗 6 树果 → 产出 3 食物，然后接着下一轮。"
			+ "伙伴来做一次饭是**加速**（一次推进一大截），不是唯一产出途径。",
	},
	"chair": {
		"name": "木凳", "size": Vector2i(1, 1), "cost": {"wood": 40},
		"art": ["Basic_Furniture.png", 67, 33, 10, 13],
		"desc": "坐着休息，缓慢回精力。",
		"tags": ["furniture"],
		"fx": {"rest_energy": 0.008, "rest_mood": 0.002},
		"rules": "休息时精力 +0.008/秒。比床慢，但占地小、便宜。",
	},
	"farm": {
		"name": "树果园", "size": Vector2i(2, 2), "cost": {"wood": 40},
		"art": null,
		"farm": true,
		"desc": "种树果。伙伴会来照料与收获。",
		"tags": ["production"],
		"fx": {"farm": true, "farm_yield": 3},
		"rules": "每秒生长 +0.012。成熟后伙伴收获，得 3 + 耕作技能×0.35 个树果。",
	},
	"flowerpot": {
		"name": "盆栽", "size": Vector2i(1, 1), "cost": {"wood": 30},
		"art": ["Basic_Furniture.png", 51, 0, 11, 15],
		"desc": "装饰，给附近伙伴加心情。",
		"tags": ["furniture"],
		"fx": {"mood_aura": 0.003},
		"rules": "半径 4 格内的伙伴心情 +0.003/秒。可叠加，最多 3 个生效。",
	},
	"incubator": {
		"name": "孵化器", "size": Vector2i(2, 1), "cost": {"wood": 200, "stone": 100},
		"art": null,
		"desc": "把精灵蛋孵成伙伴。",
		"tags": ["special"],
		"fx": {"incubate": true, "incubate_rate": 1.0},
		"rules": "放入精灵蛋后开始孵化，进度 +0.9%/秒（约 111 秒）。"
			+ "孵化完成点击领取，新伙伴出现在旁边。",
	},
	"breeder": {
		"name": "繁殖基地", "size": Vector2i(2, 2), "cost": {"wood": 300, "stone": 200},
		"art": null,
		"desc": "同星级同属性的两只伙伴可繁育出蛋。",
		"tags": ["special"],
		"fx": {"breed": true, "breed_rate": 1.0},
		"rules": "放入两只**同星级 + 同属性**的伙伴，产出精灵蛋："
			+ "40% 父方、40% 母方、10% 同星级其他种、10% 失败（空蛋）。"
			+ "每轮 60 秒，消耗双方各 25 精力。",
	},

	# ---------------- 第二批：让金币有地方花、让战斗有地方打 ----------------
	#
	# 这一批的共同思路是「**功能依赖**」：单独造出来没意义，要配合别的系统才成立。
	#   商铺 ← 金币（没有商铺，金币只能等商队）
	#   战斗场 ← 伙伴等级（没有战斗场，等级只是个数字）
	#   水井 ← 农田（水井让农田从「够用」变成「有余」）
	#   大仓库 ← 仓储上限（后期物资一多就腐坏）
	#   道馆 ← 全部（长线目标：一队够强的伙伴才打得过）
	#   火盆 ← 心情（夜间唯一的心情来源，比盆栽强）

	"shop": {
		"name": "商铺", "size": Vector2i(2, 2), "cost": {"wood": 260, "stone": 80},
		"art": ["Wooden_House.png", 3, 0, 34, 73],
		"desc": "常驻商店。随时能买卖，但价钱不如商队。",
		"tags": ["special"],
		"fx": {"shop": true},
		"rules": "随时开门，不用等商队。"
			+ "**卖**：按商队收购价的 60% 收你的物资（商队是 100%，但它两天才来一次）。"
			+ "**买**：只卖营地造不出来的东西（食物 / 精灵蛋），且比商队贵 50%。"
			+ "不卖木材石料纤维 —— 否则「卖木材→买木材」就成套利了。",
	},
	"arena": {
		"name": "战斗场", "size": Vector2i(3, 3), "cost": {"wood": 400, "stone": 300},
		"art": null,
		"desc": "派伙伴打模拟战，赢了拿金币与经验。",
		"tags": ["battle"],
		"fx": {"arena": true},
		"rules": "选一只伙伴挑战一场模拟战（对手按你的等级生成）。"
			+ "实时战斗，最多 90 秒，超时按剩余血量判。"
			+ "赢了给金币（按对手战力算），输了我方全体掉一点心情。"
			+ "**每天只能打 3 场** —— 不然练级会变成无限刷金。",
	},
	"brazier": {
		"name": "火盆", "size": Vector2i(1, 1), "cost": {"wood": 45, "stone": 25},
		"art": null,
		"desc": "夜里给附近伙伴加心情。",
		"tags": ["furniture"],
		"fx": {"mood_aura": 0.006},
		"rules": "半径 5 格内伙伴心情 +0.006/秒（盆栽的两倍）。"
			+ "**夜里（19:00–06:00）效果再翻倍** —— 白天烧着也是烧着。",
	},
	"well": {
		"name": "水井", "size": Vector2i(2, 2), "cost": {"wood": 150, "stone": 200},
		"art": null,
		"desc": "让农田自动浇水，长得更快。",
		"tags": ["production"],
		"fx": {"well": true, "farm_boost": 0.5},
		"rules": "所有农田的生长速度 **+50%**（0.012 → 0.018/秒）。"
			+ "一座水井就能覆盖全营地，多造不叠加。",
	},
	"big_chest": {
		"name": "大仓库", "size": Vector2i(2, 2), "cost": {"wood": 220, "stone": 60},
		"art": null,
		"desc": "仓储上限 +150。",
		"tags": ["furniture"],
		"fx": {"store": 150},
		"rules": "仓储上限 +150（普通储物箱是 +40）。"
			+ "后期物资一多就会腐坏，大仓库是唯一的解法。",
	},
	"gym": {
		"name": "道馆", "size": Vector2i(3, 3), "cost": {"wood": 800, "stone": 600, "fiber": 120},
		"art": null,
		"desc": "挑战道馆主。赢了拿稀有蛋与大笔金币。",
		"tags": ["battle"],
		"fx": {"gym": true},
		"rules": "道馆主是一队 **比你最强伙伴高 2 级** 的精灵，共 3 只。"
			+ "打赢一次就通关一座道馆，全国共 5 座（金木水火土各一）。"
			+ "奖励：稀有蛋 1 颗 + 200 金 + 全体伙伴心情大幅回升。"
			+ "打输可以重来，但每次要花 50 金报名费。",
	},
}

## 建造分类（UI 里分组显示，也用来做「建造 / 拆除」两个页签）
##
## **顺序就是 UI 里的页签顺序**：常用/便宜的在前，战斗这种后期玩法放最后。
## 建筑变多之后建造栏一屏放不下，HUD 会按这里的分组做分页 ——
## 所以新增分类只要加一行，不用去改 HUD。
const BUILD_CATS := [
	{"id": "furniture", "name": "家具"},
	{"id": "food", "name": "饮食"},
	{"id": "production", "name": "生产"},
	{"id": "special", "name": "特殊"},
	{"id": "battle", "name": "战斗"},
]


## 取建筑的功能值，带默认
static func build_fx(id: String, key: String, fallback = 0) -> Variant:
	var d: Dictionary = BUILD_DEFS.get(id, {})
	var fx: Dictionary = d.get("fx", {})
	return fx.get(key, fallback)


## 建筑规则文本（UI 直接显示，保证「说明 == 实际逻辑」）
static func build_rules(id: String) -> String:
	var d: Dictionary = BUILD_DEFS.get(id, {})
	return String(d.get("rules", d.get("desc", "")))


## 按分类分组建建筑 id
static func build_groups() -> Array:
	var out: Array = []
	for cat in BUILD_CATS:
		var cid := String(cat["id"])
		var ids: Array = []
		for bid in BUILD_DEFS.keys():
			var d: Dictionary = BUILD_DEFS[bid]
			var tags: Array = d.get("tags", [])
			if cid in tags:
				ids.append(bid)
		if not ids.is_empty():
			out.append({"id": cid, "name": String(cat["name"]), "ids": ids})
	return out


## 状态规则说明（UI「说明 → 规则」页直接显示）。
##
## **这里是唯一真相源**：Partner.tick 里的数值必须和这里一致。
## 改数值时两边一起改 —— 加这个函数就是为了让「说明」和「实际逻辑」不会走散。
static func status_rules() -> Array:
	return [
		{
			"title": "饱食度",
			"lines": [
				"每秒 -0.38%（约 4.4 分钟掉满一格）。",
				"低于 25% 时心情每秒额外 -0.5%（饿了会不高兴）。",
				"低于 14% 时伙伴会自己找吃的：优先消耗 1 份「食物」+55%，"
					+ "没有食物就吃 3 个树果 +38%。",
				"既没食物也没树果时，会先去做饭（6 树果 → 3 食物，需要木桌）；"
					+ "连做饭都做不了才去睡觉等救援，不会再卡在原地。",
				"详情卡底部有「喂食」按钮，可以手动救急。",
			],
		},
		{
			"title": "精力",
			"lines": [
				"每秒 -0.24%（约 7 分钟掉满一格）。",
				"低于 8% 时伙伴会自动去找床睡觉。",
				"睡觉时按床的 rest_energy 回复（木床 2.0%/秒，木凳 0.8%/秒），"
					+ "精力回满自动起床。",
				"床有归属：分配给别人专用的床，其他伙伴不会去睡。",
			],
		},
		{
			"title": "心情",
			"lines": [
				"饱食 > 62% 且精力 > 45% 时，每秒 +0.15%（吃饱睡好就开心）。",
				"饱食 < 25% 时每秒 -0.5%。",
				"睡觉时按床的 rest_mood 回复（木床 +0.4%/秒）。",
				"盆栽半径 4 格内每秒 +0.3%（最多 3 个叠加生效）。",
			],
		},
		{
			"title": "工作与技能",
			"lines": [
				"伙伴空闲时按「优先级 × 10 + 距离 + 冷却 × 7」挑最近最该干的活。",
				"可做的工作共 6 种：采集 / 建造 / 耕作 / 做饭 / 休息 / 繁殖。",
				"每次干活对应技能 +1（上限 20），技能越高产出越多：",
				"  采集 +技能×系数、建造每趟 -2.2~-11 工作量、耕作 +技能×0.35 个树果。",
				"优先级在详情卡「优先级」里调，0 = 不干这类活。",
			],
		},
		{
			"title": "繁殖与孵化",
			"lines": [
				"繁殖基地需要两只**同星级 + 同属性**的伙伴，双方精力都要够。",
				"每轮 60 秒，各消耗 25 精力。产出：40% 父方、40% 母方、"
					+ "10% 同星级其他种、10% 失败。",
				"孵化器每个孵一颗蛋，约 111 秒（受 incubate_rate 影响）。",
				"孵出的伙伴等级 = 1 + 天数/12，会直接加入营地。",
			],
		},
		{
			"title": "仓储与腐坏",
			"lines": [
				"储物箱每个 +40 仓储上限，只统计食物类。",
				"食物超过上限会腐坏：每小时 -2%。",
				"所有物资变动都记进「账本」，可查来源与去向。",
			],
		},
	]


## 拆除返还比例（四舍五入，至少 1）
const DEMOLISH_REFUND := 0.5


# ---------- 玩法说明（说明面板「玩法」页） ----------
#
# 需求 5：玩家不知道该「怎么玩下去」。这里把**资源循环**讲清楚：
# 每种东西从哪来、到哪去、卡住了怎么办。文案和实际数值同源
# （采集产出读 HARVEST_YIELD、仓储读 store_cap、做饭读 6 果→3 食），
# 所以改了数值说明也不会失真。

## 资源循环：从「能做什么」倒推「该干什么」
static func play_loop_rules() -> Array:
	return [
		{
			"title": "一句话循环",
			"lines": [
				"采树/石 → 造建筑 → 建筑产出更多资源 → 养更多伙伴 → 探索更远。",
				"卡住的时候看两处：左上「待办」告诉你缺什么，右下详情卡看谁快饿死了。",
			],
		},
		{
			"title": "资源从哪来、到哪去",
			"lines": [
				"木材：砍树（树/大蘑菇）。去向：所有建筑的建造材料。",
				"石料：敲石头。去向：孵化器、繁殖基地等高级建筑。",
				"纤维：采灌木/草丛。去向：床、储物箱。",
				"树果：采灌木。去向：直接吃（3 个 +38% 饱食）或做饭（6 个 → 3 份食物）。",
				"食物：木桌做饭产出。去向：吃（1 份 +55% 饱食，效率最高）。",
				"金币：卖东西 / 利息（存款 ≥100 每天 1%）。去向：远行商人。",
				"精灵蛋：繁殖基地产出。去向：孵化器 → 新伙伴。",
			],
		},
		{
			"title": "为什么会崩",
			"lines": [
				"崩盘只有一条链：没人采集 → 没树果 → 没食物 → 饿 → 心情掉光 → 不干活。",
				"防线 1：木桌。6 树果换 3 食物，是树果→饱食的最优转换。",
				"防线 2：储物箱。食物类超过仓储上限会腐坏（每小时 -2%）。",
				"防线 3：多养几只。伙伴各自独立饿，别把鸡蛋放一个篮子。",
			],
		},
		{
			"title": "中后期目标",
			"lines": [
				"繁殖基地：两只同星级同属性 → 产蛋 → 孵化 → 队伍变多。",
				"分配归属：把床/木桌分给特定伙伴，避免抢。",
				"账本：查每种资源的历史来源与去向，找出「一直在漏」的那一项。",
				"工作区：框一片资源密集区设成工作区，伙伴会优先去那边找活。",
			],
		},
	]


## 伙伴行动逻辑：需求 2 要求「让玩家知道它在干什么、按什么判断」
static func behavior_rules() -> Array:
	return [
		{
			"title": "活动范围",
			"lines": [
				"每只伙伴有「家」= 出生点。离家的曼哈顿距离超过 12 格会自动往回走。",
				"找活只在家周围 13 格内搜（工作区设了会优先搜工作区）。",
				"床、木桌、木凳这些设施没有距离限制，饿了困了多远都会去。",
			],
		},
		{
			"title": "它在干什么（状态机）",
			"lines": [
				"空闲：站着发呆 0.9 秒 → 判断饿/困 → 挑活 → 附近溜达。",
				"走路：沿 A* 路径走，卡住 3 秒会自动重新寻路。",
				"干活：站在目标旁边播 0.3 秒动作，然后结算产出。",
				"进食 / 睡觉：到点自动进入，满足条件自动退出。",
			],
		},
		{
			"title": "怎么挑活",
			"lines": [
				"得分 = 优先级 × 10 + 距离 + 冷却 × 7，取分最低的那个。",
				"优先级：高=1 / 中=2 / 低=3 / 不做=0。不做的工作完全不参与。",
				"干完一种活会进 2.5 秒冷却，避免一直重复同一件事。",
				"找不到路的格子会被记 20 秒「黑名单」，不会一直撞墙。",
			],
		},
		{
			"title": "打断规则（优先级从高到低）",
			"lines": [
				"1. 饱食 < 14% 且有吃的 → 立刻去吃（打断任何任务）。",
				"2. 饱食 < 14% 但没吃的、树果够且有木桌 → 去做饭。",
				"3. 饱食 < 14% 且连做饭都做不了 → 去睡觉（不耗食物，回心情）。",
				"4. 精力 < 8% → 去睡觉。",
				"手动指令（点地面/点资源）也会被上面 4 条打断 —— 不然会饿死。",
			],
		},
	]


static func demolish_refund(id: String) -> Dictionary:
	var d: Dictionary = BUILD_DEFS.get(id, {})
	var cost: Dictionary = d.get("cost", {})
	var out := {}
	for k in cost.keys():
		var n := int(round(float(cost[k]) * DEMOLISH_REFUND))
		if n > 0:
			out[k] = n
	return out

# ---------- 装饰物 ----------
const DECOR_ART := {
	1: {"name": "树", "art": ["Basic_Grass_Biom_things_1.png", 20, 1, 24, 31], "w": 2, "h": 2, "solid": true},
	2: {"name": "灌木", "art": ["Basic_Grass_Biom_things_1.png", 0, 48, 32, 16], "w": 2, "h": 1, "solid": true},
	3: {"name": "石头", "art": ["Basic_Grass_Biom_things_1.png", 128, 18, 16, 12], "w": 1, "h": 1, "solid": true},
	4: {"name": "花", "art": ["Basic_Grass_Biom_things_1.png", 114, 37, 11, 9], "w": 1, "h": 1, "solid": false},
	5: {"name": "蘑菇", "art": ["Basic_Grass_Biom_things_1.png", 82, 2, 13, 13], "w": 1, "h": 1, "solid": false},
	6: {"name": "草丛", "art": ["Basic_Grass_Biom_things_1.png", 97, 18, 8, 5], "w": 1, "h": 1, "solid": false},
	7: {"name": "树", "art": ["Basic_Grass_Biom_things_1.png", 52, 1, 24, 31], "w": 2, "h": 2, "solid": true},
	8: {"name": "树", "art": ["Basic_Grass_Biom_things_1.png", 1, 0, 14, 29], "w": 1, "h": 2, "solid": true},
	9: {"name": "花", "art": ["Basic_Grass_Biom_things_1.png", 80, 35, 16, 10], "w": 1, "h": 1, "solid": false},
	10: {"name": "苹果", "art": ["Basic_Grass_Biom_things_1.png", 100, 4, 10, 11], "w": 1, "h": 1, "solid": false},
	11: {"name": "大蘑菇", "art": ["Basic_Grass_Biom_things_1.png", 129, 34, 14, 29], "w": 1, "h": 2, "solid": false},
}

## 采集物产出（decor id -> {res, base, skill}）
const HARVEST_YIELD := {
	1: {"res": "wood", "base": 3, "skill": 0.35},
	2: {"res": "berry", "base": 1, "skill": 0.15},
	3: {"res": "stone", "base": 1, "skill": 0.2},
	6: {"res": "fiber", "base": 2, "skill": 0.25},
	7: {"res": "wood", "base": 4, "skill": 0.35},
	8: {"res": "wood", "base": 3, "skill": 0.35},
}

const HARVESTABLE := [1, 2, 3, 6, 7, 8]

## 采集冷却（游戏秒）。这是「产出多少」唯一的旋钮，改这一个数字就能调节奏。
## 实测（2 伙伴、`--new --sim=90`，3 倍速 = 270 游戏秒）：
##   冷却 12 秒 → 35 次 / 2 只 / 0.1875 日 = **93.3 次/只/日**
##              → 木料 +87（2 只共）= **464 木/日**（每趟约 2.5 木，含草丛/石料）
##              → 繁殖基地（300 木）2 伙伴 **15.5 分钟** ✓ 落在 10–20 目标区间
## 注意：实测效率约 95%（纯模型 98.6 次/日），因为营地附近就有草丛和树，
## 伙伴几乎不用跑远路。**别再用「走路占大头」的假设去估**——那是加草丛之前的旧数据。
## 详细推导见 docs/07-金币经济设计提案.md §5.5。
const HARVEST_CD := 12.0

# ---------- 木桌烹饪（和树果园同一套「被动生产 + 伙伴加速」思路） ----------
#
# 原来木桌是**纯手动**的：必须有个伙伴走过来、干 1.5 秒，才产 3 份食物，
# 然后 30 秒冷却。伙伴一忙（采集/建造/睡觉），食物就断供，玩家只能干看着。
#
# 现在改成和树果园一样：木桌自己攒进度（存在建筑的 "cook" 字段里），
# 攒满一轮就自动结算一次。伙伴来做一次饭 = **直接推进一大截**，
# 所以「派人做饭」仍然是加速手段，而不是唯一手段。
#
# 这个改动没有动经济：配方、产出、食物上限全部沿用旧值。
## 自然攒满一轮要多少游戏秒（和农田的 1/0.012 ≈ 83 秒同一量级）
const COOK_SECONDS := 100.0
## 一轮的配方与产出（和旧的 _try_cook 完全一致）
const COOK_BERRY_COST := 6
const COOK_FOOD_OUT := 3
## 食物堆到这个数就停产 —— 否则树果会被白白烧成堆不下的食物
#
# **必须明显高于开局食物 16**（`Game.START_RES["food"]`）：原来是 8，
# 结果新开局的木桌一上来就是「食物堆满、停产」状态 —— 玩家看到桌子不动，
# 只会以为它坏了。取 30 大约是 6 只伙伴一天的口粮（4.7 份/只/天），
# 既不会让食物无限堆，也不至于开局就锁死。
const COOK_FOOD_CAP := 30
## 伙伴手动做一次饭推进多少进度（0~1）。0.6 = 来两趟就够一轮。
const COOK_HAND_PUSH := 0.6

## 木桌现在能不能继续生产：原料够 + 成品没堆满。
## **两边（被动 tick 和伙伴做饭）都必须走这一个判断**，否则会各扣各的、扣成负数。
static func can_cook(berry: int, food: int) -> bool:
	return berry >= COOK_BERRY_COST and food < COOK_FOOD_CAP

## 把烹饪进度推进 amount（0~1），返回 {progress: 剩余进度, rounds: 跨过了几轮}。
## 只做纯计算，**不碰资源** —— 扣料/加成品由调用方做，因为两边日志文案不同。
static func cook_advance(progress: float, amount: float) -> Dictionary:
	var p := progress + amount
	var rounds := 0
	while p >= 1.0:
		p -= 1.0
		rounds += 1
	return {"progress": p, "rounds": rounds}

# ---------- 需求衰减（伙伴和「口粮天数」共用，别在两处各写一份） ----------
#
# 单位都是「每实时秒」。1x 下 1 实时秒 = 1 游戏分钟，所以一天 = 1440 实时秒。
# 饱食从 1.0 掉到 0 需要 1/0.0018 ≈ 555 秒 ≈ 9.3 实时分钟 ≈ 0.39 游戏天；
# 一份食物回 0.55，所以一天要吃 1440×0.0018÷0.55 ≈ 4.7 份。
# 原来写的是 0.0038，一天要吃 10 份 —— 口粮面板一开始就显示「约 0 天」，
# 玩家会以为马上要饿死，其实只是数值定得太凶。
const HUNGER_DRAIN := 0.0018
const ENERGY_DRAIN := 0.0024
## 吃一份「食物」回多少饱食
const MEAL_RESTORE := 0.55
## 一天有多少实时秒（1x）
const SECONDS_PER_DAY := 1440.0

## 一个伙伴一天吃掉几份食物。口粮面板直接用它算天数。
static func food_per_partner_day() -> float:
	return SECONDS_PER_DAY * HUNGER_DRAIN / MEAL_RESTORE


# ---------- 金币经济（docs/07-金币经济设计提案.md） ----------
#
# 三条硬约束，改任何一条都要重算另外两条：
#   1. 收入封顶：每次商队最多付 CARAVAN_WALLET_MAX 金
#   2. 支出随规模：维护费 = 伙伴数 × UPKEEP_PARTNER + 建筑数 × UPKEEP_BUILDING
#   3. 平衡点：每周期支出 = 钱包封顶 → 伙伴数 ≈ 14（见提案 §5.1）

## 每只伙伴每天的金币维护费
const UPKEEP_PARTNER := 4.0
## 每座**已完工建筑**每天的金币维护费（按建筑数，不是格子数！见 World.count_buildings）
const UPKEEP_BUILDING := 0.15

## 商队周期（游戏日）。2 天 = 48 实时分钟，一次 3 小时会话能遇到 4 次。
const CARAVAN_CYCLE_DAYS := 2
## 商队停留多久（游戏日）。停留期内都能交易。
const CARAVAN_STAY_DAYS := 1
## 商队到达时刻（游戏小时）
const CARAVAN_ARRIVE_HOUR := 8

## 钱包：第 n 次商队的收购预算 = min(封顶, 起价 + 每次成长 × (n-1))
const CARAVAN_WALLET_BASE := 40
const CARAVAN_WALLET_STEP := 8
const CARAVAN_WALLET_MAX := 120

## 欠费时的惩罚
## 心情按 -0.005/秒 掉（等于「一直在挨饿」，见 partner.gd:409），
## 但**必须有下限**，否则 0.76/0.005 = 152 游戏秒就归零并锁死。
const DEBT_MOOD_DRAIN := 0.005
const DEBT_MOOD_FLOOR := 0.30
## 欠费时采集/建造产出打这个折扣
const DEBT_OUTPUT_MUL := 0.85

## 商队收购单价（金/个）
const SELL_PRICE := {
	"wood": 1, "stone": 2, "fiber": 2, "berry": 1, "food": 3, "egg": 25,
}

## 第 n 次商队的钱包
static func caravan_wallet(n: int) -> int:
	return mini(CARAVAN_WALLET_MAX,
		CARAVAN_WALLET_BASE + CARAVAN_WALLET_STEP * (n - 1))


## 每天维护费
static func upkeep_per_day(partners: int, buildings: int) -> float:
	return UPKEEP_PARTNER * float(partners) + UPKEEP_BUILDING * float(buildings)


# ---------- 战斗场 / 道馆（第二批建筑） ----------
#
# 这一节是「战斗」的**数值入口**。战斗逻辑本身在 battle.gd（纯函数、无节点），
# 这里只定义「打一场值多少钱、能打几场、对手多强」—— 改平衡只动这里。
#
# 三条硬约束（和商队那三条并列）：
#   1. 战斗**不是**金币的主要来源。它是一场 20~60 金的小额收入，
#      主要价值是「给伙伴等级一个用处」。如果战斗能稳定刷金，
#      商队和商铺的经济设计就全废了。
#   2. 每天有上限（ARENA_DAILY）。没有上限的话，练级 = 刷金，无限循环。
#   3. 输赢都要有代价：赢了掉精力，输了我方全体掉心情。
#      只给奖励不给代价，玩家会一直点，点成一键刷金。

## 战斗场每天能打几场
const ARENA_DAILY := 3
## 战斗场赢了给多少金（按对手战力再乘一个系数，见 arena_reward）
const ARENA_REWARD_BASE := 12
## 每点对手战力折算多少金
const ARENA_REWARD_PER_POWER := 0.55
## 单场奖励上限（防止高等级刷出天价）
const ARENA_REWARD_MAX := 60
## 打完一场，我方出战的伙伴掉多少精力（不论输赢）
const ARENA_ENERGY_COST := 0.18
## 输了之后我方全体掉多少心情
const ARENA_LOSE_MOOD := 0.08

## 道馆的属性顺序（也是「通关进度」的显示顺序）
const GYM_ELEMENTS := ["金", "木", "水", "火", "土"]
## 道馆报名费（每次挑战先扣，输了不退 —— 这是「打不过就先别打」的信号）
const GYM_FEE := 50
## 道馆主比我方最强伙伴高几级
const GYM_LEVEL_BONUS := 2
## 道馆队伍有几只
const GYM_TEAM_SIZE := 3
## 打赢道馆的奖励
const GYM_REWARD_GOLD := 200
const GYM_REWARD_MOOD := 0.25


## 战斗场的单场奖励（金）。`enemy_power` 是 Battle.enemy_power() 的返回值。
static func arena_reward(enemy_power: float) -> int:
	var v := float(ARENA_REWARD_BASE) + enemy_power * ARENA_REWARD_PER_POWER
	return clampi(int(round(v)), 1, ARENA_REWARD_MAX)


## 道馆报名费（金）。**第一座免费** —— 新手刚造出道馆时通常没钱，
## 收 50 金会直接劝退；打过一座之后玩家已经理解这套玩法，再收才合理。
static func gym_fee(cleared: int) -> int:
	return 0 if cleared <= 0 else GYM_FEE


# ---------- 工作类型 ----------
#
# **这里是「伙伴能干什么」的唯一清单**：详情卡「优先级」面板、自动挑活的
# 候选集、说明文档都从 WORK_DEFS 读。加一种工作只要在这里加一行 +
# 在 Partner._find_job 里补一个分支，UI 会自动多出一列。
#
# priority 默认值：1 高 / 2 中 / 3 低 / 0 不做
const WORK_DEFS := [
	{"id": "harvest", "name": "采集", "color": Color("8fbf6a"), "prio": 1,
		"desc": "砍树、敲石、采灌木与草丛。产出木材/石料/树果/纤维。"},
	{"id": "build", "name": "建造", "color": Color("7fa8c9"), "prio": 2,
		"desc": "把规划好的建筑盖完。技能越高每趟减的工作量越多。"},
	{"id": "farm", "name": "耕作", "color": Color("c98fb0"), "prio": 2,
		"desc": "给树果园浇水、收成熟的果子。"},
	{"id": "cook", "name": "做饭", "color": Color("e8c88a"), "prio": 2,
		"desc": "在木桌把 6 树果做成 3 食物。食物回复饱食度最高。"},
	{"id": "rest", "name": "休息", "color": Color("9c8fc9"), "prio": 0,
		"desc": "主动去木凳坐着回精力与心情。默认「不做」，需要时才开。"},
	{"id": "breed", "name": "繁殖", "color": Color("d8a0c0"), "prio": 2,
		"desc": "去繁殖基地配种产蛋（需要同星级同属性的两只）。"},
]

## 优先级面板里显示的列（顺序即显示顺序）
const WORK_IDS := ["harvest", "build", "farm", "cook", "rest", "breed"]


## 取某种工作的显示名
static func work_name(wid: String) -> String:
	for w in WORK_DEFS:
		if String(w["id"]) == wid:
			return String(w["name"])
	return wid


## 取某种工作的默认优先级
static func work_default_prio(wid: String) -> int:
	for w in WORK_DEFS:
		if String(w["id"]) == wid:
			return int(w.get("prio", 2))
	return 0


## 取某种工作的显示色
static func work_color(wid: String) -> Color:
	for w in WORK_DEFS:
		if String(w["id"]) == wid:
			return w["color"]
	return C_TEXT_DIM


## 取某种工作的一句话说明
static func work_desc(wid: String) -> String:
	for w in WORK_DEFS:
		if String(w["id"]) == wid:
			return String(w.get("desc", ""))
	return ""

# ---------- 色调 ----------
const C_BG := Color("1b1714")
const C_PANEL := Color(0.11, 0.10, 0.09, 0.94)
const C_PANEL_SOFT := Color(0.16, 0.15, 0.13, 0.92)
const C_BORDER := Color(0.35, 0.31, 0.26, 0.9)
const C_TEXT := Color("e8dfd0")
const C_TEXT_DIM := Color("9a8f80")
const C_ACCENT := Color("d8a24a")
const C_GOOD := Color("8fbf6a")
const C_WARN := Color("d97b52")
const C_BAD := Color("c9524b")
const C_SELECT := Color("f0c060")
const C_TITLEBAR := Color(0.24, 0.16, 0.11, 0.98)


## 资源图标。两种来源：
##   1. `img` 键 → art/icons/<img>.png 整图（素材参考给的单图素材，如金币/精灵蛋）
##   2. `icon` 键 → 从图集里按像素切一块（草地生物图集等）
## 两种都走 Art 的缓存，调用方不用关心。
static func res_icon(res_id: String, px: Vector2i = Vector2i(14, 14)) -> Texture2D:
	var d: Dictionary = RES_DEFS.get(res_id, {})
	if d.is_empty():
		return null
	if d.has("img"):
		return Art.icon(String(d["img"]), px)
	var a: Array = d["icon"]
	return Art.px_tex(Art.P_TILES + String(a[0]), a[1], a[2], a[3], a[4])


static func build_tex(id: String) -> ImageTexture:
	var d: Dictionary = BUILD_DEFS.get(id, {})
	if d.is_empty() or d["art"] == null:
		return null
	var a: Array = d["art"]
	return Art.px_tex(Art.P_TILES + String(a[0]), a[1], a[2], a[3], a[4])


static func decor_tex(which: int) -> ImageTexture:
	var d: Dictionary = DECOR_ART.get(which, {})
	if d.is_empty():
		return null
	var a: Array = d["art"]
	return Art.px_tex(Art.P_TILES + String(a[0]), a[1], a[2], a[3], a[4])
