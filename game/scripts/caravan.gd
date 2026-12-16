class_name Caravan
extends RefCounted

## 商队：金币经济的**唯一收入来源**。
##
## 设计见 docs/07-金币经济设计提案.md。为什么要有商队，而不是「卖东西直接给钱」：
##
##   如果任何物资随时能换金币，那金币就退化成「第二种木材」——
##   玩家会把所有东西都卖掉，再也不会为「留多少过冬」做取舍。
##   商队把「卖」变成**有窗口、有额度**的事件，才有决策：
##     · 窗口：2 天来一次、停 1 天 —— 错过就要等 48 分钟
##     · 额度：每次只带固定预算（钱包），卖超了不收
##   这两条一加起来，「该卖什么、什么时候卖」才成为问题。
##
## **三条硬约束**（改任何一条都要重算另外两条，见提案 §5）：
##   1. 收入封顶：每次最多付 CARAVAN_WALLET_MAX 金
##   2. 支出随规模：维护费 = 伙伴数×4 + 建筑数×0.15
##   3. 平衡点 ≈ 14 只伙伴 —— 超过就亏
##
## 这个类是**纯函数 + 无状态**的：所有状态（caravan_no / 已卖额度）都存在 Game 里，
## 因为 Game 已经在管存档，多一个单例只会多一处「谁先初始化」的坑。

# ---------------------------------------------------------------- 时间窗口

## 距离「第一次商队到达」过了多少游戏小时。
## 基准：第 2 天 08:00 = 第 1 次商队。开局是第 1 天 08:20，
## 所以第一次要等 23 小时 40 分游戏时间 ≈ 23.7 实时分钟 —— 够玩家砍一轮木头。
static func _hours_since_first(day: int, hour: int) -> int:
	return (day - 2) * 24 + (hour - GameData.CARAVAN_ARRIVE_HOUR)


## 现在有没有商队在营地。读档后不用存「商队在不在」—— 全部从 day/hour 推出来，
## 这样存档里少一个可能不一致的字段，读档和继续玩看到的一定一样。
static func is_active(day: int, hour: int) -> bool:
	var t := _hours_since_first(day, hour)
	if t < 0:
		return false
	var cycle := GameData.CARAVAN_CYCLE_DAYS * 24
	var stay := GameData.CARAVAN_STAY_DAYS * 24
	return (t % cycle) < stay


## 现在是第几次商队（从 1 开始）。没来过返回 0。
static func number_at(day: int, hour: int) -> int:
	var t := _hours_since_first(day, hour)
	if t < 0:
		return 0
	return t / (GameData.CARAVAN_CYCLE_DAYS * 24) + 1


## 距离下一次商队到达还有多少游戏小时。已经在了返回 0。
static func hours_until_next(day: int, hour: int) -> int:
	var t := _hours_since_first(day, hour)
	var cycle := GameData.CARAVAN_CYCLE_DAYS * 24
	if t < 0:
		return -t
	var into := t % cycle
	var stay := GameData.CARAVAN_STAY_DAYS * 24
	if into < stay:
		return 0
	return cycle - into


## 这一次商队的钱包（金）。第 n 次 = min(120, 40 + 8×(n-1))。
static func wallet(day: int, hour: int) -> int:
	var n := number_at(day, hour)
	return 0 if n <= 0 else GameData.caravan_wallet(n)


# ---------------------------------------------------------------- 交易

## 这个物资现在能不能卖（在收购清单里）。
static func accepts(res_id: String) -> bool:
	return GameData.SELL_PRICE.has(res_id)


## 单价（金/个）。
static func price(res_id: String) -> int:
	return int(GameData.SELL_PRICE.get(res_id, 0))


## 按钱包剩余额度，最多能卖几个。
##
## **为什么按「个数」而不是「一次卖光」**：钱包是硬上限，
## 卖到一半没钱了要能继续卖别的（或退回去），所以每按一次都重新算额度。
static func max_sellable(res_id: String, have: int, gold_left: int) -> int:
	var p := price(res_id)
	if p <= 0 or have <= 0 or gold_left <= 0:
		return 0
	return mini(have, gold_left / p)


## 卖 n 个能拿多少钱（不会超过额度 —— 调用方应先 max_sellable 夹一次）。
static func payout(res_id: String, n: int) -> int:
	return price(res_id) * maxi(0, n)


# ---------------------------------------------------------------- 文案

## 商队卡片上的一句话，解释「为什么这次只收这些」。
static func pitch(n: int) -> String:
	if n <= 1:
		return "第一次来，只收木材 —— 先把营地立起来。"
	if n <= 3:
		return "开始收石料和纤维了。"
	if n <= 6:
		return "什么都收，但价钱就那样。"
	return "老主顾了，预算给得足。"


# ---------------------------------------------------------------- 货架（买）
#
# **为什么要有「买」**：只有卖，金币就是个只涨不花的数字 —— 玩家攒到几百金
# 也没有任何事可做，经济系统其实是半截的。货架给了金币一个**主动的出口**。
#
# **为什么只卖「营地造不出来的」**：如果货架卖木材，玩家就能
# 「卖木材 → 买木材」套利（SELL_PRICE 和货架价之间必有差价）。
# 蛋要靠繁殖 + 孵化，而繁殖要求**同星级 + 同属性**；
# 开局两只（5★金 / 2★木）根本配不上 —— 所以早期**只能**买蛋才有新伙伴。
# 这就保证了「蛋」不是套利品，而是真的必需品。

## 货架商品。价格是「一口价」，不随商队次数变 ——
## 涨价会让玩家觉得「越晚买越亏」，反而逼人早买，和「后期水槽」的定位相反。
## `stars` 是保底星级：`[lo, hi]` 区间随机（含两端）。
const SHELF := {
	"egg_common": {
		"name": "精灵蛋",
		"desc": "随机 1–2 星，属性随机。跳过繁殖直接得一只伙伴。",
		"price": 60,
		"stars": [1, 2],
	},
	"egg_rare": {
		"name": "稀有蛋",
		"desc": "3 星保底。后期目标，比普通蛋强一截。",
		"price": 180,
		"stars": [3, 3],
	},
}

## 货架商品 id 的稳定顺序（UI 和按钮分发都靠它，别用字典 keys 的顺序 ——
## 那是插入顺序，改一次定义就可能错位）。
const SHELF_ORDER := ["egg_common", "egg_rare"]


## 这个货架商品存不存在。
static func has_good(good_id: String) -> bool:
	return SHELF.has(good_id)


## 货架商品的价格。
static func good_price(good_id: String) -> int:
	return int(SHELF.get(good_id, {}).get("price", 0))


## 现在买得起几个（按金币数算）。
static func max_buyable(good_id: String, gold: int) -> int:
	var p := good_price(good_id)
	if p <= 0 or gold <= 0:
		return 0
	return gold / p


## 掷一颗货架蛋。返回的字典结构和 Breeding.roll_egg 完全一致，
## 所以能直接塞进 `_breeding_state["eggs"]`，孵化器不用区分来历。
##
## `from` 填商队标记而不是父母 —— `egg_desc` 会因此显示「由 商队 与 商队 所生」
## 这种蠢话，所以这里 `from` 留空，desc 那边走「来历不明」分支。
static func roll_good_egg(good_id: String, rng: RandomNumberGenerator) -> Dictionary:
	var g: Dictionary = SHELF.get(good_id, {})
	var lo := 1
	var hi := 2
	var sr: Array = g.get("stars", [1, 2])
	if sr.size() >= 2:
		lo = int(sr[0])
		hi = int(sr[1])
	var stars := rng.randi_range(lo, hi)
	# 属性从所有物种里随机挑一个「这个星级真的存在」的属性，避免买到
	# 3★ 木属性结果池是空的（物种表里未必每个星级都有全部属性）。
	var elements: Array = []
	for k in Species.keys():
		if int(Species.get_field(k, "stars", 1)) != stars:
			continue
		var el := String(Species.get_field(k, "element", ""))
		if el != "" and not elements.has(el):
			elements.append(el)
	if elements.is_empty():
		# 兜底：该星级一个物种都没有（数据缺失），退成 1 星
		stars = 1
		for k in Species.keys():
			var el2 := String(Species.get_field(k, "element", ""))
			if el2 != "" and not elements.has(el2):
				elements.append(el2)
	var element := "木"
	if not elements.is_empty():
		element = String(elements[rng.randi_range(0, elements.size() - 1)])
	return {
		"key": _pick_species(stars, element, rng),
		"stars": stars,
		"element": element,
		"from": [],
		"bad": false,
		"progress": 0.0,
	}


## 在「指定星级 + 属性」的物种里随机挑一个。挑不到返回 ""。
static func _pick_species(stars: int, element: String, rng: RandomNumberGenerator) -> String:
	var pool: Array = []
	for k in Species.keys():
		if int(Species.get_field(k, "stars", 1)) != stars:
			continue
		if String(Species.get_field(k, "element", "")) != element:
			continue
		pool.append(k)
	if pool.is_empty():
		return ""
	return String(pool[rng.randi_range(0, pool.size() - 1)])
