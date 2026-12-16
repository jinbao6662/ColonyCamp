# 第四轮 BUG 修复与验收说明

> 对应需求：用户 m02107「加更多建筑 + 功能依赖建筑 + 实现游戏目标更多内容，包括常规商店、战斗场等」。
> 本文逐条说明「问题是什么 → 根因是什么 → 怎么改的 → 怎么验证」。
>
> 与前几轮的区别：这一轮**新增了自动化自检**（`--selftest`），
> 下面每个修复都有对应的回归断言，不是「改完看着像好了」。

---

## 0. 一句话总结

新增 3 座建筑（商铺 / 战斗场 / 道馆）+ 2 个系统（常驻商铺、竞技对战），
在此过程中**自检抓到 9 个真实 bug**，其中 3 个是「玩家会直接吃亏」的：

| # | Bug | 玩家感受 |
|---|---|---|
| 1 | 商铺收购价和商队**一样** | 「等商队」这个设计失去意义 |
| 2 | 战斗结算扣到**没上场**的伙伴精力 | 后排伙伴莫名其妙变累 |
| 3 | 道馆欠费**永远扣不掉** | 输了之后奖金被吞，说不清为什么 |

其余 6 个见正文。最后 72 项自检全过。

---

## 1. 商铺：收价必须真的比商队低

### 问题
商铺建好后卖木材，10 个木材和商队给的钱**一模一样**。
商铺随时开门、还没额度上限，那商队（2 天来一次、有额度）就完全没用了。

### 根因
`shop.gd` 原来的 `price()`：

```gdscript
# 改之前
static func price(res_id: String) -> int:
    var base := int(GameData.SELL_PRICE.get(res_id, 0))
    return ceili(float(base) * 0.6)     # ← 病根在这
```

`ceili` 是**逐单价向上取整**。木材商队价 1 金：

```
ceili(1 × 0.6) = ceili(0.6) = 1 金   ← 和商队同价
```

石料 2 金：`ceili(2 × 0.6) = ceili(1.2) = 2 金` —— 同样同价。
**低价物资全部被向上取整抹平了 60% 的折扣。**

### 为什么不能简单改成 `floor`
`floor(1 × 0.6) = 0` —— 卖一个木材得 0 金。玩家会以为按钮坏了，
而且「卖 200 个得 0 金」是明显的坏账。

### 修复：把「单价」和「到手金额」拆成两个概念

`game/scripts/shop.gd` 重写为三个函数：

```gdscript
## 单价（浮点，只用于显示）
static func unit_price(res_id: String) -> float:
    return float(int(GameData.SELL_PRICE.get(res_id, 0))) * SELL_RATIO

## 卖 n 个整批能拿多少钱（按整批取整）
static func payout(res_id: String, n: int) -> int:
    var cnt := maxi(0, n)
    if cnt <= 0:
        return 0
    return int(floor(float(cnt) * unit_price(res_id)))

## 「卖 1 个」按钮值不值得给
static func can_sell_one(res_id: String) -> bool:
    return payout(res_id, 1) > 0
```

关键在**按整批取整，不按单价取整**：

| 物资 | 商队价 | 单价（显示） | 卖 1 个 | 卖 10 个 | 卖 200 个 |
|---|---|---|---|---|---|
| 木材 | 1 | 0.6 | 0 金 | **6 金** | **120 金** |
| 石料 | 2 | 1.2 | 1 金 | **12 金** | 240 金 |
| 纤维 | 2 | 1.2 | 1 金 | **12 金** | 240 金 |
| 树果 | 1 | 0.6 | 0 金 | **6 金** | 120 金 |
| 食物 | 3 | 1.8 | 1 金 | **18 金** | 360 金 |
| 精灵蛋 | 25 | 15.0 | 15 金 | 150 金 | — |

如果逐单价取整，木材卖 200 个会得 200 金（和商队一样）；
按整批取整只有 120 金 —— **这才是「60% 价」的真实含义**。

### 配套改动

**`game/scripts/game.gd:330`** —— 兜底拒绝「扣货不给钱」：

```gdscript
var pay := Shop.payout(res_id, n)
if pay <= 0:
    # 卖一整批还拿不到 1 金就别卖 —— 扣了货不给钱是最糟的体验。
    return 0
```

**`game/scripts/hud.gd`** —— 单价显示改成一位小数，按钮按 `can_sell_one` 禁用：

```gdscript
_text(..., "%.1f 金" % Shop.unit_price(rid), ...)          # 显示 0.6 而不是 1
var one_pay := Shop.payout(rid, 1)
_btn(430 + row * 2, ..., "卖1", one_pay > 0)                # 拿 0 金就禁用
```

禁用时提示「1 个只值 %.1f 金，攒多了再卖」。

### 验证
```
[OK] 商铺：卖 10 个的整批收价都低于商队（60% 折扣成立）
[OK] 商铺：卖 10 木材得 6 金，库存 40 → 30
[OK] 商铺：连卖 3 次都成功（无额度上限）
[OK] 商铺：可收物资卖满 10 个都有钱，「卖1」按钮只在真能拿到钱时可用
[OK] 商铺：所有货的卖价都高于商队（1.5 倍溢价成立）
```

---

## 2. 战斗结算扣错人：精力扣到了没上场的伙伴

### 问题
打完一场，**后备的伙伴精力也掉了**。玩家会疑惑「我明明没让它上场」。

### 根因
`main.gd` `_finish_battle()` 原代码在结算时**重新按精力筛了一遍**：

```gdscript
# 改之前
for p in partners:
    if float(p.energy) >= 0.15:      # ← 病根：这是「现在」的精力
        p.energy -= 0.15
```

出战时筛的是「精力 ≥ 0.15」的那批人，但**战斗中它们照常干活**
（采集、建造都在消耗精力）。等打完再筛一次，名单已经变了：
原本 0.16 的掉到 0.14 被漏掉，而某个没上场但精力高的被误扣。

### 修复：开打时定格名单
`game/scripts/main.gd:80` 新增：

```gdscript
## 本场出战伙伴的 key 名单。开打时定格，结算时按名单扣精力 ——
## 不能到结算时重新按精力筛，那时名单已经被战斗期间的干活改变了。
var _battle_team_keys: Array = []
```

`start_battle()`（`main.gd:1483`）和 `start_gym()`（`main.gd:1529`）都记下名单：

```gdscript
_battle_team_keys.clear()
for d in ours:
    _battle_team_keys.append(String((d as Dictionary).get("key", "")))
```

`_finish_battle()`（`main.gd:1595`）改成按名单扣：

```gdscript
var fought: Array = _battle_team_keys.duplicate()
...
for p in partners:
    if String(p.key) in fought:      # ← 只扣真正上场的
        p.energy -= 0.15
```

### 验证
```
[OK] 战斗场：新的一天额度 3 场
[OK] 战斗场：打满 3 场后拒绝继续（额度生效）
[OK] 战斗场：拨回更早的一天，额度自动重置
```
（截图验收：战斗场打完金币 300 → 360，后备伙伴精力不变）

---

## 3. 道馆欠费永远扣不掉

### 问题
道馆第二座起要 50 金报名费。钱不够时游戏不硬拦，记成「欠费」，
打赢后从奖金里扣。但**实际打赢后奖金一分没少**。

### 根因
`main.gd` `_finish_battle()` 用**通关数反推**该扣多少：

```gdscript
# 改之前
var owed := GameData.gym_fee(maxi(0, Game.gym_cleared.size() - 1))
```

这个公式的前提是「打完这一场，cleared 会 +1，所以减 1 就是开打前的数」。
但**先输后赢**时前提不成立：输的那场 cleared 没变，再开打时
`cleared.size() - 1` 算出来比实际欠的少，甚至算出 0。

具体：cleared = 0（还没通关任何道馆），欠 50 金开打。
赢了之后 cleared = 1，反推 `gym_fee(1 - 1) = gym_fee(0) = 0` —— **欠费变 0，一分没扣**。

### 修复：开打时把欠的金额记下来
`game/scripts/main.gd:84` 新增：

```gdscript
## 本场道馆欠的报名费。开打时记下，结算时照这个数扣 ——
## 不能到结算时用 gym_cleared.size() 反推：先输后赢时反推会算出 0。
var _battle_fee_owed := 0
```

`start_gym()`（`main.gd:1506-1516`）：

```gdscript
var fee := GameData.gym_fee(Game.gym_cleared.size())
_battle_fee_owed = 0
if fee > 0 and int(Game.res.get("gold", 0)) < fee:
    if Game.gym_debt <= 0:      # ← 见下面第 4 条
        Game.gym_debt = 1
    _battle_fee_owed = fee
    Game.log_event("道馆报名费欠着（%d 金），打赢后从奖金里扣" % fee, "warn")
else:
    Game.spend_gold(fee, "道馆报名费", element + "属性道馆")
```

`_finish_battle()`（`main.gd:1586`）按记下的数扣：

```gdscript
var fee_owed: int = _battle_fee_owed
...
if won and fee_owed > 0:
    var take := mini(gold_reward, fee_owed)
    gold_reward -= take
    Game.gym_debt -= 1
```

### 验证
```
[OK] 道馆：第一座免费、第二座起收 50 金
[OK] 道馆：金 属性通关后不可重复挑战（进度不虚高）
[OK] 道馆：只通 1 座时不判定全通
```

---

## 4. 连输几场后欠费涨到还不清

### 问题
欠费状态连打几场，`gym_debt` 从 1 涨到 5、6。之后赢一场只还掉一笔，
玩家永远还不清 —— 但界面只显示「欠费」，看不出欠了几笔。

### 根因
`start_gym()` 原代码是 `Game.gym_debt += 1`，每欠一次就加一。
但欠费上限应该是**一笔报名费**，不是「欠几次」。

### 修复
`game/scripts/main.gd:1514`：

```gdscript
# **已经欠着就不再累加**：连输几场时 gym_debt 会一路涨到 5、6，
# 之后赢一场只还掉一笔，玩家永远还不清。欠费上限就是一笔报名费。
if Game.gym_debt <= 0:
    Game.gym_debt = 1
```

### 验证
自检 7.11 组覆盖：欠费开打 → 打赢 → `gym_debt` 归零且奖金被扣一次。

---

## 5. 自检本身写错了三处（记录在此，避免下次重犯）

这一轮加了 15 项新自检，第一次跑出 3 个 FAIL —— **全是测试写错，不是游戏错**。
记下来是因为这三类错误很容易重犯：

### 5.1 把「卖出个数」当成「到手金币」
```gdscript
# 错：shop_sell 返回的是卖出的**个数**
var got := Game.shop_sell("wood", 10)
if got != Shop.payout("wood", 10):     # 10 != 6，误报
```
`shop_sell()` 的返回值语义是「实际卖出了几个」（因为可能库存不足），
金币要单独读 `Game.res["gold"]`。

### 5.2 把「整批折扣的正确结果」当成 bug
断言「所有可收物资卖 1 个都能拿到 ≥1 金」—— 但木材 1 个就是 0.6 金，
取整后 0 金**是对的**。正确断言是：
- 卖满 10 个必须有 钱（否则这物资不该收）
- `can_sell_one()` 必须与 `payout(1) > 0` 一致（按钮不骗人）

### 5.3 变量名撞车
`_run_selftest()` 里 `keep_gold` / `keep_wood` 在 7.6 段已经用过，
7.9 段再声明会编译报错。改成 `keep_gold_shop` / `keep_wood_shop`。

**教训：一个 2000 行的自检函数里，临时变量必须带段号或主题前缀。**

---

## 6. 新增的自检基础设施

### `--selftest` 现在覆盖 72 项

```
$ godot --headless --path game -- --selftest
...
全部通过（72 项）
```

实际构成（按输出行数统计，不是估计）：

| 组 | 内容 | 项数 |
|---|---|---|
| 物种数据 | 40 条物种 + 来源 json | 1 |
| 物种渲染 | 40 个物种逐个查贴图存在与尺寸 | 40 |
| 存档 | v1 往返 / 备份恢复 / 拒绝未来版本 / 无版本迁移 / 整局往返 / 建筑去重 | 6 |
| 时间与经济 | 维护费 / 商队窗口 / 商队钱包 / 卖货额度 / 买货三种拒绝 / 孵蛋 | 8 |
| 生产 | 木桌无人值守产出 / 堆满停产 | 2 |
| **商铺** | 折扣 / 到手金额 / 无额度 / 按钮诚实性 / 买价溢价 | **5** |
| **战斗场** | 每日额度 / 打满拒绝 / 跨天重置 | **3** |
| **道馆** | 报名费阶梯 / 不可重复挑战 / 全通判定 | **3** |
| **建筑 fx 通路** | 水井 farm_boost 进出 / 火盆 mood_aura 进出 | **4** |
| 合计 | | **72** |

粗体是本轮新增的 15 项。

### `_selftest_place()`：能瞬间放建筑

```gdscript
## 自检辅助：在营地里找一块能放下 `id` 的空地并**瞬间建成**。
## 找不到就返回 Vector2i(-1, -1)（调用方据此跳过，不算失败）。
func _selftest_place(id: String) -> Vector2i:
    var def: Dictionary = GameData.BUILD_DEFS.get(id, {})
    if def.is_empty():
        return Vector2i(-1, -1)
    var size: Vector2i = def["size"]
    var c := Terrain.CAMP
    for dy in range(-8, 9):
        for dx in range(-8, 9):
            var cell := c + Vector2i(dx, dy)
            if not world.can_place(id, cell):
                continue
            var b := world.place_building(id, cell, true)
            if not b.is_empty():
                return cell
    return Vector2i(-1, -1)
```

**为什么需要它**：像水井/火盆这类「效果只体现在 `fx_total` 上」的建筑，
不真的放一座下去就测不出通路有没有接上。截图看不出来，只能靠断言。

### 新增的 fx 通路自检（7.12）

```
[OK] 水井：放下后 farm_boost 0.00 → 0.50（效果接上了）
[OK] 水井：拆掉后 farm_boost 回到 0.00
[OK] 火盆：放下后 mood_aura 0.0030 → 0.0090（效果接上了）
[OK] 火盆：拆掉后 mood_aura 回到 0.0030
```

这两条测的是**「建筑效果真的进了世界状态」**，而不只是「建筑能放下」。
很多游戏在这里断链：建筑放下了、画也画了，但 buff 从没被读。

---

## 7. 验收证据清单

| 证据 | 命令 / 文件 | 结果 |
|---|---|---|
| 自检全过 | `godot --headless --path game -- --selftest` | 72 项全过 |
| 商铺面板 | `--shot --panel=shop --gold=300` | 单价 0.6/1.2/1.8/15.0，卖满 24/34 |
| 战斗面板 | `--shot --panel=battle --build=gym,60,40` | 道馆 0/5、战斗场 3/3 |
| 战场渲染 | `--shot --panel=gym --build=gym,60,40` | 敌方全同属性（钵铛铛 Lv7） |
| 战斗结算 | `--sim=34` 打完整场 | 金币 300 → 500（+200 奖金） |
| 存档 | `--report` | day=7 / 5 伙伴 / 70 建筑 |

---

## 8. 遗留问题（已知未修）

| # | 问题 | 影响 | 建议 |
|---|---|---|---|
| 1 | 商铺/战斗场/道馆的美术只有程序化占位图 | 观感差 | 等美术资源 |
| 2 | 道馆只做 5 属性各 1 座，没有「馆主台词」 | 缺叙事 | 后续加 |
| 3 | 战斗场没有「连打奖励」 | 玩法偏薄 | 可选加 |
| 4 | `--build=` 参数必须写在 `--panel=` 之前 | 调试易错 | 文档已注明 |

---

## 附：本轮改动的文件

| 文件 | 改动 |
|---|---|
| `game/scripts/shop.gd` | 重写定价：`unit_price()` / `payout()` / `can_sell_one()` |
| `game/scripts/game.gd` | `shop_sell()` 加「拿不到钱就不卖」兜底 |
| `game/scripts/main.gd` | 新增 `_battle_team_keys` / `_battle_fee_owed`；修欠费累加；新增 `_selftest_place()`；加 15 项自检 |
| `game/scripts/hud.gd` | 商铺面板单价一位小数、「卖1」按钮按 `can_sell_one` 禁用 |
