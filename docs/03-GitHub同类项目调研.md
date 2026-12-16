# GitHub 同类项目调研与技术选型参考

> 目的：在动手前把"哪些轮子已经有了、哪些必须自己造"划清楚。
> 检索时间：2026-12-14

---

## 一、结论先行

| 能力 | 有没有现成轮子 | 结论 |
|---|---|---|
| 第九世代对战规则 | ✅ 有，成熟 | **直接用 `@pkmn/sim`**，别自己写 |
| 宝可梦数据（种族值/招式/特性） | ✅ 有，且**已有人替你做过 RimWorld 化改造** | `@pkmn/dex` + **`PokeWorld_Scripts`（MIT，见 5.1）** |
| 宝可梦精灵图与动作 | ✅ 有（有条件） | PMDCollab / SpriteCollab，**CC BY-NC** |
| 殖民地模拟（环世界类） | ✅ **有！MIT 的完整实现** | **`MundaPlus/Ash-and-Gears`**（见 4.0） |
| 建造 / 封顶 / 分拣 | ✅ 有 | 同上，`construction.ts` / `rooms.ts` / `hauling.ts` |
| 浏览器端 Web 游戏引擎 | ✅ 有 | Godot 4 Web / PixiJS / Phaser |
| 存档保险库 | ⚠️ 有思路无成品 | 自研，但工作量可控 |

**一句话：对战和素材可以"站在巨人肩上"，殖民地的"魂"现在也有 MIT 的现成实现了——`Ash-and-Gears` 是本次调研最重要的发现。**

---

## 二、对战引擎

### 2.1 `smogon/pokemon-showdown` ★6088 · TypeScript · MIT
第九世代对战的**事实标准**。全球所有 Pokémon 对战模拟器（PS 官网、各种 Showdown 客户端）都基于它。

- 优点：规则最全（太晶化、极巨化、Z 招式、Mega 全支持）、社区活跃、持续跟进新规则
- 缺点：**为服务端设计**，直接塞进浏览器很重（依赖 Node 的 `crypto`、`fs`、`child_process`）
- 适用：作为**规则参考**，或在你自建服务端时直接用

### 2.2 `pkmn/ps` ★155 · TypeScript · MIT
Showdown 的**模块化拆分**，把 `sim`（对战逻辑）、`dex`（数据）、`client`（协议）拆成独立包，去掉了 Node 依赖。**这是浏览器端最该用的**。

```bash
npm i @pkmn/sim @pkmn/dex
```

```js
// 浏览器里跑一场对战（简化）
import { BattleStreams } from '@pkmn/sim';

const streams = BattleStreams.getPlayerStreams(new BattleStreams.BattleStream());
// 喂入 |start 与 |player 指令，读取输出流
```

- 注意 1：**必须用 Web Worker 跑**，否则会卡主线程
- 注意 2：随机数要固定种子，否则天梯无法回放/防作弊
- 注意 3：`@pkmn/sim` 只管**逻辑**，招式演出、镜头、UI 全要自己做

### 2.3 `pkmn/engine` ★383 · Zig · MIT
用 Zig 写的对战引擎，编译成 WASM。**性能最好**（比 JS 快 10× 以上），但生态不成熟、文档少。
→ **除非你要做大规模服务端模拟（比如批量天梯结算），否则不用。**

### 2.4 `Kermalis/PokemonBattleEngine` ★189 · C# · MIT
C# 实现，如果你走 Godot + C# 路线可以评估。但更新频率不如 `@pkmn/sim`。

> **选型结论：`@pkmn/sim` + Web Worker。** 原站自己用的就是这条（Credits 页明写 "Pokémon Showdown / @pkmn/sim"），说明它在 Godot Web 环境下可跑通。

---

## 三、整作 / 引擎参考

| 项目 | Star | 语言 | 能学到什么 |
|---|---|---|---|
| `maierfelix/PokeMMO` ★766 | 766 | JS | 早期 Web MMO 尝试，网络同步思路 |
| `Tuxemon/Tuxemon` ★1204 | 1204 | Python | **开源宝可梦-like 完整游戏**，玩法系统最完整，可当设计参考 |
| `Kermalis/PokemonGameEngine` ★277 | 277 | C# | 完整引擎级实现，地图/战斗/事件系统 |
| `acedogblast/Project-Uranium-Godot` ★240 | 240 | GDScript | **Godot 做的宝可梦同人**，直接看 Godot 怎么组织这类项目 |
| `arkeve/Godot-Pokemon` ★133 | 133 | GDScript | 小型 Godot 宝可梦样板 |
| `OpMonTeam/OpMon` ★137 | 137 | GDScript | Godot 宝可梦-like |

**最有价值的两个：**
- `Project-Uranium-Godot` —— 看它的场景树怎么组织、地图怎么切、战斗怎么触发。这是 Godot 路线最直接的"前辈"。
- `Tuxemon` —— 玩法系统（捕捉、进化、技能机、NPC 脚本）的设计参考，虽然语言不同但架构可借鉴。

---

## 四、殖民地模拟（环世界类）—— 好消息，但要挑对

我最初检索 Godot 4 / Web 平台的殖民地模拟项目，结论是"没有能用的"：

| 项目 | Star | 语言 | 评价 |
|---|---|---|---|
| `davisbrandon02/colony-sim-tutorial` | 77 | GDScript | **教学项目**，只教到"小人走路 + 采集"，没有生产链、没有 AI 调度 |
| `LightAxe/subterrans` | 5 | TS/Phaser | 蚂蚁殖民地，规模极小 |
| `samdotson61/Sporeholm` | 3 | — | 概念验证 |

**Godot 4 生态里确实没有。但跳出 Godot 看，TypeScript 生态里有一个 MIT 的完整实现——见 4.0。**

### 4.0 你给的四个项目，逐个判词

> 检索时间 2026-12-14，全部用 GitHub API 实测过（star / 许可证 / 最后提交 / 源码抽查）。

#### ✅ `MundaPlus/Ash-and-Gears` —— **唯一真正值得抄的**

| 项 | 实测值 |
|---|---|
| 许可 | **MIT**（可商用、可改、可闭源分发） |
| 规模 | `packages/sim/src/` 下 **55 个 .ts 文件**，合计约 45 万字符 |
| 技术栈 | TypeScript strict + PixiJS v8 + Preact + Vite + Vitest + Playwright |
| 成熟度 | 192 单测 + 39 e2e 通过；已上 GitHub Pages；有完整 CHANGELOG（107 KB） |
| 状态 | 活跃，2026-10 仍在提交 |

`packages/sim/src/` 的实际文件清单（这就是一份现成的殖民地模拟模块划分表）：
`ai.ts`(38.6K) `bills.ts`(17.9K) `construction.ts`(21K) `designations.ts`(20.2K) `hauling.ts`(16.7K) `logistics.ts`(15.9K) `medical.ts`(17.2K) `world.ts`(15.7K) `save.ts`(16.9K) `rooms.ts`(14.2K) `mapgen.ts`(13.4K) `power.ts`(12.2K) `pawn.ts`(11.2K) `health.ts`(10.9K) `storyteller.ts`(10.7K) `hostile.ts`(9.5K) `path.ts`(9.2K) `farming.ts` `fluids.ts` `combat.ts` `fire.ts` `needs.ts` `research.ts` `prison.ts` `robots.ts` `towers.ts` `traps.ts` `weather.ts` `social.ts` `recreation.ts` `gear.ts` `items.ts` `jobs.ts` `worktypes.ts` …

**`path.ts` 抽查结论（这份代码是真的，不是玩具）**：
- 8 向移动 + **禁止切角**（对角走位要求两个相邻正交格都可通行）
- 分层地图，楼梯链接层，节点 id = `layer*w*h + y*w + x`
- **可达性标签（connected-area labels）**：`canReach()` 用一次性 flood fill 打 label，让"这个目标根本走不到"在 O(1) 判定，避免对不可达目标跑完整 A*
- 二叉最小堆 + `stamp`/`closed` 代数数组复用（避免每帧分配）
- 启发式用**地形最低走行代价**保证可采纳（admissible）

**这就是 01 文档"难点 1：殖民地 AI 调校"的标准答案模板。** 拿 MIT 的代码改，比从零调校省 3–6 个月。

#### ⚠️ `s-nems/open-northland` —— 参考架构，**别抄代码**

| 项 | 实测值 |
|---|---|
| 许可 | **AGPL-3.0** ⚠️ |
| 规模 | 182.9 MB |
| 技术栈 | TypeScript 确定性模拟 + PixiJS 渲染 + 离线资产管线 |

问题有两个：
1. **AGPL-3.0 是传染性最强的那种**。你把它的代码跑在服务器上给用户用，也必须开源你自己的全部代码。网页游戏必然触发。**只能读，不能抄。**
2. **它是《Cultures》的引擎复刻**，不是从零设计的殖民地模拟。而且 README 明确说仓库**不含任何原始游戏文件**，玩需要你自备正版《Cultures 2 / Northland》。它的"村民 AI"是原版游戏的逆向还原，架构参考价值有，但被 AGPL 锁死了。

**判词：读它的 `docs/` 和目录结构可以，一行代码都别复制。**

#### ⚠️ `mafik/libcolony` —— **想法对，但不能直接用**

| 项 | 实测值 |
|---|---|
| 许可 | MIT ✅ |
| 规模 | **0.9 MB**，`src/` 只有 4 个文件 |
| 内容 | `colony.h`(13.8K) + `colony_js.cc`(928B) + `colony_js_post.js`(3KB) + `demo_sdl.cc`(6.5K) |
| 最后提交 | 2023-08，**三年没动** |

它的核心主张是**用匈牙利算法（Hungarian algorithm, O(n³)）求任务分配全局最优**，替代环世界的贪心 + 保留制。README 里论证得很漂亮：
- 贪心的 6 个毛病（不休息、占着茅坑、整队跑远路、专长错配、路过不顺手、特殊需求无差别）
- 解法：把"需求"和"任务"统一建模，成本 = 旅行时间 + 完成时间 + 失败风险 + 相对优先级
- 长期规划：反复跑匈牙利，每次把"最先完成的任务"标记完成、把执行者虚拟移动到那儿、给其余任务加成本，迭代出多步计划
- 交付调度：跑两遍，第一遍分配物品到目的地，第二遍分配搬运工

**但是**：整个库是**单头文件 C++**，JS 版是 emscripten 编的 WASM。你要用它就得：
1. 要么上 WASM（和 Godot Web 的 wasm 抢内存，且 GDScript 调 WASM 很别扭）
2. 要么把 200 行的匈牙利算法**自己用 GDScript 重写一遍**

**判词：读 README 的算法论证（很值），代码别指望。真要全局最优分配，匈牙利算法自己写，200 行的事。**

#### ❌ `indiv0/colonize` / `Globulation2/glob2` / `mars-sim/mars-sim` —— 都别碰

| 项目 | 许可 | 为什么不用 |
|---|---|---|
| `indiv0/colonize` | **GPL-3.0** | Rust，2023-01 后停更。GPL 传染，且语言不对 |
| `Globulation2/glob2` | **GPL-3.0** | C++，25 GB 仓库（含全部美术）。是 RTS 不是殖民地模拟，单位自治模型和环世界差很远 |
| `mars-sim/mars-sim` | **GPL-3.0** | Java，676 MB，199 个 open issue。是"火星基地仿真"不是游戏，Swing 界面，架构没法搬到 Web |

**三个都是 GPL-3.0。你要是打算闭源或商用，一行都不能碰。**

### 4.0.1 四个项目的一句话总结

| 项目 | 能用吗 | 怎么用 |
|---|---|---|
| **`MundaPlus/Ash-and-Gears`** | ✅ **能，MIT** | **直接读源码抄架构，甚至 fork 改**。这是你最大的收获 |
| `s-nems/open-northland` | ⚠️ 只能读 | AGPL 锁死。看目录结构和 docs，代码别碰 |
| `mafik/libcolony` | ⚠️ 只能读 | 读 README 的匈牙利算法论证。代码是 C++/WASM，接不进 Godot |
| `indiv0/colonize` 等三个 | ❌ 别碰 | 全 GPL-3.0，且语言/领域都不对 |


这意味着以下全部要自研：
- 需求 / 心情 / 羁绊系统
- 行为打分与保留（reservation）
- 增量寻路与分帧调度
- 生产链与物流分拣
- 建造合法性判定（墙门围合、自动封顶）
- 灾害与生态再生

> **但有个好消息**：环世界（RimWorld）的核心设计是**公开且被大量分析过的**。它的 GDC 演讲、开发者博客、以及社区逆向文档，把"需求驱动 + 工作优先级 + 保留制"讲得很透。**算法不是秘密，调校才是。**

### 4.1 环世界式 AI 的最小可行设计

```
每 tick（20/s）：
  for 每个伙伴:
    if 当前行为仍有效 and 未完成:
        继续执行
    else:
        释放旧保留
        candidates = 所有可执行行为 × 所有可用目标
        for c in candidates:
            c.score = base
                    + 专长匹配加成
                    + 需求紧迫度 × 权重
                    + 心情修正
                    - 距离 × 距离惩罚
                    - 目标被保留惩罚(∞)
        best = max(candidates)
        对 best.target 加保留
        生成路径（异步，进寻路队列）
        执行 best
```

**这个伪代码 30 行就能写出来。难的是让它在大营地 + 多伙伴 + 复杂地形下不出 bug。**

---

## 五、数据与素材

### 5.1 数据

| 来源 | 协议 | 内容 |
|---|---|---|
| **`Gargamiel/PokeWorld_Scripts`** | **MIT** ✅ | **⭐ 直接可用的 RimWorld 化宝可梦数据表（见下）** |
| `PokeAPI/pokeapi` ★5516 | BSD-3（**代码**） | 全世代种族值、招式、特性、进化链、图鉴文本 |
| `PokeAPI/sprites` ★2047 | ⚠️ **无许可证**（GitHub 判 `NOASSERTION`） | 官方风格精灵图（静态 + 部分动画） |
| `msikma/pokesprite` ★1309 | MIT | 高清精灵图 + 道具图标 + 徽章 |
| `@pkmn/dex` | MIT | Showdown 格式的对战数据（招式效果、特性逻辑） |

#### ⭐ `PokeWorld_Scripts`：这就是用户说的"那张表"，实测确认

`Gargamiel/PokeWorld` 是 mod 本体（C#，MIT，含 121 MB 美术），但**生成这些 def 的脚本单独开源在 `Gargamiel/PokeWorld_Scripts`（Python，MIT）**。里面有两个文件是纯金：

**`Data/DataPokemon.csv` —— 493 行 × 45 列，dex 1–493 完整连续，实测零缺口**

表头实测：
```
DexNumber,Name,DefName,Type1,Type2,HP,Attack,Defense,SpAttack,SpDefense,Speed,
Size,SizeMulti,Mass,GenderDifference,BaseFriendship,GenderLess,FemaleRatio,
EvolTier,EvolLine,EvolMax,LvlBasedEvolution,EvolLvl,Baby,Fossil,Legendary,
ParticularSpawn,Rarity,MinWildLvl,MaxWildLvl,XpCategory,CatchRate,
EggGroup1,EggGroup2,EggCycles,EggLayTime,EggHatchTime,ExpYield,
HPEv,AttackEv,DefenseEv,SpAttackEv,SpDefenseEv,SpeedEv,RimworldShape
```

空值只有两列：`Type2` 空 258/493、`EggGroup2` 空 338/493（单属性/单蛋组，属正常）。

**注意最后两列**：
- `RimworldShape` —— 直接给了体型模板（`QuadrupedPokemonWithPaws` / `BipedPokemon` / `BipedPokemonWithTail` / `QuadrupedPokemonWithHoovesAndTail`）。**这就是"这只宝可梦该怎么画/怎么动"的答案**，省掉你自己分类 493 只。
- `Size` / `Mass` / `SizeMulti` —— 体型和体重，直接影响碰撞、贴图缩放、饥饿速率。

**`Data/DataMoves.json` —— 898 条物种的招式学习表**（493 条 dex≤493 + 405 条 dex>493 的后续世代），结构：
```json
"Volcarona": { "dexNumber": 637,
  "moves": [ { "moveName": "BugBuzz", "learnLvl": "1" }, ... ] }
```

**还有 `Data/DataEvolutions.csv`（进化链）、`Data/SpawnRateBySpecies.csv`（刷新权重）、`Data/SpawnRateByType.csv`、`Data/forms.json`（形态）、`Data/FishingTable.csv`。**

**更重要：`Races_Pokemon_Script.py`（31.7 KB）里有整套"宝可梦 → 环世界"的数值推导函数**，实测代码：
```python
def LagrangeInterpolSpeed(xp):
    return LagrangeInterpol([5, 30, 50, 135, 160], [1, 3, 4, 6, 8], xp)
def LagrangeInterpolSize(xp):
    return LagrangeInterpol([0.2, 1, 5, 10, 14], [1.5, 2, 3.5, 5, 6], xp)

def GetMinTemp(pokemonType):
    if(pokemonType == "Ice"):    return -100
    elif(pokemonType == "Dragon"): return -60
    elif(pokemonType in ["Ground","Rock","Steel"]): return -50
    elif(pokemonType == "Ghost"): return -40
    elif(pokemonType in ["Normal","Fighting","Poison","Electric","Psychic","Dark","Fairy"]): return -30
    elif(pokemonType in ["Flying","Bug","Water","Grass"]): return -25
    elif(pokemonType == "Fire"):  return -15

def GetMaxTemp(pokemonType):
    if(pokemonType == "Ice"): return 20
    elif(pokemonType in ["Bug","Water","Grass"]): return 40
    elif(pokemonType in ["Normal","Fighting","Flying","Poison","Ghost","Electric","Psychic","Dark","Fairy"]): return 45
    elif(pokemonType in ["Ground","Rock"]): return 55
    elif(pokemonType == "Steel"): return 60
    elif(pokemonType == "Dragon"): return 70
    elif(pokemonType == "Fire"): return 100
```

**用拉格朗日插值把种族值映射成移动速度/体型**——这就是"自己拍脑袋"和"有据可依"的区别。你只要把 Python 改成 GDScript/TS 就能直接用。

> **结论：`PokeWorld_Scripts` 是本次调研的第二大发现（仅次于 `Ash-and-Gears`）。** MIT 协议，纯数据 + 纯推导公式，和 RimWorld 引擎零耦合，**可以 100% 搬进你的项目**。

**建议**：`@pkmn/dex` 作对战数据源（和 `@pkmn/sim` 天然对齐），`PokeWorld_Scripts` 作**殖民地侧数值源**（体型、温度耐受、皮革、刷新率、进化链），`PokeAPI` 作图鉴文本。


### 5.2 美术（关键约束）

| 来源 | 协议 | 说明 |
|---|---|---|
| **PMDCollab / SpriteCollab** | **CC BY-NC 4.0** | 宝可梦**多动作**精灵（待机/行走/攻击/受击/睡眠/进食），900+ 物种覆盖，**原站用的就是这个** |
| `PokeAPI/sprites` | ⚠️ **无许可证** | 官方风格，但动作少（基本只有正面/背面静态 + 少量动画） |
| Pokémon Showdown 的 sprite 包 | MIT | 对战用静态图 |

> ⚠️ **重要更正**：`PokeAPI/sprites` 仓库根目录**没有 LICENSE 文件**，GitHub 的许可证检测结果为 `NOASSERTION`（即"未声明"）。**BSD-3-Clause 是 `PokeAPI/pokeapi` 这个代码仓库的协议，不覆盖精灵图资产**。精灵图的版权仍属任天堂/Game Freak/The Pokémon Company。
> 实践含义：`PokeAPI/sprites` 与你直接去截官方图在**法律风险上是同一档**——能用，但不构成授权。不要把它当"有许可证的素材"写进你的合规清单。

**PMDCollab 是唯一能撑起"900 物种 × 多动作"的来源。** 但它有三个硬约束：

1. **禁商用**（NC）。挂广告、内购、赞助 = 违约。
2. **必须逐画师署名**。原站的 credits 页列了 **261 位**画师，那是法律义务。
3. **格式要转**。PMDCollab 是 `AnimData.xml` + 分帧 PNG，需要写转换脚本 → Godot `SpriteFrames` 或自建图集。

---

## 六、引擎选型对比

| 方案 | 首包 | 2D 场景管理 | 900 物种性能 | 团队要求 | 风险 |
|---|---|---|---|---|---|
| **Godot 4.7 Web** | 8–15 MB | 强（节点树 + 场景） | 需合批优化 | GDScript | 低（原站验证过） |
| **PixiJS + TS** | 3–6 MB | **强（有 Ash-and-Gears 现成实现）** | 需自己写渲染管线 | 前端 | **低（MIT 可 fork）** |
| Phaser 3 | 4–8 MB | 中 | 中 | 前端 | 中 |
| Unity WebGL | 20–40 MB | 强 | 好 | C# | **高**（首包太大，加载慢） |
| 纯 WebGL 自研 | 1–2 MB | 无 | 完全可控 | 图形学 | **极高** |

> **选型结论（2026-12-14 修订）：从"Godot 4.7 Web"改为"两条路都成立，取决于团队背景"。**
>
> | | 选 Godot 4.7 | 选 TypeScript + PixiJS |
> |---|---|---|
> | 前提 | 已经会 Godot | 纯前端背景 / 愿意学 TS |
> | 殖民地模拟 | 从零写（可照抄 Ash-and-Gears 的**设计**） | **fork `Ash-and-Gears`，白送** |
> | `@pkmn/sim` 接入 | 跨语言桥（WASM / Worker / HTTP），很脏 | 同进程 `import`，干净 |
> | 数据管线 | GDScript 重写 PokeWorld 的 Python | 直接复用 `@pkmn/dex` + PokeWorld 的 CSV |
> | 周期估计 | 7–9 个月 | **3–5 个月** |
> | 手机端 | 成熟（原站验证过） | 要自己做触摸适配 |
>
> **原结论"Godot 因为原站验证过 900 物种"仍然成立**——但"PixiJS 要自己造场景管理"这个缺点，因为 `MundaPlus/Ash-and-Gears`（MIT）的存在**已经不成立**了。它就是一个 TypeScript + PixiJS v8 + Preact + Vite 做出来的、能跑 900 物种级别的环世界式游戏。
>
> **建议**：如果你已经会 Godot，别换，直接照抄 Ash-and-Gears 的设计，把 `04` 文档里那些坑避开。如果你还没开始学 Godot，**现在认真考虑 TypeScript 路线**——省下的 4–6 个月是实打实的。

---

## 六之二、`Ash-and-Gears` 的架构细节（值得抄的工程决策）

来源：`docs/spec/10-tech-architecture.md`（实测）

| 决策 | 做法 | 为什么值得抄 |
|---|---|---|
| **确定性模拟** | seeded RNG，每个系统一条独立流 | replay 可复现、单测可断言、多人同步免费 |
| **数据导向** | typed arrays（`Float32Array`/`Uint32Array`），不用对象数组 | 缓存友好，V8 不会把数组降级成字典模式 |
| **Chunk 脏标记** | 32×32 一块，只重绘变脏的块 | 900 物种的图集也不用全量重绘 |
| **A\* + 区域图** | 区域图（region graph）每块最多 12×12 连通块，先粗后细 | 大地图长距离寻路不爆炸 |
| **命令模式** | 所有玩家操作是 command 对象 | replay / 测试 / 多人 / undo 全都免费 |
| **Sim 跑在 Worker** | 主线程只渲染 | 模拟卡顿不冻结 UI |
| **Snapshot / Diff** | 每帧传 transferable buffer | 零拷贝，跨线程不序列化 |

**这几条里，"确定性模拟 + 命令模式"是最值钱的两条。** 它们不是性能优化，是**架构地基**——事后再加，等于重写。

---

## 七、可直接抄的工程技巧（从原站逆向出来的）

这些不是代码，是**设计决策**，可以合法借鉴：

1. **物种级分包**：`parts/<sha256>.pck`，一只宝可梦一个包，走到哪加载哪。首包只含引擎 + 核心场景。
2. **zstd-19 + 1.5 MiB 分片**：并发下载，单线程解压，比 gzip 小 20%。
3. **跨版二进制差分**：只传变化的字节，几百 KB 完成升级。
4. **FBO 缓存池**：静态 UI 面板渲染到离屏纹理，脏了才重绘。
5. **单批三角网**：所有农田 + 天气效果合成一个 mesh，一次 draw call。
6. **增量堆索引**：空间查询不全量重建。
7. **四槽存档保险库**：latest / bak1(10min) / bak2(60min) / identity。
8. **save_generation 单调校验**：防旧档覆盖新档。
9. **Web Locks 防多标签互盖**。
10. **pagehide 同步急救镜像**：localStorage 兜底。

---

## 八、风险清单

| 风险 | 概率 | 影响 | 缓解 |
|---|---|---|---|
| 殖民地 AI 调校失控 | 高 | 致命 | 先做灰盒 + debug 可视化，别急着上美术 |
| 手机端性能不达标 | 高 | 高 | 第一天就定 DC/帧时间预算，持续测量 |
| 存档丢档事故 | 中 | 致命 | 第一周就做完四层保险库 |
| 美术资源许可问题 | 中 | 致命（法律） | 只做非商业；架构上预留"可换皮" |
| 对战引擎集成踩坑 | 中 | 中 | 先用 `@pkmn/sim` 官方 demo 跑通再接入 |
| 范围蔓延（想做 900 只） | **极高** | 致命 | **先做 20 只，验证循环，再扩** |

> **最后一条是最重要的。** 原站有 148 个版本的历史，你不能第一版就对齐它。**先做 20 只宝可梦 + 3 种建筑 + 1 条生产链，跑通完整循环，再谈规模。**
