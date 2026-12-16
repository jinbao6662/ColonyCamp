# 项目更新说明 v2

> **版本**：v0.2.0-alpha（内部代号 `v2`）
> **发布日期**：2026-12-15
> **上一版**：[`CHANGELOG-v1.md`](CHANGELOG-v1.md)（2026-12-14）
> **状态**：可玩原型 + 完整工具链（Playable Prototype + Toolchain）
> **引擎**：Godot 4.8 stable / gl_compatibility

---

## 一句话

上一版是「能跑」，这一版是**「能改」**——你改表格、换图，游戏就变；
关掉游戏，进度还在；双击一个图标，所有工具都在手边。

三条主线：

1. **数据表成了唯一真相源**：`物种导入表.xlsx` → 一键导出 → 游戏读 json，加精灵不用碰代码
2. **精灵渲染重做**：一套「立绘 + 世界贴图」，高分辨率也不糊，且不再依赖 PMD 帧动画
3. **存档系统**：自动存、原子写、坏档可恢复、加字段不炸老档
4. **启动器**：一个窗口管住启动 / 导表 / 处理图 / 验存档

---

## 本版新增

### 🖥️ 一、启动器（`启动器.bat` / `launcher.py`）

双击 `启动器.bat` 打开。这是本版最直接可见的东西。

| 按钮 | 作用 |
|---|---|
| **▶ 启动游戏** | 带 `--path game` 跑 Godot，自动读上次的存档 |
| **🆕 新开局** | 带 `--new` 启动，从头开始（不删旧档，旧档还有 `.bak`） |
| **🧪 自检** | 跑 `--selftest`，8 项检查全过才算健康 |
| **📊 导入数据表** | 跑 `export_data.py`，xlsx → `species.json` |
| **✏️ 打开表格** | 直接开 `物种导入表.xlsx` |
| **🖼️ 处理立绘** | 跑 `import_art.py --all` 再自动刷新资源清单 |
| **🔍 验证读档** | 跑 `--report`，让**游戏自己**把存档读一遍并打印读到什么 |
| **💾 存档目录 / 🗂️ 存档列表** | 看 `%APPDATA%\Godot\app_userdata\ColonyCamp\saves` |
| **📂 工程目录 / 🎨 立绘目录** | 快速跳转 |

**为什么值得单独做一个启动器**：原来的流程是「打开终端 → 记路径 → 敲 python 脚本 →
再敲 godot」。四步里任何一步敲错，报错信息都在滚过去的终端里。现在报错是彩色的、
留在窗口里、能直接截图发人。

**为什么用 Tkinter**：不引第三方 GUI 依赖。机器上只要有 Python（数据管线本来就要
openpyxl + Pillow）就能跑，以后 `pyinstaller` 打成 exe 也简单。

**踩到的坑**（写在这里省得下次再踩）：
- 子进程输出必须逐行流式读（`bufsize=1` + `python -u`），否则看起来像卡死
- **不能从工作线程直接调 `self.after()`**。Tk 不是线程安全的，在某些平台上会抛
  `RuntimeError: main thread is not in main loop`。改成：子线程只往 `queue.Queue` 丢，
  主线程用 `after(40, ...)` 定时抽干。日志和「任务结束」回调都走这个队列。
- **`.bat` 必须是纯 ASCII + CRLF**（v2 修过一个「双击闪退」）。cmd.exe 按系统 ANSI
  代码页（这台机器是 936/GBK）逐字节解析 `.bat`，一个 UTF-8 编码、带中文 `echo` 的
  `.bat` 会在中文那行被切错字节边界，后面的行全被当成乱码命令执行，`python launcher.py`
  **根本没跑到**，窗口一闪就没。修法：`.bat` 里只写英文，中文全部放 `launcher.py`；
  另加 `where py` → `where python` 两级回退，失败时 `pause` 留住窗口。
- **tkinter 缺失要有友好报错**。`import tkinter` 放在 `try` 里，失败时不让 import 阶段就炸，
  而是走到 `main()` 弹系统对话框 + 写 `launcher_error.log`。`Launcher(tk.Tk)` 的基类也做了
  占位处理（`_Base = tk.Tk if tk is not None else object`），否则文件连 import 都过不了。

### 📊 二、数据管线（xlsx 是唯一真相源）

```
game/物种导入表.xlsx  ──export_data.py──▶  game/data/species.json
                                              game/data/species_manifest.json
                        ──import_art.py───▶  game/art/species/<编号>.png
                                              game/art/species/<编号>_world.png
```

**已删除**（都是上一版的历史包袱）：

| 删掉的东西 | 原因 |
|---|---|
| `game/data/species.csv` | 双数据源必然不同步。现在只有 xlsx → json 一条路 |
| `game/tools/make_species_sheet.py` | 它只负责 Excel ⇄ CSV 搬运，现在不需要搬运了 |
| `game/tools/import_species.py` | 被 `tools/pipeline/import_art.py` 取代 |
| `game/art/pmd/` 整个目录 | 见下面第三节 |
| `game/tools/pipeline/common.py` 里的 PMD 扫描 | 同上 |

**新增字段**（表里没有也能跑，全部有默认值）：

| 字段 | 中文表头 | 说明 |
|---|---|---|
| `diet` | 食性 | 杂食 / 草食 / 肉食 / 矿物，做饭与投喂时用 |
| `work_skills` | 生活技能 | 逗号分隔，例：砍树,搬运,烹饪 |
| `traits` | 特质 | 逗号分隔，例：早起精神,夜行 |
| `iv_max` | 个体上限 | 默认 31 |
| `catch_rate` | 捕获率 | 0–255 |
| `egg_group` | 蛋组 | 逗号分隔 |
| `hatch_steps` | 孵化步数 | 0 = 不可孵蛋 |
| `evolves_to` | 进化到 | 逗号分隔 |
| `render` | 渲染方式 | `auto` / `world` / `portrait` |

> 这些字段**现在游戏还没读**，但先落进 schema 是为了锁住字段名。
> 以后再改名字就要写迁移，现在改是免费的。

**未知列不丢**：表里出现任何没声明的列（比如现在的「战力」），会原样收进该行的
`extra` 字典。老版本游戏读到新表不会崩，新版本读到老表也能跑。

### 🐲 三、精灵渲染重做：一套「立绘 + 世界贴图」

**这是本版最大的一次方向修正。**

上一版是「PMD 帧动画 + 单张世界图」双轨制：有 PMD 素材就用四向帧动画，没有就用单张图。
问题是——PMD 素材只有 4 只，剩下 900 只都得走单张图，等于维护两套渲染路径只为 4 只精灵。

现在统一成**一种模式**：

| 产物 | 尺寸 | 用途 |
|---|---|---|
| `<编号>.png`（立绘） | 长边 ≤ 512px | 图鉴 / 详情卡 / 顶栏头像 |
| `<编号>_world.png`（世界贴图） | 高 **128px** | 地图上的精灵本体 |

游戏里显示时把世界贴图缩到 `14~40px` 高（由 `size` × `size_mult` 决定），
**128px 贴图对 60px 显示有 2 倍余量**，放大到 4K 也不糊；再大就会和像素风地图脱节。

**修掉的真 bug**：上一版金龙圣帝龟在游戏里是糊的。原因有两层——

1. **立绘被直接缩放**：512px 立绘塞进 88px 的头像框，走的是最近邻过滤（项目为了保留
   像素瓦片的锐利，全局设了 `texture_filter = NEAREST`），等于随机丢像素 = 满脸锯齿。
2. **世界贴图只有 192px 且带烘焙投影**：原图带一圈灰色外发光，按「背景色容差」抠图时
   白底 255 → 灰 120 距离远超容差，留了一圈脏灰边。

修法：

- **`SpriteSet.fit_tex(key, px, use_portrait)`** —— HUD 专用。用 LANCZOS **预缩到目标像素
  尺寸并缓存**，然后 1:1 绘制。这样既不走最近邻，也不用把整个 HUD 改成线性过滤
  （否则资源图标会糊）。
- **`strip_background(drop_shadow=True)`** —— 新增「中性灰投影」识别：
  `max-min <= 20 and max >= 110` 判为背景。精灵自身的黑描边（`max` 很低）不会被吃掉。
  游戏里本来就在脚下画椭圆影子，烘焙投影纯属多余。

### 💾 四、存档系统（`scripts/save_game.gd`）

用户的原话是「如果我们后面要加很多属性、很多新玩法的话，这个存档也要兼容」。
落到代码上是三条硬要求：

**一、老存档能被新代码读。**
存档带 `version`，加载时从存档版本一路迁移到 `VERSION`。每步迁移是一个小函数
（`_m1_to_2` 之类），一旦发布就不要再改，否则老玩家的档会被迁移两次。

**二、新字段不会让老代码炸。**
每个结构体按「已知字段 + 未知字段」两部分读：已知字段缺失 → 用默认值不报错；
未知字段 → 原样收进 `_unknown`，**保存时再写回去**。即使玩家用新版存了档再退回旧版，
新版加的数据也不会被抹掉。

**三、存档写一半崩了不能毁档。**
先写 `xxx.tmp`，`flush` 之后 `rename` 原子改名；主档损坏自动回退 `.bak`。

**本版修掉的两个存档 bug**（都是自检抓出来的）：

| # | 问题 | 原因 | 修复 |
|---|---|---|---|
| 1 | **第一次存档之后，主档一坏就彻底没救** | `save()` 里 `if FileAccess.file_exists(ap)` 才 copy 成 `.bak`，首次保存时主档还不存在 → 没有 `.bak` | 首次保存成功后补一份 `.bak` |
| 2 | **来自未来版本的存档被静默接受** | `_migrate()` 只处理 `v < VERSION`，`v > VERSION` 直接原样返回 | 加门禁：`v > VERSION` 报错并拒绝加载，绝不硬读成默认值再写回去抹平数据 |

**文件布局**：

```
%APPDATA%\Godot\app_userdata\ColonyCamp\saves\
  auto.json       主档
  auto.json.bak   上一次成功保存的备份
  auto.json.tmp   写入中的临时文件（正常不会留下）
```

**自动存档**：每 **90 秒**真实时间存一次（`AUTOSAVE_EVERY`），暂停时不存。
手动存/读档在底部栏「保存」「读档」两个按钮。

### 🧪 五、自检（`--selftest`）

一行命令验证整条链，**给启动器和 CI 用，失败返回非 0 退出码**：

```powershell
& "C:\...\Godot_v4.8-stable_win64_console.exe" --path game -- --selftest
```

当前 8 项：

| # | 检查 | 抓什么 |
|---|---|---|
| 1 | 物种数据条数 + 来源必须是 json | 忘了跑导出、读到了兜底数据 |
| 2 | 每只精灵都有能画的贴图，且尺寸合理 | 缺图、图坏了（上一版 `9001.png` 找不到就是这么发现的） |
| 3 | 存档往返（合成字典） | `SaveGame` 这一层的读写 |
| 4 | 主档写坏后能从 `.bak` 恢复 | 原子写 + 备份 |
| 5 | 未来版本存档被拒绝 | 版本门禁 |
| 6 | 无版本号的老存档能迁移 | 兼容性 |
| 7 | **整局往返**：开一局 → 存 → 改乱当前状态 → 读回 → 比对 | `to_save_dict` / `load_game` 这一层 |
| 8 | 迁移函数缺失时报错而非静默改坏 | 迁移表完整性 |

> 第 7 项是重点：它不是测「json 能存能读」，而是测**真的开一局、真的存、真的把内存改乱、
> 真的读回来，然后比对天数 / 资源 / 精灵编号 / 精灵位置 / 建筑数**。
> 只测 `SaveGame` 不测 `load_game`，等于没测。

### 🔍 六、`--report` 探针

```powershell
& "...\Godot.exe" --path game -- --report
# REPORT loaded=1 slot=auto day=1 time=第 1 天 09:50 res={"wood":172,...} partners=0001:Lv5,0002:Lv5 built=10
```

打印一行状态就退出，不开窗口。启动器的「验证读档」按钮用的就是它——
**比在启动器里自己解析 json 可信**，因为走的是游戏自己的 `load_game` 代码路径。

验收时用它证明过一件事：把 `auto.json` 里的 `day` 改成 99、`wood` 改成 4242，
`--report` 输出的就是 `day=99 res={...wood:4242}`——证明读的是磁盘，不是内存里的旧值。

### 🎮 七、其它

- **`--give=<编号>`** 调试参数：临时把任意物种放进营地，用来验收新加的精灵。
  （用「紫晶蛙」实测过：加一行表格 → 处理图 → 导出 → `--give=0003` → 世界里出现紫色蛙，
  底栏和顶栏都有它。测完已删除。）
- **底部栏扩到 6 个按钮**：建造 / 伙伴 / 纪事 / 说明 / **保存** / **读档**
- **初始精灵明确为 2 只**：`0001` 金龙圣帝龟 + `0002` 妙蛙种子，都是 Lv5。
  （上一版第二只是 `9001` Lv100，是占位数据）
- **`_process` 空指针保护**：`--selftest` 提前 return 后 `world` 是 null，
  原来 `_process` 继续跑会抛 `Nonexistent function 'tick' in base 'Nil'`

---

## 本版修复汇总

| # | 问题 | 原因 | 修复 |
|---|---|---|---|
| 1 | 金龙圣帝龟在游戏里糊 | 512px 立绘被最近邻直缩到 88px | `SpriteSet.fit_tex()` LANCZOS 预缩 + 缓存 |
| 2 | 精灵边缘一圈脏灰 | 原图烘焙投影，容差抠不掉 | `strip_background` 识别中性灰投影 |
| 3 | 立绘路径指向不存在的 `9001.png` | 表格里还是旧编号 | 表格改 `0001.png`，`BUILTIN` 兜底同步 |
| 4 | 首次存档后无备份 | 见上「存档 bug 1」 | 首次保存后补 `.bak` |
| 5 | 未来版本存档被静默接受 | 见上「存档 bug 2」 | 版本门禁 |
| 6 | `--selftest` 后 `_process` 空指针 | `world` 未创建 | `if world == null: return` |
| 7 | 启动器偶发 `main thread is not in main loop` | 工作线程直接调 `self.after` | 改成 `queue.Queue` + 主线程 `after` 轮询 |
| 8 | 世界贴图 192px 和像素地图不协调 | 贴图比瓦片精细太多 | 默认降到 128px（`WORLD_H` 一处可调） |
| 9 | **双击 `启动器.bat` 闪退** | `.bat` 是 UTF-8 带中文，cmd 按 GBK 解析切错字节，`python launcher.py` 没跑到 | `.bat` 改纯 ASCII + CRLF，中文全移到 `launcher.py` |
| 10 | tkinter 缺失时启动器直接崩 | `import tkinter` 在模块顶层 | `try/except` + `main()` 弹窗 + `launcher_error.log` |
| 11 | **`export_data.py` / `import_art.py` 退出码 1，报 `UnicodeEncodeError: 'gbk' codec can't encode '\u2705'`** | 脚本 print emoji，Windows 控制台是 936/GBK；崩在**最后一句**提示上，文件其实都写好了 | `common.ensure_utf8_stdio()`：切控制台代码页 65001 + 重绑 stdout 为 UTF-8 + `atexit` 还原代码页 |
| 12 | 启动器日志里的中文全是乱码 | 子进程按 GBK 吐字节，启动器按 UTF-8 解码 | `launcher.child_env()` 给子进程注入 `PYTHONIOENCODING/PYTHONUTF8/PYTHONUNBUFFERED` |
| 13 | `--selftest` 每次都刷 `SCRIPT ERROR ... _update_daynight` | 自检提前 return，`daynight` 没建；第 6 项又调 `_new_game()` 让 `world` 非空 | `_process` 改判 `world == null or cam == null`，`_update_daynight` 也加判空 |

---

## 实测数据

**自检**（2026-12-15，清空测试物种后）：

```
========== 自检 ==========
  [OK]   物种数据 2 条（来源 json）
  [OK]   物种 0001 用 world 渲染，贴图 170x128
  [OK]   物种 0002 用 world 渲染，贴图 138x128
  [OK]   存档往返正常（v1）
  [OK]   主档损坏时可从备份恢复
  [OK]   未来版本存档被正确拒绝（v6）
  [OK]   无版本号的老存档能迁到 v1
  [OK]   整局往返正常（2 只精灵 / 10 座建筑 / 第 42 天）
==========================
全部通过（8 项）
```

**自动存档**：跑 100 秒真实时间后，`auto.json` + `auto.json.bak` 各 6114 B：

```json
{ "version": 1, "day": 1, "res": {"wood":172,"berry":43,"stone":14,"food":8},
  "partners": [{"key":"0001","level":5,"cell":[36,23]}, {"key":"0002","level":5,"cell":[36,22]}],
  "world": {"27,21": {"id":"bed","done":true}, ... 6 座建筑 ...} }
```

**启动器三条工作流实测**：

| 动作 | 耗时 | 退出码 |
|---|---|---|
| 导入数据表 | 0.8s | 0 |
| 处理立绘（2 张） | 1.6s | 0 |
| 验证读档 | 1.5s | 0 |

---

## 技术指标

| 项目 | v1 | **v2** |
|---|---|---|
| GDScript 文件 | 12 | **13** |
| GDScript 行数 | 3624 | **4559** |
| 最大单文件 | `hud.gd` 727 | `main.gd` **861** |
| 数据源 | xlsx → CSV | **xlsx → JSON** |
| 数据文件 | `species.csv` | `species.json` + `species_manifest.json` |
| 精灵渲染 | PMD 帧动画 + 单张图 | **立绘 + 世界贴图（128px）** |
| 世界贴图尺寸 | 192px | **128px** |
| 美术资源（species） | ~600 KB | **534 KB**（4 个文件） |
| 存档 | ❌ 无 | ✅ **自动 + 原子写 + 备份 + 迁移** |
| 自检 | ❌ 无 | ✅ **8 项** |
| 启动器 | ❌ 无 | ✅ **Tkinter GUI** |
| 命令行参数 | 5 | **9** |

**新增脚本**：

| 文件 | 行数 | 作用 |
|---|---|---|
| `launcher.py` | 701 | 启动器 GUI |
| `启动器.bat` | 52 | 双击入口（纯 ASCII，带 Python 检测） |
| `scripts/save_game.gd` | 258 | 存档核心 |
| `game/tools/pipeline/import_art.py` | 282 | 立绘 → 立绘 + 世界贴图 |
| `game/tools/pipeline/export_data.py` | 93 | xlsx → json |
| `game/tools/pipeline/common.py` | 724 | schema + 宽容解析 + 资源扫描 + 控制台编码 |

---

## 命令行参数全表

```powershell
$G = "C:\Users\Lenovo\AppData\Local\Programs\Godot-4.8\Godot_v4.8-stable_win64_console.exe"
$P = "D:\Users\Lenovo\Desktop\ColonyCamp\game"

& $G --path $P                              # 正常启动（读存档）
& $G --path $P -- --new                     # 强制新开局
& $G --path $P -- --selftest                # 自检，8 项，退出码 0/1
& $G --path $P -- --report                  # 打印一行状态就退出
& $G --path $P -- --shot                    # 截图到 game/shot.png（永远新开局）
& $G --path $P -- --shot --sim=100          # 模拟 100 秒后截图
& $G --path $P -- --shot --give=0003        # 临时放入 0003 号精灵
& $G --path $P -- --shot --select=0         # 选中第 1 只
& $G --path $P -- --shot --panel=build      # 打开建造面板（build/prio/help/log/partner）
& $G --path $P -- --shot --zoom=2           # 缩放 2 倍
```

> ⚠️ 改过 `class_name` 之后第一次跑要先 `--import` 一次，否则报
> `Identifier "SaveGame" not declared`。
> ⚠️ `--check-only --script xxx.gd` 会报 `Identifier not found: Game`——
> 因为它不加载 autoload。**是假报错，忽略。**

---

## 已知问题

### 🔴 影响体验

1. **优先工作区还没真正生效**
   框选后只画了金色高亮框，`partner._find_job()` 并没有读 `main.work_area`。
   **看起来能用，实际不影响精灵决策。**（v1 遗留，仍未修）

2. **精灵不会主动建造**
   只有玩家放置了未完工建筑，精灵才会去建。开局营地是直接建好的。

3. **存档只有一个槽位**（`auto`）
   `SaveGame.list_slots()` 已经写好并支持多槽，但没有 UI 选槽。

### 🟡 轻微

4. `物种导入表.xlsx` 的「战力」列是未识别列，会进 `extra` 但不影响使用
5. `0001` 的体型倍率 1.6 超过上限 1.5，导出时被夹到 1.5（每次导出都会警告一次）
6. 表格里的 `size_mult` 上限和 `Species.draw_height` 的夹取范围是两处硬编码，
   改一处要记得改另一处

---

## 下一步

详细提案见 [`docs/06-下一阶段提案.md`](docs/06-下一阶段提案.md)（v1 时已交付，仍然有效）。
本版把它的**工程前提**补齐了：

| 提案里的方向 | v2 是否已铺好路 |
|---|---|
| 岗位做成 `jobs.json` | ✅ 数据管线已支持任意新 json |
| 每只精灵不一样（IV / 性格 / 特质） | ✅ 字段已在 schema 里，存档有 `_unknown` 兜底 |
| 商队（每 7 天）、野外捕捉、科技树 | ✅ 存档能加新系统，不用改老字段 |
| 900 只全量数据 | ✅ 一张表加行 + 一批图，不用改代码 |
| 孵蛋 | ✅ `egg_group` / `hatch_steps` / `evolves_to` 字段已就位 |

**建议的下一步顺序**（按「投入产出比」排）：

1. **优先工作区接进挑活逻辑** —— 已经画了框却不生效，是最刺眼的半成品（约半天）
2. **岗位数据化**（`jobs.json`）—— 把 `partner.gd` 里写死的 5 种工作搬出来
3. **多存档槽 + 读档 UI** —— `list_slots()` 已经能用了，只差界面
4. **商队事件** —— 每 7 天，卖蛋 / 卖物资，是「丰富精灵」的第一个真实入口

---

## 从 v1 升级要注意

1. **`species.csv` 已经不存在了**。如果你有基于它的脚本，改成读 `data/species.json`。
2. **`art/pmd/` 已删除**。所有精灵现在统一走「立绘 + 世界贴图」。
3. **老存档能读**（`version` 是 1，没有迁移函数需要跑），但 v1 其实没实现存档，
   所以实际上不会有老档。
4. **加新精灵的流程变了**：
   ```powershell
   # 1. 原图放到 game/art/species/_src/<编号>.png
   # 2. 表格加一行（编号 / 名字 / 属性 / 六维 / 立绘路径）
   # 3. 双击 启动器.bat → 点「处理立绘」（会自动导出）
   #    或者命令行：
   python game/tools/pipeline/import_art.py --all
   python game/tools/pipeline/export_data.py
   # 4. 启动游戏
   ```

---

## 致谢与许可

- **美术素材**：Sprout Lands（免费素材包）；精灵立绘为本项目自有素材
- **玩法参考**：`pokecamps.com`（仅参考设计，未使用任何其资源）
- **字体**：Noto Sans SC（SIL Open Font License）

> ⚠️ **商用警告**：`art/` 下的地图瓦片（Sprout Lands）有各自的使用条款，
> 商用前请逐一确认。架构上 `data/species.json` 已经是可换皮设计，替换素材即可。
>
> v1 曾使用 PMDCollab（CC BY-NC 4.0，禁商用）的帧动画素材，**v2 已全部移除**。
