# ColonyCamp v3.0.1 快速开始（Windows）

这是原 v3.0 的修订候选版。项目保留原有 Godot 玩法和 Excel/JSON 数据；已补齐五行占位图。Python 测试已通过，Godot 运行测试仍待在具备引擎的环境完成。

## 1. 安装与启动

1. 建议先备份原项目和 `%APPDATA%\Godot\app_userdata\ColonyCamp\saves`。将本包解压到新目录，不要覆盖唯一的旧版。
2. 本交付未重新分发原包中的字体二进制。可从你上传的原压缩包将 `game/art/fonts/` 下的两个 `.otf` 文件复制到本工程同一目录，确保原有中文效果。未复制时程序尝试使用系统中文字体。
3. 安装 Python 3.10+（勾选 PATH）。游戏本体不需要 Python，但启动器与数据管线需要。建议沿用你原项目使用的 Godot 4.8；`project.godot` 原有特性标记 4.4 未更改，未证明其他版本兼容。
4. 在工程根目录执行 `py -3 -m pip install -r requirements.txt`。双击 `启动器.bat`，选择自己的 Godot exe，再点启动。首次启动自动执行 headless 编辑器导入，重新生成 `.godot` 缓存。也可以先在 Godot 编辑器打开 `game/project.godot` 完成导入，再按 F6/F5（建议 F5）。

PowerShell 命令行（将 exe 路径替换为本机实际路径）：

```powershell
$godot = 'C:\你的目录\Godot.exe'
& $godot --headless --path .\game --editor --import
& $godot --path .\game
```

## 2. 一键测试

```powershell
py -3 tools/check_project.py --python-only
py -3 tools/check_project.py --godot "$godot" --require-engine
```

也可点击启动器中的「自检」。脚本会复制 game 到临时工程并使用独立测试存档路径；检查脚本导入、原有及新增游戏内自检、120 帧新场景冒烟测试。`--require-engine` 确保没有引擎时返回失败，而不是跳过。实际运行记录见 `docs/TEST-RESULTS-v3.0.1.txt`。

## 3. 添加正式立绘

- 原图：`game/art/species/_src/<编号>.png`，例如 `0002.png`。
- 启动器点「处理立绘」或运行 `py -3 game/tools/pipeline/import_art.py --all`；然后点「导入数据表」或执行 `py -3 game/tools/pipeline/export_data.py`。
- 重启游戏。世界贴图优先于正式立绘；没有任意正式图片时才用 `game/art/placeholders/` 中按属性配色的占位标记。占位资源不进入真实物种命名空间。
- 若修改 Excel，务必运行数据导出。重复编号、非法路径等致命错误会阻止覆盖旧 JSON。

## 4. 存档恢复

正常启动继续读取 `auto.json`；旧档无法加载时，新局使用 `recovery_<时间戳>`，不会覆盖坏档。可以在命令行重新打开恢复槽：

```powershell
& $godot --path .\game -- --slot=recovery_实际时间戳
```

在启动器存档目录中可查到槽名。不要直接删除 `.bak` 文件。新版暂不提供完整的槽位选择器，原启动器的主动新开局仍会在确认后写入 auto（未来版本档案将被拒绝覆盖）。

## 5. 发布/部署

本包是源工程，不是 Windows EXE 或 Web 发布包。请先通过引擎自检，再在编辑器安装与当前引擎版本匹配的 export templates，添加 Windows 或 Web 导出预设。非资源文件导出过滤器需要包含 `data/*.json`。在导出物中实际验证 JSON、字体、贴图、存档与操作；Web 平台尚未验证。原始文档中对外部素材授权和商业用途的限制仍应遵守，发布前核对所有第三方资源授权。
