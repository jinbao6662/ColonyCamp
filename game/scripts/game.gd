extends Node

## 全局状态：资源、时间、事件日志、速度控制。
## 作为 autoload 挂在 /root/Game。
##
## v3 变化：
##   - 资源从 4 种扩到带分类（材料/食物/货币/特殊），金币是最底层通用货币；
##   - 每次资源变动都写进 `ledger`（物资账本，100 条），可溯源「从哪来、到哪去」；
##   - 仓储有上限，超出会腐坏 —— 逼玩家造储物箱，也让「物资」有重量感。

signal res_changed
signal log_added(text: String, kind: String)
signal time_changed
signal ledger_changed

## 存档格式版本（和 SaveGame.VERSION 独立：这里是「Game 这一块的结构版本」）
const SAVE_VERSION := 2

## 初始资源。**只给最低限度的启动物资**，其余靠自己采集 —— 这是新手引导的第一课。
## 食物 16 + 树果 20 = 36，比储物箱的 40 上限**故意留 4 点余量**：
## 正好顶满的话，玩家捡到第一颗树果就会触发腐坏，体验很怪。
## 开局金币 12：刚好够买一份「口粮 + 一点木料」的应急量，
## 但不够盖任何一座建筑 —— 逼玩家第一次去商队卖货。
## 维护费一天 8.9 金（2 伙伴 6 建筑），所以这 12 金只够撑 1.3 天。
const START_RES := {"wood": 40, "berry": 20, "stone": 0, "fiber": 0, "food": 16, "gold": 12, "egg": 0}

var res := START_RES.duplicate()

# 游戏时间：1x 下 1 实时秒 = 1 游戏分钟，即 1 天 = 24 分钟实时
const MIN_PER_SEC := 1.0
var day := 1
var hour := 8
var minute := 20
var _min_accum := 0.0

var speed := 1.0
var paused := false

var logs: Array[Dictionary] = []

## 物资账本：每条 {res, delta, before, after, reason, src, day, hour, minute}
## 只留最近 LEDGER_MAX 条（FIFO）。这是「可溯源」的核心 ——
## 玩家能查到「这 20 木材是第 3 天 09:12 砍树来的」。
const LEDGER_MAX := 100
var ledger: Array[Dictionary] = []

## 统计
var stat_harvested := 0
var stat_built := 0
var stat_cooked := 0
var stat_hatched := 0
## 有没有伙伴睡过床（新手引导用，跨系统观测点）
var stat_slept := false

## 存档 id：同一局的所有存档共用一个，用来区分「读档」和「新开局」
var save_id := ""

## 上一块读到但不认识的字段，保存时原样写回（见 SaveGame.keep_unknown）
var _unknown: Dictionary = {}

## 仓储上限（由建筑提供，main.gd 每帧同步）。0 = 不限。
var store_cap := 0
## 腐坏计时（每秒检查一次）
var _rot_t := 0.0
## 累积的物资变动，用来合并同一来源的连续变动，避免账本被刷爆
var _ledger_merge: Dictionary = {}
var _ledger_merge_t := 0.0

## 优先工作区（全局，因为伙伴在挑活时要读它）。
## 放在 Game 而不是 main 上：伙伴拿不到 main 的引用，但能直接读 autoload。
## 也顺便解决了「工作区要进存档」的问题 —— Game.to_dict 已经在存全局状态。
var work_area := Rect2i()
var has_work_area := false

# ---------- 金币经济：维护费 / 欠费 / 商队 ----------
#
# 设计见 docs/07-金币经济设计提案.md。三条硬约束：
#   1. 收入封顶（商队钱包 max 120）
#   2. 支出随规模（维护费 = 伙伴数×4 + 建筑数×0.15）
#   3. 平衡点 ≈ 14 只伙伴 —— 超过就亏，逼玩家做取舍

## 今天欠了多少维护费（>0 = 欠费中，伙伴心情会掉、产出打折）
var debt := 0
## 今天是第几次商队（决定钱包大小）。0 = 还没来过。
var caravan_no := 0
## 上次结算维护费是第几天（防止读档后同一天重复扣）
var upkeep_day := 0
## 本次商队已经花掉多少额度。商队走后清零（靠 caravan_no 变化判断）。
var caravan_spent := 0

# ---------- 战斗 / 道馆（第二批建筑） ----------
#
# 战斗本身是**瞬时**的（一场 90 秒，跑完就结束），所以这里只存
# 「跨场次需要记住」的东西：今天打了几场、道馆打通了几座。
#
# 为什么不存「正在打的这一场」：战斗是纯内存对象（Battle），
# 存进去要序列化 Fighter / 招式 / 冷却，收益极低 —— 读档时正在打的这场
# 直接作废（`battle_state` 里只留结果统计），玩家重开一场即可。
# 这条取舍和「孵化中的蛋要存」不同：蛋是**投入了 111 秒等待**的东西，
# 而战斗是投入了几十秒操作、输赢都能立刻重来的东西。

## 今天已经打了几场战斗场（每天重置，上限 GameData.ARENA_DAILY）
var arena_today := 0
## 上一次重置 arena_today 是第几天（防止读档后同一天重复清零/重复计满）
var arena_day := 0
## 已经通关的道馆属性（["金","木",...]）。通关一座就加一个。
var gym_cleared: Array = []
## 道馆报名费欠着没交的次数（打赢后从奖金里扣，避免「没钱打不了」死锁）
var gym_debt := 0

# ---------- 季节 / 天气 ----------
#
# 参考图右下角是「第 121 天 10:00 春季·多云」，我们照着做。
# 季节**不单独存**，直接从 day 推出来（28 天一个季节），这样：
#   1. 存档里少一个可能不一致的字段；
#   2. 老存档读进来立刻就有正确的季节，不需要迁移。
# 天气必须存 —— 它是每天随机滚出来的，推不出来。
const DAYS_PER_SEASON := 28
const SEASONS := ["春", "夏", "秋", "冬"]
## 每个季节的天气权重：{天气: 权重}
const WEATHER_TABLE := {
	"春": {"晴": 5, "多云": 4, "小雨": 3, "大风": 2},
	"夏": {"晴": 6, "多云": 3, "雷雨": 3, "闷热": 2},
	"秋": {"晴": 4, "多云": 5, "小雨": 3, "大风": 2},
	"冬": {"晴": 3, "多云": 4, "小雪": 4, "严寒": 2},
}
var weather := "晴"

## 季节序号 0..3
func season_index() -> int:
	return int((day - 1) / DAYS_PER_SEASON) % SEASONS.size()


func season_name() -> String:
	return SEASONS[season_index()]


## 右下角那一行：「春季·多云」
func season_weather_string() -> String:
	return "%s季·%s" % [season_name(), weather]


## 滚下一天的天气。季节变了会立刻用新季节的权重。
func roll_weather(rng: RandomNumberGenerator) -> void:
	var table: Dictionary = WEATHER_TABLE.get(season_name(), {"晴": 1})
	var total := 0
	for k in table.keys():
		total += int(table[k])
	if total <= 0:
		weather = "晴"
		return
	var r := rng.randi_range(1, total)
	for k in table.keys():
		r -= int(table[k])
		if r <= 0:
			weather = String(k)
			return
	weather = "晴"


## 天气对工作速度的影响（倍率）。目前只影响采集/建造，
## 后续要加「雨天作物长得快」之类，改这张表就行。
func weather_work_mul() -> float:
	match weather:
		"小雨": return 0.92
		"雷雨": return 0.80
		"大风": return 0.95
		"小雪": return 0.90
		"严寒": return 0.85
		"闷热": return 0.93
		_: return 1.0


## 天气对作物生长的影响（倍率）。雨天作物长得快，冬雪几乎不长。
## 这个函数目前还没人调用 —— 留给下一轮接进 farm 的 growth 推进。
func weather_crop_mul() -> float:
	match weather:
		"小雨": return 1.25
		"雷雨": return 1.15
		"闷热": return 1.30
		"小雪": return 0.45
		"严寒": return 0.25
		_: return 1.0


## 一个伙伴一天要吃多少「食物单位」。
## **不要在这里写死数字** —— 从 GameData 的饥饿衰减反推，
## 这样以后调饥饿速度，口粮天数会自动跟着变，不会出现「面板说够吃 3 天、
## 实际半天就饿死」这种对不上的情况。
func food_per_partner_day() -> float:
	return GameData.food_per_partner_day()


## 还能吃几天。伙伴数为 0 时返回 -1（表示不适用）。
func ration_days() -> int:
	var n := int(partners_count)
	if n <= 0:
		return -1
	var units := float(int(res.get("food", 0))) + float(int(res.get("berry", 0))) / 3.0
	var per := food_per_partner_day() * float(n)
	if per <= 0.0:
		return -1
	return int(units / per)


## 由 main 每帧同步，避免 Game 反向依赖 main。
var partners_count := 0
## 已完工建筑数（由 main 每帧同步 world.count_buildings(true)）。
## **不能自己数 buildings.size()** —— 那个是格子数，见 world.gd:count_buildings。
var buildings_count := 0


## 收今天的维护费。钱不够就转成欠费（debt），不强制扣成负数 ——
## 「负金币」在 UI 上很难看，而且会让玩家不知道自己到底欠多少。
func charge_upkeep() -> void:
	if upkeep_day == day:
		return
	upkeep_day = day
	var due := int(ceil(GameData.upkeep_per_day(partners_count, buildings_count)))
	if due <= 0:
		debt = 0
		return
	var paid := mini(due, int(res.get("gold", 0)))
	if paid > 0:
		res_add("gold", -paid, "维护费", "营地")
	debt = due - paid
	if debt > 0:
		log_event("欠维护费 %d 金（共 %d，付了 %d）" % [debt, due, paid], "warn")


## 欠费时的产出折扣。没欠费返回 1.0。
func output_mul() -> float:
	return GameData.DEBT_OUTPUT_MUL if debt > 0 else 1.0


## 本次商队还剩多少额度（金）。商队换人时自动归零 ——
## 不靠外部调 reset，而是拿 caravan_no 和记录里的比对，读档/跨天都自洽。
func caravan_gold_left() -> int:
	var n := Caravan.number_at(day, hour)
	if n <= 0:
		return 0
	if n != caravan_no:
		caravan_no = n
		caravan_spent = 0
	return maxi(0, GameData.caravan_wallet(n) - caravan_spent)


## 卖东西给商队。成功返回卖出的个数（0 = 没卖成）。
##
## 所有扣减都在这里做，UI 只负责调用 —— 这样「钱包够不够」「有没有货」
## 只有一处判断，不会出现 UI 显示能卖、实际扣不动的分裂。
func caravan_sell(res_id: String, want: int) -> int:
	if not Caravan.is_active(day, hour):
		return 0
	var left := caravan_gold_left()
	var have := int(res.get(res_id, 0))
	var n := Caravan.max_sellable(res_id, have, left)
	n = mini(n, maxi(0, want))
	if n <= 0:
		return 0
	var pay := Caravan.payout(res_id, n)
	res_add(res_id, -n, "卖出", "商队")
	res_add("gold", pay, "商队收购", String(GameData.RES_DEFS.get(res_id, {}).get("name", res_id)))
	caravan_spent += pay
	log_event("商队收购 %s ×%d，+%d 金" % [
		String(GameData.RES_DEFS.get(res_id, {}).get("name", res_id)), n, pay], "trade")
	return n


## 从商队货架买一件东西。返回 `{ok, why, egg}`。
##
## **和卖的区别：买不占商队钱包额度。** 钱包是「商队这次愿意花多少钱收货」，
## 那是商队的钱；玩家买东西付的是自己的金币，钱进商队口袋，不该扣自己的收货额度。
## 如果买也扣额度，玩家会陷入「买了蛋就卖不动木头」的怪圈 —— 两个方向互相打架。
##
## **为什么不在这里把蛋塞进队列**：蛋队列 `_breeding_state["eggs"]` 是 Main 的存档结构，
## Game 不该知道它长什么样。所以这里只负责「扣钱 + 掷出蛋」，入队由 Main 做。
## 这和 `caravan_sell` 不同 —— 那个的产物是资源，本来就在 Game 里。
func caravan_buy(good_id: String) -> Dictionary:
	if not Caravan.is_active(day, hour):
		return {"ok": false, "why": "商队不在营地", "egg": {}}
	if not Caravan.has_good(good_id):
		return {"ok": false, "why": "没有这件货", "egg": {}}
	var pr := Caravan.good_price(good_id)
	if pr <= 0:
		return {"ok": false, "why": "价格异常", "egg": {}}
	if int(res.get("gold", 0)) < pr:
		return {"ok": false, "why": "金币不够（要 %d，有 %d）" % [pr, int(res.get("gold", 0))],
			"egg": {}}
	# 种子带上已买次数：同一天买第二颗不会和第一颗一模一样，
	# 但读档后重买同一颗仍是同一个结果（不会出现「读档刷蛋」）。
	var rng := RandomNumberGenerator.new()
	rng.seed = day * 9283 + caravan_bought * 173 + 7
	caravan_bought += 1
	var egg := Caravan.roll_good_egg(good_id, rng)
	if egg.is_empty():
		return {"ok": false, "why": "货架空了", "egg": {}}
	var gname := String(Caravan.SHELF[good_id].get("name", good_id))
	res_add("gold", -pr, "购买", gname)
	log_event("从商队买了 %s（%d 金，%d★ %s）" % [
		gname, pr, int(egg.get("stars", 1)), String(egg.get("element", ""))], "trade")
	return {"ok": true, "why": "", "egg": egg}


## 累计从货架买过几件（只用来给 rng 换种子，不参与任何结算）
var caravan_bought := 0


# ---------------------------------------------------------------- 常驻商铺
#
# 和商队的区别见 shop.gd 顶部注释：商队是「有窗口、有额度」的事件，
# 商铺是「随时开门、价钱差」的常设设施。
#
# **这两个函数只在 Game 里，不在 Shop 里** —— Shop 是纯函数（算价/掷蛋），
# 真正改资源的动作必须和 caravan_sell/caravan_buy 一样集中在这里，
# 否则「UI 显示能卖、实际扣不动」的分裂会再出现一次。

## 把东西卖给商铺。返回卖出的个数（0 = 没卖成）。
##
## 和 `caravan_sell` 的差别只有两条：不检查商队在不在、没有额度上限。
## 其余（扣货/加钱/记账/日志）完全照抄，因为这两条是**同一个业务**，
## 分成两套实现迟早会出现「一边记了账本一边没记」。
func shop_sell(res_id: String, want: int) -> int:
	if not Shop.accepts(res_id):
		return 0
	var have := int(res.get(res_id, 0))
	var n := mini(maxi(0, want), Shop.max_sellable(res_id, have))
	if n <= 0:
		return 0
	var pay := Shop.payout(res_id, n)
	if pay <= 0:
		# 卖一整批还拿不到 1 金就别卖 —— 扣了货不给钱是最糟的体验。
		# 界面上「卖1」按钮对这类物资是禁用的，这里再兜一道。
		return 0
	var rname := String(GameData.RES_DEFS.get(res_id, {}).get("name", res_id))
	res_add(res_id, -n, "卖出", "商铺")
	res_add("gold", pay, "商铺收购", rname)
	log_event("商铺收购 %s ×%d，+%d 金" % [rname, n, pay], "trade")
	return n


## 从商铺买东西。返回 `{ok, why, egg}`，结构和 `caravan_buy` 一致 ——
## Main 的入队代码可以一字不改地复用。
##
## **不占用商队的 `caravan_bought` 计数**：那个计数是「读档刷蛋」的防作弊种子，
## 商铺有自己的 `shop_bought`。共用一个会让「在商铺买一颗 → 读档 → 商队的蛋变了」。
func shop_buy(good_id: String) -> Dictionary:
	if not Shop.has_good(good_id):
		return {"ok": false, "why": "没有这件货", "egg": {}}
	var pr := Shop.good_price(good_id)
	if pr <= 0:
		return {"ok": false, "why": "价格异常", "egg": {}}
	if int(res.get("gold", 0)) < pr:
		return {"ok": false, "why": "金币不够（要 %d，有 %d）" % [pr, int(res.get("gold", 0))],
			"egg": {}}
	var rng := RandomNumberGenerator.new()
	# 种子用**商铺自己的**计数器 + 一个和商队不同的盐，保证两边不会掷出同一颗蛋
	rng.seed = day * 4643 + shop_bought * 211 + 31
	shop_bought += 1
	var egg := Shop.roll_good_egg(good_id, rng)
	if egg.is_empty():
		return {"ok": false, "why": "货架空了", "egg": {}}
	var gname := String(Caravan.SHELF[good_id].get("name", good_id))
	res_add("gold", -pr, "购买", "商铺·" + gname)
	log_event("从商铺买了 %s（%d 金，%d★ %s）" % [
		gname, pr, int(egg.get("stars", 1)), String(egg.get("element", ""))], "trade")
	return {"ok": true, "why": "", "egg": egg}


## 商铺累计买过几件（只用来给 rng 换种子）
var shop_bought := 0


## 这个格子是否落在优先工作区里
func in_work_area(c: Vector2i) -> bool:
	if not has_work_area:
		return false
	return work_area.has_point(c)


# ---------------------------------------------------------------- 战斗场每日额度
#
# **为什么额度按天重置、且要单独记 arena_day**：
# 不能只靠 `_on_new_day` 清零 —— 玩家可能第 3 天打了 3 场，然后**读档**
# 到第 2 天的存档，此时 arena_today 还是 3。如果只在跨天时清，
# 读档回来会变成「今天已经打满」，而且再跨天又会清零，行为不一致。
#
# 用「记录这个数字属于哪一天」的写法（和 `upkeep_day` 同一个套路），
# 任何时刻读 `arena_left()` 都自洽，不依赖「有没有恰好经过跨天那一刻」。

## 今天还能打几场。
func arena_left() -> int:
	if arena_day != day:
		arena_day = day
		arena_today = 0
	return maxi(0, GameData.ARENA_DAILY - arena_today)


## 消耗一次战斗场次数。返回 false = 今天打满了。
func arena_consume() -> bool:
	if arena_left() <= 0:
		return false
	arena_today += 1
	return true


## 道馆还能不能打（已经通关的属性不能再打）。
func gym_available(element: String) -> bool:
	return not gym_cleared.has(element)


## 通关一座道馆。返回 true = 这次是新通关。
func gym_clear(element: String) -> bool:
	if element == "" or gym_cleared.has(element):
		return false
	gym_cleared.append(element)
	return true


## 全部道馆都打完了吗（GameData.GYM_ELEMENTS 全部通关）。
func all_gyms_cleared() -> bool:
	for el in GameData.GYM_ELEMENTS:
		if not gym_cleared.has(String(el)):
			return false
	return true


func _ready() -> void:
	add_to_group("game")


func tick(delta: float) -> void:
	if paused:
		return
	# 必须用浮点累加：每帧只走 0.0x 分钟，逐帧取整会永远停在 0
	_min_accum += delta * MIN_PER_SEC * speed
	_rot_t += delta * speed
	_ledger_merge_t += delta * speed
	# 账本合并窗口 0.6 秒：同一来源的连续小额变动合成一条，否则砍一棵树会写 6 条
	if _ledger_merge_t >= 0.6:
		_ledger_merge_t = 0.0
		_flush_ledger_merge()
	if _rot_t >= 1.0:
		_rot_t = 0.0
		_rot_resources()
	if _min_accum < 1.0:
		return
	var whole := int(_min_accum)
	_min_accum -= float(whole)
	minute += whole
	while minute >= 60:
		minute -= 60
		hour += 1
		if hour >= 24:
			hour = 0
			day += 1
			log_event("第 %d 天开始了" % day, "day")
			_on_new_day()
	time_changed.emit()


## 每天结算：先收维护费，再给利息。
##
## **顺序很重要**：维护费先扣，利息按扣完剩下的算 —— 否则大额存款的利息
## 会正好抵消维护费，让「规模扩张有代价」这条设计失效。
func _on_new_day() -> void:
	charge_upkeep()

	var g := int(res.get("gold", 0))
	if g >= 100:
		var interest := int(g * 0.01)
		if interest > 0:
			res_add("gold", interest, "利息", "营地金库")

	# 天气：用「天数」做种子，保证同一局同一天读档/重开后天气一致
	# （不用全局 rng，否则读档会和之前不同，玩家会觉得莫名其妙）。
	var rng := RandomNumberGenerator.new()
	rng.seed = day * 7717 + 13
	var before := weather
	roll_weather(rng)
	if weather != before:
		log_event("天气转为%s" % weather, "day")


## 仓储超限腐坏：每分钟检查，超出部分按 2%/秒 扣。只扣「食物」类，材料不腐坏。
func _rot_resources() -> void:
	if store_cap <= 0:
		return
	var total := 0
	for k in res.keys():
		if GameData.res_cat(String(k)) == "food":
			total += int(res[k])
	if total <= store_cap:
		return
	var over := total - store_cap
	var lose := maxi(1, int(over * 0.02))
	# 从数量最多的食物开始扣
	var best := ""
	var best_n := 0
	for k in res.keys():
		if GameData.res_cat(String(k)) != "food":
			continue
		if int(res[k]) > best_n:
			best_n = int(res[k])
			best = String(k)
	if best == "" or best_n <= 0:
		return
	res_add(best, -mini(lose, best_n), "腐坏", "仓储超限")


func time_string() -> String:
	return "第 %d 天 %02d:%02d" % [day, hour, minute]


func speed_string() -> String:
	if paused:
		return "暂停"
	if speed <= 1.0:
		return "1x"
	if speed <= 2.0:
		return "2x"
	return "3x"


# ---------------------------------------------------------------- 资源

## 加/减资源。**所有资源变动都必须走这里**，否则账本就断了。
##
## amount 可以是负数；结果夹到 >= 0。
## reason 写进账本（「砍树」「烹饪」「建造消耗」…），src 是谁干的（伙伴名/系统）。
func res_add(id: String, amount: int, reason: String = "", src: String = "") -> void:
	if amount == 0:
		return
	var before := int(res.get(id, 0))
	var after := maxi(0, before + amount)
	var real := after - before
	if real == 0:
		return
	res[id] = after
	_push_ledger(id, real, before, after, reason, src)
	res_changed.emit()


## 直接记账（不合并）。内部用。
func _push_ledger(id: String, delta: int, before: int, after: int,
		reason: String, src: String) -> void:
	ledger.append({
		"res": id, "delta": delta, "before": before, "after": after,
		"reason": reason, "src": src,
		"day": day, "hour": hour, "minute": minute,
	})
	while ledger.size() > LEDGER_MAX:
		ledger.pop_front()
	ledger_changed.emit()


## 合并窗口：把 0.6 秒内同 (res, reason, src) 的变动累加，再写一条账本。
## 为什么需要：一次采集可能连续加 6 次（每次 1 个），不合并账本就全是碎片。
func _flush_ledger_merge() -> void:
	if _ledger_merge.is_empty():
		return
	var items := _ledger_merge.duplicate()
	_ledger_merge.clear()
	for k in items.keys():
		var e: Dictionary = items[k]
		var id := String(e["res"])
		# 用「记账时刻」的余额作为 after，before 反推，保证账本自洽
		var after := int(res.get(id, 0))
		var delta := int(e["delta"])
		_push_ledger(id, delta, after - delta, after,
			String(e["reason"]), String(e["src"]))


func res_can_afford(cost: Dictionary) -> bool:
	for k in cost.keys():
		if int(res.get(k, 0)) < int(cost[k]):
			return false
	return true


func res_pay(cost: Dictionary, reason: String = "建造消耗", src: String = "") -> bool:
	if not res_can_afford(cost):
		return false
	for k in cost.keys():
		res_add(String(k), -int(cost[k]), reason, src)
	return true


## 缺什么（给 UI 提示用）。返回 {res_id: 缺多少}
func res_missing(cost: Dictionary) -> Dictionary:
	var out := {}
	for k in cost.keys():
		var need := int(cost[k])
		var have := int(res.get(k, 0))
		if have < need:
			out[String(k)] = need - have
	return out


## 查询账本：按资源过滤（"" = 全部），返回最近 n 条（新的在前）
func ledger_of(res_id: String = "", n: int = LEDGER_MAX) -> Array:
	var out: Array = []
	for i in range(ledger.size() - 1, -1, -1):
		var e: Dictionary = ledger[i]
		if res_id != "" and String(e.get("res", "")) != res_id:
			continue
		out.append(e)
		if out.size() >= n:
			break
	return out


## 某种资源的「累计收入 / 累计支出」（给 UI 显示净流入）
func ledger_totals(res_id: String) -> Dictionary:
	var inc := 0
	var exp := 0
	for e in ledger:
		if String(e.get("res", "")) != res_id:
			continue
		var d := int(e.get("delta", 0))
		if d > 0:
			inc += d
		else:
			exp += -d
	return {"in": inc, "out": exp}


func log_event(text: String, kind: String = "info") -> void:
	logs.append({"text": text, "kind": kind, "day": day, "hour": hour, "minute": minute})
	if logs.size() > 200:
		logs.pop_front()
	log_added.emit(text, kind)


## 标记「有伙伴睡过床」—— 新手引导用。放在 Game 里是因为它是跨系统的观测点：
## Partner 不该知道「引导」这个概念，它只汇报「我睡了」。
func note_slept() -> void:
	stat_slept = true


## 花金币。金币是通用货币，所有「买」都走这里，方便以后接物价/税率。
func spend_gold(amount: int, reason: String = "", src: String = "") -> bool:
	if int(res.get("gold", 0)) < amount:
		return false
	res_add("gold", -amount, reason, src)
	return true


## 赚金币
func earn_gold(amount: int, reason: String = "", src: String = "") -> void:
	if amount <= 0:
		return
	res_add("gold", amount, reason, src)


# ---------------------------------------------------------------- 存档

const _SAVE_KEYS := [
	"res", "day", "hour", "minute", "stat_harvested", "stat_built", "logs", "save_id",
	"ledger", "stat_cooked", "stat_hatched", "store_cap", "stat_slept",
	"work_area", "has_work_area",
	"debt", "caravan_no", "upkeep_day", "caravan_spent", "caravan_bought",
	"arena_today", "arena_day", "gym_cleared", "gym_debt", "shop_bought",
]


## 序列化成可 JSON 的字典。
## logs 只留最后 60 条、ledger 留最后 80 条 —— 存档体积不该被历史撑爆。
func to_dict() -> Dictionary:
	var tail: Array = []
	var start := maxi(0, logs.size() - 60)
	for i in range(start, logs.size()):
		tail.append(logs[i])
	var ltail: Array = []
	var lstart := maxi(0, ledger.size() - 80)
	for i in range(lstart, ledger.size()):
		ltail.append(ledger[i])
	return {
		"res": res.duplicate(),
		"day": day,
		"hour": hour,
		"minute": minute,
		"stat_harvested": stat_harvested,
		"stat_built": stat_built,
		"stat_cooked": stat_cooked,
		"stat_hatched": stat_hatched,
		"store_cap": store_cap,
		"stat_slept": stat_slept,
		"logs": tail,
		"ledger": ltail,
		"save_id": save_id,
		"work_area": {"x": work_area.position.x, "y": work_area.position.y,
			"w": work_area.size.x, "h": work_area.size.y},
		"has_work_area": has_work_area,
		# 天气要存（每天随机滚，推不出来）；季节不存，从 day 推。
		"weather": weather,
		"time_text": time_string(),
		"speed": speed,
		"paused": paused,
		"debt": debt,
		"caravan_no": caravan_no,
		"upkeep_day": upkeep_day,
		"caravan_spent": caravan_spent,
		"caravan_bought": caravan_bought,
		"arena_today": arena_today,
		"arena_day": arena_day,
		"gym_cleared": gym_cleared.duplicate(),
		"gym_debt": gym_debt,
		"shop_bought": shop_bought,
		"version": SAVE_VERSION,
		"_unknown": _unknown,
	}


## 从字典恢复。**任何字段缺失都不能报错**，用默认值顶上。
func from_dict(d: Dictionary) -> void:
	if d.is_empty():
		return
	res = _dict_of_int(d.get("res", res), START_RES)
	day = maxi(1, int(d.get("day", 1)))
	hour = clampi(int(d.get("hour", 8)), 0, 23)
	minute = clampi(int(d.get("minute", 0)), 0, 59)
	_min_accum = 0.0
	stat_harvested = int(d.get("stat_harvested", 0))
	stat_built = int(d.get("stat_built", 0))
	stat_cooked = int(d.get("stat_cooked", 0))
	stat_hatched = int(d.get("stat_hatched", 0))
	store_cap = int(d.get("store_cap", 0))
	stat_slept = bool(d.get("stat_slept", false))
	save_id = String(d.get("save_id", ""))

	# 金币经济：老存档没这三个字段 → 全部从「干净状态」开始。
	# upkeep_day 默认 0 会让读档当天就收一次维护费 —— 这是对的：
	# 玩家读档时正好该付今天这笔，不然读档就能白嫖一天。
	debt = maxi(0, int(d.get("debt", 0)))
	caravan_no = maxi(0, int(d.get("caravan_no", 0)))
	upkeep_day = int(d.get("upkeep_day", 0))
	caravan_spent = maxi(0, int(d.get("caravan_spent", 0)))
	caravan_bought = maxi(0, int(d.get("caravan_bought", 0)))

	# 战斗 / 道馆：老存档没有 → 从「今天还没打、一座没通」开始。
	arena_today = maxi(0, int(d.get("arena_today", 0)))
	arena_day = int(d.get("arena_day", 0))
	gym_cleared = []
	var raw_gym = d.get("gym_cleared", [])
	if raw_gym is Array:
		for el in raw_gym:
			var s := String(el)
			# 只认 Species.ELEMENTS 里的属性 —— 存档被改坏时不能让 UI 拿到野值
			if s != "" and Species.ELEMENTS.has(s) and not gym_cleared.has(s):
				gym_cleared.append(s)
	gym_debt = maxi(0, int(d.get("gym_debt", 0)))
	shop_bought = maxi(0, int(d.get("shop_bought", 0)))

	# 工作区：老存档没有这两个字段 → 默认「没有工作区」，不影响兼容
	has_work_area = bool(d.get("has_work_area", false))
	var wa = d.get("work_area", {})
	work_area = Rect2i()
	if wa is Dictionary:
		work_area = Rect2i(int(wa.get("x", 0)), int(wa.get("y", 0)),
			int(wa.get("w", 0)), int(wa.get("h", 0)))
	if work_area.size.x <= 0 or work_area.size.y <= 0:
		has_work_area = false

	# 天气：老存档没这个字段 → 按当天重新滚一个，保证读进来不是空字符串。
	weather = String(d.get("weather", ""))
	if weather == "":
		var wrng := RandomNumberGenerator.new()
		wrng.seed = day * 7717 + 13
		roll_weather(wrng)
	# 存档里的天气名可能来自更早的版本（表里没有），兜底成「晴」
	if not WEATHER_TABLE.get(season_name(), {}).has(weather):
		weather = "晴"

	speed = float(d.get("speed", 1.0))
	paused = bool(d.get("paused", false))

	logs.clear()
	var raw_logs = d.get("logs", [])
	if raw_logs is Array:
		for e in raw_logs:
			if e is Dictionary:
				logs.append(e)

	ledger.clear()
	var raw_ledger = d.get("ledger", [])
	if raw_ledger is Array:
		for e in raw_ledger:
			if e is Dictionary:
				ledger.append(e)
	while ledger.size() > LEDGER_MAX:
		ledger.pop_front()
	_ledger_merge.clear()

	# 存档里我们不认识的字段原样留着，下次保存再写回去。
	var unk = d.get("_unknown", {})
	_unknown = unk.duplicate(true) if unk is Dictionary else {}
	res_changed.emit()
	time_changed.emit()
	ledger_changed.emit()


## 资源字典兜底：只认已知资源的整数值，未知资源也保留（以后加资源不用改这里）
func _dict_of_int(raw, fallback: Dictionary) -> Dictionary:
	if not (raw is Dictionary):
		return fallback.duplicate()
	var out := {}
	for k in raw.keys():
		out[String(k)] = int(raw[k])
	for k in fallback.keys():
		if not out.has(k):
			out[k] = int(fallback[k])
	return out
