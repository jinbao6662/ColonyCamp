# 交接文档 · v2.0

> 《宝可梦：开拓营地》可玩原型 · Godot 4.8
> 更新：2026-12-16 ｜ 上一版：[`docs/archive/HANDOVER-2026-12-15.md`](docs/archive/HANDOVER-2026-12-15.md)
>
> 这份文档写给**下一个接手的人**（包括三个月后的你自己）。读完它你应该能：
> 把游戏跑起来、加一只新精灵、改一个数值、知道哪里埋着雷。

---

## 0. 三十秒读懂

**这是一个"数据驱动"的殖民地模拟原型。** 你在 Excel 里加一行、丢一张 PNG，
游戏里就多一只宝可梦——不用碰一行代码。

```
物种导入表.xlsx  ──(启动器「导入数据表」)──▶  data/species.json  ──▶  游戏读
art/species/_src/*.png ──(启动器「处理立绘」)──▶  art/species/*.png ──▶  游戏读
```

v2.0 相比上一版的三句话：

1. **精灵从 2 只扩到 40 只**，全部走表格 + 自动贴图管线，一张表管到底。
2. **渲染换成了"高分辨率贴图 + 等比缩放到目标高度"**，不再硬缩到 16px 再放大——
   大分辨率立绘在游戏里不再糊。
3. **整套工程收口了**：启动器一键跑，`--selftest` 46 项自检，存档版本化 + 双备份，
   文档分层（README / HANDOVER / CHANGELOG / docs 01–06）。

---

## 1. 怎么跑起来

### 1.1 环境

| 依赖 | 版本 | 说明 |
|---|---|---|
| Godot | **4.8 stable** | 必须带 `.NET` 以外的标准版即可；路径记在 `launcher_config.json` |
| Python | **3.13**（3.10+ 都行） | 只需要标准库 + `openpyxl` + `Pillow` |
| 系统 | Windows 10/11 | 启动器用 tkinter，装 Python 时**必须勾选 tcl/tk** |

Godot 默认猜测路径：`C:\Users\<你>\AppData\Local\Programs\Godot-4.8\Godot_v4.8-stable_win64_console.exe`
（找不到就在启动器里点「选择 Godot」手动指一次，会写进 `launcher_config.json`）

### 1.2 启动（三种方式）

```powershell
# 方式一（推荐）：双击启动器
.\启动器.bat

# 方式二：命令行直接跑
& "C:\Users\Lenovo\AppData\Local\Programs\Godot-4.8\Godot_v4.8-stable_win64_console.exe" --path game

# 方式三：用 Godot 编辑器打开 game/project.godot
```

启动器上那排按钮，每个对应一个动作：

| 按钮 | 干什么 |
|---|---|
| ▶ 启动游戏 | 读最近的存档继续玩 |
| 🆕 新开局 | `--new`，忽略存档重开（**不会删档**，只是不读） |
| 🧪 自检 | `--selftest`，46 项检查，退出码 0 = 全过 |
| 📊 导入数据表 | xlsx → `data/species.json`（校验 + 写 manifest） |
| ✏️ 打开表格 | 用系统默认程序打开 `game/物种导入表.xlsx` |
| 🖼️ 处理立绘 | `art/species/_src/*.png` → 抠图 + 缩放 → `art/species/` |
| 🎨 立绘目录 / 📂 工程目录 / 💾 存档目录 | 打开对应文件夹 |
| 🗂️ 存档列表 / 🔍 验证读档 | 列出槽位 / 让游戏自己读一遍并打印结果 |
| ♻️ 重扫资源 | 只重跑导出、不重处理图（改完表格没改图时用） |
| ℹ️ 关于 | 显示工程路径、物种数、Godot 路径、存档目录 |

### 1.3 命令行调试参数

`--` 之后是游戏自己的参数，在 `game/scripts/main.gd` 里解析：

| 参数 | 作用 |
|---|---|
| `--new` | 强制新开局（忽略存档） |
| `--selftest` | 跑 46 项自检后退出，退出码 0/1 |
| `--report` | 打印一行状态后退出：`REPORT loaded=1 slot=auto day=2 ...` |
| `--shot` | 跑 150 帧截图到 `game/shot.png` 后退出（**永远新开局**） |
| `--sim=N` | 以 3 倍速空跑 N 秒再截图退出（平衡性测试） |
| `--panel=build\|prio\|help\|log\|partner\|ledger\|guide\|area` | 开局直接打开某个面板 |
| `--zoom=N` | 初始缩放 |
| `--select=N` | 开局选中第 N 只精灵 |
| `--give=<编号>` | **调试用**：临时把任意物种放进营地（验收新精灵） |

```powershell
$g = "C:\Users\Lenovo\AppData\Local\Programs\Godot-4.8\Godot_v4.8-stable_win64_console.exe"

# 跑 100 秒看经济是否崩
& $g --headless --path game -- --shot --sim=100

# 加完新精灵，看它在世界里长什么样
& $g --headless --path game -- --shot --give=0003 --select=2

# CI 验健康（退出码 0 = 全过）
& $g --headless --path game -- --selftest
```

### 1.4 已知的无害输出

跑 `--selftest` 时会在 stderr 看到几条 **红色 ERROR**，它们是**故意的**：

```
ERROR: Parse JSON failed ... at: _read_one (save_game.gd:147)
WARNING: SaveGame: 主档损坏，已回退到备份
ERROR: SaveGame: 存档版本 v6 高于当前 v1，拒绝加载
```

这三条分别来自自检的「坏 JSON 回退」「备份恢复」「拒绝未来版本」三个用例。
**判断自检是否通过，只看最后一行 `全部通过（46 项）` 和退出码。**

---

## 2. 代码结构

15 个 GDScript，**8182 行**（v1 是 4559 行）。

```
game/
├─ project.godot            1280x720 · gl_compatibility · 像素吸附
├─ scenes/Main.tscn         唯一场景，挂 main.gd
├─ 物种导入表.xlsx          ★ 唯一真相源
├─ 续表.xlsx                待并入的 26 只（0041–0066），见 §7
├─ data/
│  ├─ species.json          导出产物（游戏读这个）
│  └─ species_manifest.json 校验报告 + 素材清单
├─ art/
│  ├─ species/_src/*.png    原始立绘（80 张，64 MB）—— 只有管线用
│  ├─ species/*.png         处理后的成品（40 立绘 + 40 世界贴图）
│  ├─ tiles/                地形图集（Sprout Lands）
│  ├─ fonts/                NotoSansSC 中文字体
│  └─ icons/
├─ scripts/                 ← 见下表
└─ tools/pipeline/          ← Python 管线
```

| 脚本 | 行数 | 职责 |
|---|---|---|
| `hud.gd` | 1459 | 所有 UI：顶栏、资源面板、伙伴卡、建造面板、账本、说明、引导 |
| `main.gd` | 1414 | 主控：场景装配、输入、存档编排、自检、截图 |
| `partner.gd` | 1291 | 精灵：状态机、寻路、干活、需求、存档 |
| `world.gd` | 917 | 世界：建筑、装饰、地面烘焙、渲染 |
| `data.gd` | 548 | 静态数据表：资源、建筑、采集产出、工作、配色 |
| `terrain.gd` | 530 | 地形生成（分区地貌）+ 序列化 |
| `game.gd` | 523 | 全局单例（autoload `Game`）：时间、资源、天气、账本 |
| `species.gd` | 375 | 物种表查询：`Species.has/get/all/height_px` |
| `save_game.gd` | 295 | 存档：版本化、迁移、双备份、原子写 |
| `guide.gd` | 195 | 新手引导状态机 |
| `sprite_set.gd` | 191 | 精灵贴图选择（world / portrait / auto） |
| `breeding.gd` | 161 | 孵蛋 / 繁育 |
| `path_grid.gd` | 153 | 寻路网格 + A* |
| `art.gd` | 98 | 图片读取 + 任意像素切图（**绕开 Godot import**） |
| `ui_font.gd` | 32 | 中文字体单例 |

Python 侧：`launcher.py` 654 行、`common.py` 742、`import_art.py` 252、`export_data.py` 90。

### 2.1 数据流

```
xlsx ──common.read_sheet──▶ 原始行
     ──common.build_records──▶ 规范化记录（未知列 → extra，不丢）
     ──common.scan_art──▶ 检查每只的贴图是否存在
     ──write_json──▶ data/species.json + data/species_manifest.json
                        │
                        ▼
                   Species.load()  ──▶ partner.setup(key)
```

### 2.2 精灵状态机

```
IDLE ──挑活──▶ WALK ──到达──▶ WORK ──计时完──▶ 结算 ──▶ IDLE
  ▲                │
  └── 找不到路 ─────┘（放弃任务，冷却 20 秒）
```

- 挑活打分在 `partner.gd:_find_job()`，5 种工作：`harvest / build / farm / cook / rest / breed`
- 到达判定 `if to.length() <= maxf(1.8, step)`——**必须容忍这一步的步长**，
  否则 3 倍速 + 低帧率时会跨过目标格来回震荡（表现是"卡死"）
- 看门狗 `_walk_watch_cell` / `_walk_stuck_t`：连续几秒没换格就重新算路

### 2.3 渲染：为什么现在不糊了

v1 的做法：立绘 → 缩到 16×16 → 放大到 32px 显示。**信息已经丢了**，所以糊。

v2 的做法（`sprite_set.gd` + `import_art.py`）：

1. 管线把原图裁掉透明边、抠掉背景，**等比缩到世界高度 128px**（`WORLD_H = 128`），
   宽度按比例保留（实测 132–170px 不等）。
2. 游戏里按 `size / size_mult` 算出**目标显示高度**（16–64px），
   然后用 `TextureRect` 直接缩放这张 128px 贴图。
3. 因为源图分辨率始终**大于**显示尺寸，缩放是"缩小"而非"放大"，
   Godot 用线性过滤缩小时边缘平滑，所以清晰。

**给后续大分辨率精灵的余量**：管线不关心原图多大，只保证输出高度 = 128px。
如果你以后要更大的显示尺寸（比如 boss 占 96px），把 `import_art.py:WORLD_H` 提到
192 或 256，重跑「处理立绘」即可，代码不用改。

### 2.4 UI 按钮系统

`hud.gd` 里所有按钮都是手绘的矩形 + 文字，没有用 Control 节点。
点击检测走 `_gui_input` 里的矩形命中，按钮 id 定义在 `_build_buttons()` 附近。
**加按钮 = 在 `_buttons` 数组里加一项 + 在 `main.gd` 的 `_on_ui(which)` 里加一个分支。**

---

## 3. 操作说明（也印在游戏内「说明」面板）

| 操作 | 效果 |
|---|---|
| `W A S D` / 方向键 | 移动镜头 |
| 鼠标滚轮 | 缩放 |
| 左键点地面 | 选中该格 |
| 左键点精灵 | 选中精灵，打开伙伴卡 |
| 空格 | 暂停 / 继续 |
| `1` `2` `3` | 1x / 2x / 3x 速度 |
| 底栏「建造」 | 打开建造面板，选建筑 → 点地面放置 |
| 底栏「伙伴」 | 伙伴列表 |
| 底栏「账本」 | 物资流水（谁在什么时候加/减了什么） |
| 底栏「引导」 | 新手引导清单 |
| 底栏「纪事」 | 事件日志 |
| 底栏「说明」 | 三页签：操作 / 流程 / 规则 |
| 底栏「保存 / 读档」 | 手动存 / 读 |

---

## 4. 数据怎么加内容（不用改代码）

### 4.1 加精灵

1. 打开 `game/物种导入表.xlsx`，在「物种表」末尾加一行，填 19 列。
   - `编号` 必须唯一且是 4 位数字（`0041`），它同时是贴图文件名。
   - `战力` 留空会按六维自动推算（锚点：六维全 255 = 50000）。
2. 把立绘丢进 `game/art/species/_src/0041.png`（**透明底最好，不透明也能抠**）。
3. 启动器点「📊 导入数据表」→「🖼️ 处理立绘」。
4. 进游戏，`--give=0041` 或者存档里已经有了就能看到。

**表里没有的列不会丢**——全部塞进 `extra` 字段，以后要用直接读 `sp.extra["某列"]`。

### 4.2 加建筑

改 `game/scripts/data.gd` 的 `BUILD_DEFS`，加一个 key：

```gdscript
"well": {
    "name": "水井", "size": Vector2i(1, 1), "cost": {"stone": 15},
    "art": ["Basic_Furniture.png", 0, 0, 16, 16],   # 图集名 + 像素矩形
    "desc": "提供饮水。", "tags": ["furniture"],
    "fx": {"mood_aura": 0.002},
    "rules": "半径 3 格内心情 +0.002/秒。",
},
```

建筑效果目前靠 `fx` 字典 + 各系统自己读，**没有通用效果引擎**（见 §7 P2）。

### 4.3 加资源

改 `data.gd` 的 `RES_DEFS` + `RES_CATS`。`RES_CATS` 决定资源面板怎么分组。

### 4.4 存档

- 位置：`%APPDATA%\Godot\app_userdata\ColonyCamp\saves\`
- 当前只有 `auto.json` 一个槽位，另有 `.bak` 一份备份
- 格式：`{"version": 1, "save_id": ..., "game": {...}, "terrain": {...}, "world": {...}, "partners": [...], "breeding": ..., "guide": ..., "camera": [x,y]}`
- **加字段不用改迁移代码**：老存档缺的字段读出来是默认值，新字段自动补；
  未知字段由 `SaveGame.keep_unknown()` 原样保留，不会被覆盖掉。
- 真要改结构（比如把 `hunger` 从 0–1 改成 0–100），才需要在 `save_game.gd` 的
  `_MIGRATIONS` 里注册 `1: "_m1_to_2"` 并写那个函数。

---

## 5. v2.0 做完了什么

### 5.1 新增

- **40 只精灵**（v1 只有 2 只），19 列数据全进 schema
- **高分辨率贴图管线**：抠背景 + 去阴影 + 裁边 + 等比缩放，输出 128px 高
- **`render` 字段**：`auto` / `world` / `portrait` 三选一，取代原来 PMD 双轨
- **天气与季节**：4 季 × 每季 4 种天气，权重表 `WEATHER_TABLE`，影响干活速度
- **物资账本**：每条资源增减都记账，0.6 秒内同源合并，上限 100 条
- **口粮估算**：资源面板显示"还能吃几天"
- **伙伴卡生活技能行**：采集 / 建造 / 耕作 三个技能等级直接显示
- **顶栏头像栏**：最多 8 个，超出显示 `+N`
- **`--selftest` 46 项自检**、`--report` 探针、`--shot` 截图
- **存档双备份 + 原子写 + 版本拒绝**

### 5.2 v2 修掉的问题

| 问题 | 根因 | 修法 |
|---|---|---|
| 精灵在游戏里糊 | 先缩到 16px 再放大 | 改成保留 128px 源图，只做缩小 |
| 精灵卡死原地 | 到达判定固定 1.8px，大步长跨过目标 | `<= maxf(1.8, step)` |
| 砍树太快（30 秒 29 棵） | 干活冷却 2.5 秒 | 提到 7.0 秒 |
| 地图像"一堵树墙" | 噪声频率 0.09 太低 | 提到 0.16，变成小树林 + 空地 |
| 删 `.godot` 后全项目报 `Identifier "X" not declared` | `global_script_class_cache.cfg` 没了 | **别删 `.godot`**，或先跑一次 `--import` |

### 5.3 一次严重事故与恢复（请务必读）

收尾时为了"清干净"，把 `game/.godot/` 整个删了，想验证能不能自动重建。
结果 Godot 4.8 在 headless 模式下**不会**自动重建 `global_script_class_cache.cfg`，
所有 `class_name` 全部失效，`main.gd` 连锁报 6 个 parse error，游戏直接起不来。

**教训**：`.godot/` 是构建缓存不是临时垃圾。它 84 MB 里 `imported/` 占 85 MB，
删了会让首次启动慢几分钟并且可能触发上面这个坑。**打包/搬运工程时保留它。**

如果真删了：用编辑器打开一次工程（不是 headless），等它扫描完，再关掉。

---

## 6. 踩过的坑

### 6.1 中文必须用 `UiFont.reg()` / `UiFont.bold()`
`ThemeDB.fallback_font` 没有中文字形，直接 `draw_string` 会画成空白。

### 6.2 纹理必须缓存
`ImageTexture.create_from_image()` 每帧新建会泄漏并且可能画不出来。
`art.gd` 里 `_cache` / `_tex_cache` 两级缓存就是干这个的。

### 6.3 素材不走 Godot import 管线
`art.gd:_raw()` 直接 `Image.load_from_file(globalize_path(path))`。
原因是 headless 首帧时 import 还没跑完，`load()` 会拿到空资源。

### 6.4 地面是"烘焙"的，不是逐格画的
`world.gd` 把整张地图合成一张大图当背景。**装饰变了要调 `refresh_decor_after_harvest()`**，
建筑变了要调 `grid.rebuild()`，否则寻路和画面不同步。

### 6.5 时间必须浮点累加
`Game._t += dt * MIN_PER_SEC`，不要用整数分钟自增，否则变速会漂。

### 6.6 `.gd.uid` 文件要保留
Godot 4.4+ 用 uid 引用资源，删了会重新生成但可能引用错乱。

### 6.7 Tkinter 不能从工作线程碰 UI
`launcher.py` 用 `queue.Queue` + `after(80)` 轮询把子进程输出搬回主线程。

### 6.8 控制台是 GBK，打 emoji 会炸
`common.py:ensure_utf8_stdio()` 把 stdout 重设成 UTF-8，并在退出时恢复。

### 6.9 `.bat` 必须是纯 ASCII + CRLF
带中文或 LF 换行会"双击闪退"。

---

## 7. 当前状态与下一步

### 7.1 已实测的平衡数据

`--report`（读存档，第 2 天）：

```
loaded=1 slot=auto day=2 time=第 2 天 00:05
res={"berry":189,"egg":0,"fiber":0,"food":11,"gold":0,"stone":354,"wood":1243}
partners=0001:Lv5,0002:Lv5 built=62
```

新开局：

```
loaded=0 day=1 res={"wood":40,"berry":20,"food":16,...} partners=0001:Lv5,0002:Lv5 built=10
```

### 7.2 已知未修的问题

| 严重度 | 问题 |
|---|---|
| 🔴 | **优先工作区只画了高亮框**，`partner._find_job()` 没读 `main.work_area`，看着能用实际不影响决策 |
| 🔴 | **精灵不会主动建造**——只有玩家放了未完工建筑才会去建 |
| 🔴 | **只有一个存档槽位**（`auto`），多槽 API (`SaveGame.list_slots()`) 有了但没 UI |
| 🟡 | 表格「战力」列是未识别列，进 `extra` 不影响使用 |
| 🟡 | `0001` 体型倍率 1.6 超过上限 1.5，导出时被夹到 1.5（每次导出警告一次） |
| 🟡 | `size_mult` 上限在 `common.py` 和 `species.draw_height` 两处硬编码，改一处要记得改另一处 |
| 🟡 | `weather_crop_mul()` 至今**没人调用**——雨天作物长得快还没接进 farm |
| 🟡 | `game/续表.xlsx` 里 26 只（0041–0066）**尚未并入主表**，且该表无表头 |
| 🟡 | 没有「气温」实现，参考图左下角「室外气温 18.5℃」还是空的 |
| 🟡 | 岗位仍写死在 `partner.gd` 的 match 里，没有 `jobs.json` |

### 7.3 下一步（按投入产出比）

详细论证见 [`docs/06-下一阶段提案.md`](docs/06-下一阶段提案.md)。**P0/P1 没变**：

| 优先级 | 事项 | 为什么排这里 |
|---|---|---|
| **P0** | 优先工作区接进挑活逻辑 | 框已经画了却不生效，是最刺眼的半成品（约半天） |
| **P1** | 岗位数据化（`jobs.json`） | 把写死的 6 种工作搬出来，加内容不用改代码 |
| **P2** | 通用效果引擎（`fx` 解释器） | 现在每个 `fx` 都由各系统手写读取，加一个效果要改 3 个文件 |
| **P3** | 多存档槽 + 读档 UI | `list_slots()` 已就绪，只差界面 |
| **P4** | 商队事件（每 7 天） | 卖蛋 / 卖物资，是"丰富精灵"的第一个真实入口 |
| **P5** | 并入 `续表.xlsx` 的 26 只 | 纯数据工作，补表头 → 合并 → 重跑管线 |
| **P6** | 天气接进作物生长 | `weather_crop_mul()` 写好了没人用，一行接线的事 |

---

## 8. 目录结构（完整）

```
ColonyCamp/
├─ README.md                   项目门面
├─ HANDOVER.md                 ← 你正在读
├─ CHANGELOG-v2.0.md           本版更新说明
├─ 启动器.bat                  双击入口（纯 ASCII + CRLF）
├─ launcher.py                 tkinter 启动器（654 行）
├─ launcher_config.json        Godot 路径等配置
├─ docs/
│  ├─ 01-可行性分析与难点.md
│  ├─ 02-系统提示词.md
│  ├─ 03-GitHub同类项目调研.md
│  ├─ 04-复刻实施路线图.md
│  ├─ 05-数据规格与构建管线.md
│  ├─ 06-下一阶段提案.md        ← 内容规划都在这
│  ├─ screenshots/             3 张 1280x720 验收截图
│  └─ archive/                 历史文档（v0.1 / v0.2 交接与更新说明）
├─ game/                       Godot 工程
│  ├─ project.godot
│  ├─ scenes/Main.tscn
│  ├─ scripts/                 15 个 .gd，8182 行
│  ├─ data/                    species.json + manifest
│  ├─ art/                     species / tiles / fonts / icons
│  ├─ tools/pipeline/          common.py / export_data.py / import_art.py
│  ├─ .godot/                  ★ 构建缓存，别删
│  └─ 物种导入表.xlsx           唯一真相源
├─ 外部数据参考/                 原站导出的 10 个 json（物种/道具/技能/进化…）
└─ 素材参考/                     egg.png / goldCoin.png（参考图里的道具图标）
```

---

## 9. 接手后第一次跑：自查清单

```powershell
cd D:\Users\Lenovo\Desktop\ColonyCamp

# 1. 自检必须全过（46 项）
& $g --headless --path game -- --selftest
# 期望最后一行：全部通过（46 项），EXIT=0

# 2. 数据表能导出
python game\tools\pipeline\export_data.py --check
# 期望：有效物种 40 条 / 校验：没有问题

# 3. 能读档
& $g --headless --path game -- --report
# 期望：REPORT loaded=1 slot=auto day=... 

# 4. 能截图（人眼验收画面）
& $g --headless --path game -- --shot --sim=40
# 然后看 game\shot.png
```

四项都过，说明环境没问题，可以开始改东西了。

---

## 10. 联系与上下文

- 原始需求与设计讨论：`docs/06-下一阶段提案.md`（含 148 个版本的原站更新史摘要）
- 原站：<https://pokecamps.com/>（v2.0.10，Godot 4.7 Web 导出，pck 加密）
- 素材许可：**CC BY-NC 4.0（禁商用）**，来源 PMDCollab / Sprout Lands
- 本工程**未**对原站做任何反编译或资源提取，全部基于公开 HTTP 产物与元数据
