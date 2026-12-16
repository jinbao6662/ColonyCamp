# 第三轮 BUG 修复与优化说明

> 对应需求：用户 m01905 / m01934 / m01940 提出的 7 条问题。
> 本文逐条说明「问题是什么 → 根因是什么 → 怎么改的 → 怎么验证」。

---

## 1. 工作优先级缺做饭，且工作类型不全

### 问题
详情卡「优先级」面板只有「采集 / 建造 / 耕作」三列，没有做饭；
而且代码里能干的活和 UI 上列出来的活是两套硬编码，加一种工作要改三处。

### 根因
- `hud.gd` 的 `_draw_prio_panel()` 里写死 `var keys := ["harvest", "build", "farm"]`
- `hud.gd` 的 `_on_button()` 里又写死一遍 `var keys := ["harvest", "build", "farm"]`
- `partner.gd` 的 `_pick_job()` 里第三次写死 `for wid in ["harvest", "build", "farm"]`
- `data.gd` 的 `WORK_DEFS` 有 5 项（含 haul 搬运），但没人读它

三处硬编码不一致，导致「数据表里有搬运、UI 上没有、AI 也不干」这种割裂。

### 修复
把「有哪些工作」收敛成**唯一数据源** `GameData.WORK_DEFS` / `GameData.WORK_IDS`：

```gdscript
# game/scripts/data.gd
const WORK_DEFS := [
    {"id": "harvest", "name": "采集", "color": ..., "prio": 1, "desc": "..."},
    {"id": "build",   "name": "建造", "color": ..., "prio": 2, "desc": "..."},
    {"id": "farm",    "name": "耕作", "color": ..., "prio": 2, "desc": "..."},
    {"id": "cook",    "name": "做饭", "color": ..., "prio": 2, "desc": "..."},
    {"id": "rest",    "name": "休息", "color": ..., "prio": 0, "desc": "..."},
    {"id": "breed",   "name": "繁殖", "color": ..., "prio": 2, "desc": "..."},
]
const WORK_IDS := ["harvest", "build", "farm", "cook", "rest", "breed"]
```

新增三个静态取值函数：`work_name()` / `work_default_prio()` / `work_color()` / `work_desc()`。

三处调用点全部改成读数据表：
- `partner.gd` `_pick_job()`：`for wid in GameData.WORK_IDS`
- `hud.gd` `_draw_prio_panel()`：`var keys: Array = GameData.WORK_IDS`
- `hud.gd` `_on_button()`：`var keys: Array = GameData.WORK_IDS`

### 新增的三种工作实现
在 `partner.gd` `_find_job(wid)` 里加了三个分支：

| 工作 | 触发条件 | 行为 |
|---|---|---|
| 做饭 `cook` | 有已完工木桌 + 树果 ≥ 6 + 食物 < 8 + 不在冷却 | 走到木桌旁，6 树果 → 3 食物 |
| 休息 `rest` | 精力 < 55% + 有已完工木凳 | 走到木凳旁，按 `build_fx("chair", ...)` 回精力与心情 |
| 繁殖 `breed` | 精力 ≥ 50% + 有繁殖基地 + 存在同星级同属性伙伴 | 走到基地旁，登记 `breed_visitor` |

**为什么休息要加「精力 < 55%」这个门槛**：不加的话，休息优先级一旦开着，
伙伴精力 99% 也会去坐着，永远不干活。这是最容易踩的坑。

### 默认优先级
| 工作 | 默认 | 理由 |
|---|---|---|
| 采集 | 高(1) | 生存第一 |
| 建造 | 中(2) | 有规划才做 |
| 耕作 | 中(2) | 有田才做 |
| 做饭 | 中(2) | 有桌有果才做 |
| 休息 | 不做(0) | 自动睡觉已够，手动开才用 |
| 繁殖 | 中(2) | 有基地才做 |

### 验证
- `--panel=prio` 截图：6 列全部显示，每列带颜色和说明文字
- 自检 9 项全过

---

## 2. 说明里补充「精灵的行动逻辑」

### 修复
`data.gd` 新增 `static func behavior_rules() -> Array`，返回 4 段：
1. **活动范围** —— 家 = 出生点，LEASH 26 格软限、40 格硬限；找活半径 13 格；工作区优先
2. **它在干什么** —— 状态机 IDLE / WALK / WORK / EAT / SLEEP 各自的行为
3. **怎么挑活** —— `得分 = 优先级 × 10 + 距离 + 冷却 × 7`，2.5 秒冷却，20 秒黑名单
4. **打断规则** —— 4 条按优先级排列

说明面板新增第三个页签「玩法」（`_help_tab == "flow"`，按钮 id 216），
把 `play_loop_rules()` + `behavior_rules()` 一起渲染，支持滚轮翻页。

### 为什么放在 data.gd 而不是 hud.gd
文案里的数值（LEASH、13 格、×10、2.5 秒、20 秒）必须和 `partner.gd` 里真正的
常量一致。放在 data.gd 方便以后统一改；而且 `status_rules()` 已经是这个模式。

---

## 3. 左键无法框选（最严重的 BUG）

### 根因
`main.gd` `_on_left_press()` 的旧逻辑：

```gdscript
# 先看是不是点到了精灵
var hit := partner_at_screen(sp)
if hit != null:
    select_partner(hit)
    return

# 有选中的精灵 → 点地面就是下指令
if selected != null:
    _issue_command(...)
    return          # ← 这里直接 return

# 否则开始框选
_box_active = true
```

**只要有精灵被选中，就永远走不到 `_box_active = true` 那一行。**
而开局就自动选中了 0001，所以玩家几乎永远框不动 —— 这不是「偶尔失效」，
是「100% 失效」。

### 修复思路：把「按下」和「意图」解耦
旧逻辑在**按下瞬间**就要判断这次点击想干什么，但「点击」和「拖拽」的区别
只有**抬起**时才知道。所以改成：

```gdscript
func _on_left_press(sp):
    # 建筑/拆除/分配工具优先，直接执行
    if tool == "build": ... return
    if tool == "demolish": ... return
    if tool == "assign": ... return

    # 其余情况：一律先记下起点，进入「待定」状态
    _press_sp = sp
    _press_moved = false
    _box_active = true
    _box_start = sp
    _box_end = sp
```

`InputEventMouseMotion` 里：
```gdscript
if _box_active:
    _box_end = event.position
    if not _press_moved and _box_start.distance_to(event.position) > 6.0:
        _press_moved = true
```

`_on_left_release()` 里分流：
```gdscript
if not _press_moved and r.size < 6:
    _handle_click(_press_sp)   # 普通点击：选精灵 / 下指令 / 取消选择
    return
_apply_box_select(r)           # 真拖拽了：框选
```

`_handle_click()` 就是原来 `_on_left_press` 后半段的逻辑，只是挪到了抬起时。

### 为什么阈值是 6px
手抖通常在 2~3px。6px 能吸收抖动，又不至于让玩家想框选时觉得「要拖很远」。

### 附带修复：框选框的绘制
`_draw()` 里原来是 `if _box_active:` 就画框。现在 `_box_active` 在按下时就为
true（为了区分点击/框选），不判断 `_press_moved` 的话**每次点击都会闪一个
0 尺寸的框**。改成 `if _box_active and _press_moved:`。

---

## 4. 地图太小 → 扩大 + 生物群系

### 修复
`terrain.gd`：
- `W: 72 → 112`、`H: 44 → 76`（3168 → 8512 格，**2.7 倍面积**）
- 新增 `const CAMP := Vector2i(56, 38)` —— **营地中心的唯一坐标源**

`_generate()` 完全重写，从「纯随机撒点」改成「先造地形、再按生态撒装饰」：

1. 铺草地
2. 用大尺度 `_vnoise` 算三张权重表：`forest`（森林）/ `rock`（岩地）/ `flower`（花甸）
3. 西南大湖 `_lake(W*0.17, H*0.68, ...)`、东北池塘、`river_x = W*0.66` 的蜿蜒河
4. 清空营地 `camp ± (10, 8)`，连水都填成草
5. 按权重撒装饰：
   - 树 `0.035 + edge*0.30 + forest*0.62`（森林里密、岸边更密）
   - 石 `0.035 + rock*0.30 + (shore ? 0.05 : 0)`
   - 灌木 `0.022 + forest*0.12 + flower*0.05`
   - 花 `0.05 + flower*0.42`（花甸里成片）
   - 蘑菇 `0.012 + forest*0.10`、草丛 `0.075`、苹果 `0.010`、大蘑菇 `0.016`
6. 营地保护圈 `x ∈ camp±12, y ∈ camp±10`

### 硬编码坐标全部收敛到 `Terrain.CAMP`
原来 6 处散落的 `(31, 22)` / `(30, 22)` / `(31, 24)` / `(31, 26)` / `(33, 25)` 全部改成
`Terrain.CAMP + 偏移`。以后改营地位置只改一个常量。

`path_grid.gd` 的 `W`/`H` 是 `const W := Terrain.W` 编译期绑定，自动跟随，不用改。

---

## 5. 说明里补充「资源循环玩法」

### 修复
`data.gd` 新增 `static func play_loop_rules() -> Array`，4 段：
1. **一句话循环** —— 采树/石 → 造建筑 → 产出更多 → 养更多伙伴 → 探索更远
2. **资源从哪来、到哪去** —— 7 种资源逐个说明来源和去向
3. **为什么会崩** —— 崩盘只有一条链，加三道防线（木桌 / 储物箱 / 多养几只）
4. **中后期目标** —— 繁殖、归属、账本、工作区

同时更新 `status_rules()` 里「饱食度」那段，把新的「没吃的 → 去做饭 → 才去睡」
链条写进去，避免说明和实际行为不一致。

---

## 6. 资源/建筑没有「可点击」的按钮感

### 问题
选中精灵后，鼠标扫过树、石头、建筑完全没有反应。玩家不知道这些是可交互的。

### 修复
`main.gd` `_update_build_preview()` 增加第三段逻辑（`tool == "none" and selected != null`）：

| 鼠标下是什么 | 高亮 | 显示的动作词 |
|---|---|---|
| 未完工建筑 | 绿框 | 建造 |
| 已完工建筑 | 绿框 | 该建筑的功能动词（睡觉/做饭/休息/…） |
| 可采集装饰 | 绿框 | 采集 |
| 可走地面 | 绿框 | 前往 |
| 不可走 | 清空 | — |

新增成员 `_hover_verb` / `_hover_name`，由 `hud.gd` 的 `_draw_hover_tag()` 画成
跟随鼠标的小标签（`动词 · 名字`），贴边时自动翻到另一侧。

**为什么只在有选中精灵时显示**：不选精灵时高亮满屏会干扰看风景，而且
那些点击本来也没有意义（下指令需要先有选中对象）。

---

## 7. 饥饿但没食物 → 睡觉/进食反复横跳，彻底卡死

### 根因（两层）
**第一层：if/elif 互斥导致「既不吃也不睡」**

```gdscript
if hunger < 0.14 and state != State.EAT:
    _manual = false
    _go_eat()          # ← 没食物时，这个函数 say 一句就 return，不改 state
elif energy < 0.08 and state != State.SLEEP:
    _manual = false
    _go_sleep()        # ← 因为走的是 if 分支，这行永远轮不到
```

`_go_eat()` 在没有食物时：
```gdscript
func _go_eat():
    if int(Game.res.get("food",0)) < 1 and int(Game.res.get("berry",0)) < 1:
        say("没吃的了…")
        return         # ← 什么都不做
```
于是：饿了 → 调 `_go_eat` → 什么也没发生 → 因为 `elif` 被跳过，也不会去睡 →
**站着把精力和心情一起耗到 0，永久卡死**。

**第二层：每帧都判定，导致反复重置**

原逻辑在 `tick()` 里**每帧**判断 `hunger < 0.14`。即使 `_go_eat` 成功设置了
`state = EAT`，下一帧 `_do_eat` 刚吃掉一点、还没到 14% 以上，就又判定为饿，
重新 `_go_eat`，把 `_timer` 重置 —— 表现就是「在吃饭和睡觉之间疯狂横跳」。

### 修复

**1) 判定节流到 0.5 秒一次**
```gdscript
_need_t -= dt
if _need_t <= 0.0:
    _need_t = 0.5
    _check_needs()
```
新增成员 `var _need_t := 0.0`。

**2) `_check_needs()` 保证「要么改变状态，要么明确放弃」**
```gdscript
func _check_needs() -> void:
    if state == State.EAT or state == State.SLEEP:
        return                      # 正在吃/睡时不重复触发
    if hunger < 0.14:
        if _has_food():
            _manual = false; _go_eat(); return
        if _can_cook_now():
            _manual = false; _go_cook(); return     # 没现成的，先自己做
        if _bubble_t <= 0.0:
            say("没吃的了…先睡会")
        _manual = false; _go_sleep(); return        # 连做都做不了 → 睡
    if energy < 0.08:
        _manual = false; _go_sleep()
```

四条规则按序执行，**每条分支都一定改变 `state`**，不存在「什么都不做」的路径。

**3) 新增三个辅助函数**
- `_has_food()` —— food ≥ 1 或 berry ≥ 1
- `_can_cook_now()` —— 不在冷却 + berry ≥ 6 + 有已完工木桌
- `_go_cook()` —— 设 cook job 并走过去（饿的时候可以插队，不等 `_pick_job`）

**4) 详情卡加「喂食 / 强制休息」两个按钮（用户建议）**

`partner.gd` 新增：
```gdscript
func command_feed() -> bool
    # 有食物：-1 食物，+55% 饱食，+6% 心情
    # 没食物：-3 树果，+38% 饱食，+3% 心情
    # 都没有：say("没吃的了…") 并返回 false
    # 如果正在睡觉 → 立刻醒来（state = IDLE）

func command_force_rest() -> bool
    # 不管有没有床、不管在干什么，立刻 state = SLEEP
    # 回复速度按床的 fx 算
```

`hud.gd` 详情卡按钮从「一行 4 个」改成「两行三列」，每格 96×20：
```
[喂食]   [强制休息] [优先级]
[说明]   [放生]     [关闭]
```
按钮 id：204 喂食 / 205 强制休息。`_on_button()` 里直接调 `main.selected` 的对应方法。

**为什么这两个按钮不消耗时间**：它们是「救援」性质，玩家点了就要立刻有效果。
如果还要等伙伴走过来，那和 AI 自己做没区别，按钮就没意义了。

**5) 同步更新图鉴描述区**
按钮从 1 行变 2 行后，底部空间少了 24px，图鉴从「3 行」改成「2 行」
（`dy` 从 `y+350` 改成 `y+344`，`max_lines` 从 3 改成 2），否则会被按钮压住。

---

## 附：本轮顺带做的其他改动

### 工作区（需求 3 的延伸）
- 框空地 → **弹确认框**（不再直接霸占）：`hud.ask_work_area()` + `_draw_area_confirm()`
- 确认框按钮：218 设立 / 219 取消 / 217 关闭
- 工作区数据放在 `Game`（autoload）而不是 `main`，因为伙伴挑活时要读它，
  而伙伴拿不到 `main` 的引用
- `Game.to_dict()` / `from_dict()` 增加 `work_area` / `has_work_area` 两个字段，
  **老存档没有这两个字段时默认「无工作区」，完全兼容**
- `partner.gd` 采集时，工作区内的目标距离 **×0.5**，于是工作区会稳定压过远处的普通资源，
  但不会完全屏蔽（工作区采空还能正常干活，不会发呆）
- `partner.gd` 空闲时，如果设了工作区且离它超过 13 格 → `_go_work_area()`，
  不再往出生点跑（否则工作区设在地图另一头，伙伴采完一趟就往回走，永远走不到）
- 新增 `_work_area_dist()`（到矩形最近边的曼哈顿距离）和 `_go_work_area()`
- `main._process()` 每帧把 `Game` 的工作区同步到 `main` 的镜像，保证
  「画出来的框」和「伙伴的行为」永远一致（读档后 / 按 H 后）

### 优先级循环的取值口径
`main.cycle_priority()` 原来是 `priorities.get(k, 0)`，但 `Partner._pick_job()`
用的是 `priorities.get(wid, GameData.work_default_prio(wid))`。
两处口径不一致 → 没设过的项点一次会从「不做」跳到「高」，看着像错乱。
改成统一读 `GameData.work_default_prio(k)`。

---

## 验证结果

| 项目 | 命令 | 结果 |
|---|---|---|
| 编译 | `--headless --quit-after 5 -- --new` | 无 SCRIPT ERROR |
| 自检 | `--headless --quit-after 300 -- --selftest` | **9 项全过，EXIT=0** |
| 优先级面板 | `--shot --panel=prio --select=0` | 6 列全显示 |
| 详情卡 | `--shot --panel=partner --select=0` | 6 按钮两行三列，图鉴不压按钮 |
| 玩法页 | `--shot --panel=flow` | 8 段规则正常渲染 |
| 工作区确认框 | `--shot --panel=area` | 确认框正常弹出 |
| 模拟 30 秒 | `--shot --sim=30 --select=0` | 无异常，伙伴正常干活 |

## 已知未做 / 后续
1. 工作区目前只影响「采集」的距离权重。建造/耕作/做饭也应该优先工作区内的目标，
   下一轮统一。
2. 地图虽然扩到 2.7 倍，但仍是固定尺寸（112×76）。真正的「无限丰富」需要
   分块流式生成，那是更大的工程，见 `06-下一阶段提案.md`。
3. 繁殖的产蛋结算是 `main._tick_breeder()` 全局统一处理的（它能看到所有伙伴，
   所以能找到「同星级同属性」的一对并命令它们走到基地）。
   伙伴侧的 `_finish_breed()` 只负责「把身体送过去 + 登记 breed_visitor」，
   两条路径不冲突：`_tick_breeder` 是主流程，`_finish_breed` 是玩家手动派工时的补充。

