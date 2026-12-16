class_name Shop
extends RefCounted

## 常驻商铺：金币的**第二个出口**，也是「不想等商队」的解法。
##
## 为什么要有它（和商队的定位差异）：
##
##   商队是**事件**：2 天来一次、停 1 天、有收购额度。它的作用是让「卖」
##   变成有窗口的决策 —— 该卖什么、什么时候卖。但这也意味着：
##   **玩家想卖东西时，商队往往不在**。前期砍了两百木材却换不成钱，
##   只能干等 48 分钟，这种体验很差。
##
##   商铺是**常设**：随时开门，但价钱差。于是两条路各有一个明确的取舍：
##     · 急着用钱 → 去商铺（60% 价，随时）
##     · 不急 → 等商队（100% 价，但要等）
##   这个取舍是**玩家自己算的**，不是数值硬塞的，所以两种选择都成立。
##
## 三条硬约束（和 caravan.gd 的三条并列，改一条要重算另外两条）：
##   1. **绝不高于商队价**：`sell_price = ceil(商队价 × 0.6)`。
##      如果商铺给的和商队一样，商队就彻底失去意义了。
##   2. **不卖营地能产的东西**：只卖食物和蛋。卖木材的话，
##      「卖木材 → 买木材」立刻成套利（商铺 60% 收、150% 卖，反着做亏，但
##      玩家会试着找别的组合，不如直接堵死）。
##   3. **买价 = 商队价 × 1.5**：贵的部分就是「随时」的溢价。
##
## 和 caravan.gd 一样是**纯函数 + 无状态**：状态全在 Game / Main 里。

# ---------------------------------------------------------------- 卖

## 商铺收购价相对商队的比例。
const SELL_RATIO := 0.6

## 商铺买东西的溢价。
const BUY_MARKUP := 1.5


## 这个物资商铺收不收。
## 和商队**同一份清单**（`GameData.SELL_PRICE`）—— 商铺不该比商队多收东西。
static func accepts(res_id: String) -> bool:
	return int(GameData.SELL_PRICE.get(res_id, 0)) > 0


## 单价（浮点，**只用于显示**）。真实到手金额走 `payout()`。
##
## 为什么单价是浮点：木头的商队价是 1 金，60% 就是 0.6 金。
## 如果在这里取整成整数，只有两条路可走，而且都是错的：
##   · 向上取整 → 1 金，**和商队同价**，商铺随时开门又没额度，商队就废了；
##   · 向下取整 → 0 金，玩家会以为按钮坏了。
## 所以「单价」只是个展示用的比率，真正的钱按整批算（见 `payout`）。
static func unit_price(res_id: String) -> float:
	return float(int(GameData.SELL_PRICE.get(res_id, 0))) * SELL_RATIO


## 卖 n 个**整批**能拿多少钱。
##
## **按整批取整，不按单价取整** —— 这是整个商铺定价的关键。
## 逐单价取整会让低价物资在「1 个」和「满仓」之间出现套利：
## 木材 1 金/个卖 200 个，逐单价向上取整就是 200 金（和商队一样），
## 而整批取整只有 `floor(200 × 0.6) = 120` 金 —— 这才是「60% 价」的真实含义。
##
## 最低 0 金（1 个木材确实只值 0.6 金，四舍五入不到 1）。
## 界面上这种「卖 1 个拿 0 金」的按钮会被禁用，玩家自然只会用「卖满」。
static func payout(res_id: String, n: int) -> int:
	var cnt := maxi(0, n)
	if cnt <= 0:
		return 0
	return int(floor(float(cnt) * unit_price(res_id)))


## 按手上的数量，最多能卖几个（商铺**没有钱包上限** —— 这是它和商队的核心差别）。
static func max_sellable(res_id: String, have: int) -> int:
	if not accepts(res_id):
		return 0
	return maxi(0, have)


## 「卖 1 个」这个按钮值不值得给（能拿到 0 金就不该点）。
static func can_sell_one(res_id: String) -> bool:
	return payout(res_id, 1) > 0


# ---------------------------------------------------------------- 买
#
# 货架**复用 Caravan.SHELF 的数据结构**，但价格 ×1.5。
# 为什么不另建一张表：两张表会漂移（改了商队忘了改商铺），
# 而「商铺就是贵一点的商队」这个关系本身就是设计，用乘法表达最准确。

## 商铺卖不卖这个商品。
static func has_good(good_id: String) -> bool:
	return Caravan.has_good(good_id)


## 商铺的售价。
static func good_price(good_id: String) -> int:
	var base := Caravan.good_price(good_id)
	if base <= 0:
		return 0
	return ceili(float(base) * BUY_MARKUP)


## 现在买得起几个。
static func max_buyable(good_id: String, gold: int) -> int:
	var p := good_price(good_id)
	if p <= 0 or gold <= 0:
		return 0
	return gold / p


## 掷一颗商铺卖的蛋。**直接复用商队的掷蛋逻辑** —— 商铺和商队卖的
## 是同一种蛋，只是价钱不同。分成两套会让「蛋的基因从哪来」变得不可解释。
static func roll_good_egg(good_id: String, rng: RandomNumberGenerator) -> Dictionary:
	return Caravan.roll_good_egg(good_id, rng)


# ---------------------------------------------------------------- 文案

## 商铺面板顶部的一句话。
static func pitch() -> String:
	return "随时开门。收价是商队的 %d%%，卖价贵 %d%% —— 买的是「不用等」。" % [
		int(SELL_RATIO * 100.0), int((BUY_MARKUP - 1.0) * 100.0)]


## 一句话解释「为什么该等商队」。
static func wait_tip() -> String:
	return "不急的话等商队：同样的货它能多给 %d%%。" % int((1.0 / SELL_RATIO - 1.0) * 100.0)
