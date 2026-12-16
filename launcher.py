#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ColonyCamp 启动器。

双击 `启动器.bat`（或 `python launcher.py`）打开。做四件事：

1. **一键启动游戏** —— 找 Godot、找工程、带参数跑。
2. **一键导入数据表** —— 跑 `export_data.py`，把 `物种导入表.xlsx` 变成
   游戏读的 json。改完表点一下、再进游戏，就是新数据。
3. **一键处理立绘** —— 跑 `import_art.py`，把 `art/species/_src/<编号>.png`
   抠图、缩放、生成立绘和世界贴图。
4. **存档管理** —— 看存档、备份、删档、打开存档目录。

## 为什么是 Tkinter

不引第三方 GUI 依赖。玩家机器上只要有 Python（装了 openpyxl/Pillow，
数据管线本来就需要）就能跑。打包成 exe 也简单。

## 子进程怎么跑

所有重活都是 `subprocess` 调 `tools/pipeline/*.py`，**不在这里重写一遍逻辑**。
好处是：命令行能跑通的东西，启动器一定也能跑通；出问题时能直接把命令行
抄给 AI 或贴到 issue 里。
"""
from __future__ import annotations

import json
import os
import queue
import shutil
import subprocess
import sys
import threading
import time
import traceback
from pathlib import Path

# tkinter 单独保护：有些精简版 Python 没带 tk，导入就炸。
# 这时连 main() 都跑不到，用户只看到窗口一闪。见 main() 里的处理。
try:
    import tkinter as tk
    from tkinter import filedialog, messagebox, ttk
    _TK_ERROR = None
except Exception as _e:                                    # noqa: BLE001
    tk = None                                             # type: ignore[assignment]
    filedialog = messagebox = ttk = None                  # type: ignore[assignment]
    _TK_ERROR = _e


def _fix_stdio() -> None:
    """启动器自己的 stdout/stderr 也要能打中文和 emoji。

    为什么需要：双击 `启动器.bat` 时 cmd 用系统代码页（这台机器 936/GBK），
    `print()` 一个 GBK 里没有的字符（比如 ⚠️）就抛 UnicodeEncodeError ——
    而这条 print 往往正是在报错路径上，等于「报错的时候又炸一次」。
    子进程那边由 `child_env()` 保证，这里管启动器自己。

    **两件事必须一起做，顺序不能反**：先把控制台代码页切到 65001，再把流改成
    UTF-8。只改流不改代码页的话，UTF-8 字节会被 936 控制台按 GBK 解码，
    中文全变乱码 —— 比原来更糟。

    这段逻辑和 `game/tools/pipeline/common.py` 里的 `ensure_utf8_stdio()` 是同一套。
    故意**复制**而不是 import：启动器是「管线坏了也能用」的救火工具，
    不能因为 common.py 有语法错就整个打不开。
    """
    cp_ok = False
    if os.name == "nt":
        try:
            import ctypes
            k32 = ctypes.windll.kernel32                  # type: ignore[attr-defined]
            old = k32.GetConsoleOutputCP()
            cp_ok = bool(k32.SetConsoleOutputCP(65001))
            k32.SetConsoleCP(65001)
            if cp_ok and old and old != 65001:
                import atexit

                def _restore() -> None:
                    for s in (sys.stdout, sys.stderr):
                        try:
                            if s is not None:
                                s.flush()
                        except Exception:                  # noqa: BLE001
                            pass
                    try:
                        k32.SetConsoleOutputCP(old)
                        k32.SetConsoleCP(old)
                    except Exception:                      # noqa: BLE001
                        pass

                atexit.register(_restore)
        except Exception:                                  # noqa: BLE001
            cp_ok = False

    for stream in (sys.stdout, sys.stderr):
        if stream is None:                                 # pythonw.exe
            continue
        try:
            if (not stream.isatty()) or cp_ok:
                stream.reconfigure(encoding="utf-8", errors="replace")   # type: ignore[union-attr]
            else:
                # 代码页切不动：别硬写 UTF-8，只让 emoji 退化成 '?'
                stream.reconfigure(errors="replace")                     # type: ignore[union-attr]
        except Exception:                                  # noqa: BLE001
            pass


_fix_stdio()


# 启动器自己的崩溃日志。双击启动时控制台窗口可能来不及看，
# 出问题让用户把这个文件发过来就行。
ERROR_LOG = Path(__file__).resolve().parent / "launcher_error.log"

# ---------------------------------------------------------------- 路径

ROOT = Path(__file__).resolve().parent
GAME = ROOT / "game"
PIPELINE = GAME / "tools" / "pipeline"
XLSX = GAME / "物种导入表.xlsx"
SPECIES_JSON = GAME / "data" / "species.json"
MANIFEST_JSON = GAME / "data" / "species_manifest.json"
ART = GAME / "art" / "species"
SRC_ART = ART / "_src"
SAVE_DIR = Path(os.environ.get("APPDATA", "")) / "Godot" / "app_userdata" / "ColonyCamp" / "saves"

# Godot 可能的安装位置。找不到就让用户自己选，并记在 launcher_config.json。
GODOT_GUESSES = [
    r"C:\Users\Lenovo\AppData\Local\Programs\Godot-4.8\Godot_v4.8-stable_win64_console.exe",
    r"C:\Users\Lenovo\AppData\Local\Programs\Godot-4.8\Godot_v4.8-stable_win64.exe",
    r"C:\Program Files\Godot\Godot_v4.8-stable_win64.exe",
]
CONFIG = ROOT / "launcher_config.json"


def load_config() -> dict:
    try:
        return json.loads(CONFIG.read_text(encoding="utf-8"))
    except Exception:
        return {}


def save_config(cfg: dict) -> None:
    try:
        CONFIG.write_text(json.dumps(cfg, ensure_ascii=False, indent=1), encoding="utf-8")
    except Exception:
        pass


def find_godot() -> str:
    """按「配置 → 常见位置 → PATH」的顺序找 Godot。找不到返回空串。"""
    cfg = load_config()
    p = cfg.get("godot", "")
    if p and Path(p).exists():
        return p
    for cand in GODOT_GUESSES:
        if Path(cand).exists():
            return cand
    for name in ("godot", "godot4", "Godot"):
        w = shutil.which(name)
        if w:
            return w
    return ""


# ---------------------------------------------------------------- 子进程

def child_env() -> dict[str, str]:
    """给子进程的环境变量：强制 UTF-8，跟 common.ensure_utf8_stdio() 是两道保险。

    为什么两道都要：
      - `PYTHONIOENCODING` 让**任何** Python 子进程（哪怕它没 import common）都用
        UTF-8 编码 stdout，不会再出现 `'gbk' codec can't encode '\\u2705'`；
      - `PYTHONUTF8=1` 顺便把 open() 的默认编码也变成 UTF-8，读中文路径的表格不会翻车。

    只管这两个键，其余环境原样继承 —— 不要整体替换 os.environ，那会丢掉 PATH
    之类 Godot 需要的东西。
    """
    env = os.environ.copy()
    env["PYTHONIOENCODING"] = "utf-8"
    env["PYTHONUTF8"] = "1"
    env["PYTHONUNBUFFERED"] = "1"
    return env


def run_py(args: list[str], on_line, cwd: Path | None = None) -> int:
    """跑一个 python 脚本，逐行把输出喂给 on_line。返回退出码。

    用 `-u` 关掉缓冲，否则日志要等进程结束才一次性冒出来，看起来像卡死。
    """
    cmd = [sys.executable, "-u", *args]
    on_line(f"$ {' '.join(cmd)}\n")
    try:
        proc = subprocess.Popen(
            cmd, cwd=str(cwd or ROOT), env=child_env(),
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, encoding="utf-8", errors="replace", bufsize=1,
            creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0,
        )
    except Exception as e:
        on_line(f"[启动失败] {e}\n")
        return -1
    assert proc.stdout is not None
    for line in proc.stdout:
        on_line(line)
    proc.wait()
    return proc.returncode


# ---------------------------------------------------------------- 主窗口

# tk 加载失败时给一个占位基类，让本文件仍能被 import（语法检查、--help、
# 以及 main() 里那条友好的报错路径都能走到），而不是在 import 阶段就炸。
_Base = tk.Tk if tk is not None else object


class Launcher(_Base):                                        # type: ignore[misc,valid-type]
    def __init__(self) -> None:
        super().__init__()
        self.title("ColonyCamp 启动器")
        self.geometry("980x720")
        self.minsize(820, 600)

        self.godot = find_godot()
        # 自动找到的路径也记下来：下次启动少一次文件系统探测，
        # 也方便用户直接改 launcher_config.json 换成别的引擎版本。
        if self.godot and load_config().get("godot") != self.godot:
            cfg = load_config()
            cfg["godot"] = self.godot
            save_config(cfg)
        self.busy = False
        # 子线程往这里丢日志，主线程用 after 定时抽干。
        # 不直接在线程里调 tk：Tk 不是线程安全的，`self.after` 从别的线程调
        # 在部分平台上会直接抛 "main thread is not in main loop"。
        self._logq: queue.Queue = queue.Queue()
        self._finishq: queue.Queue = queue.Queue()
        self._build()
        self.after(40, self._drain_logq)

    # ------------------------------------------------------------ 布局

    def _build(self) -> None:
        style = ttk.Style(self)
        try:
            style.theme_use("vista")
        except tk.TclError:
            pass

        top = ttk.Frame(self, padding=(12, 10))
        top.pack(fill="x")

        ttk.Label(top, text="ColonyCamp", font=("Microsoft YaHei UI", 16, "bold")).pack(side="left")
        ttk.Label(top, text="  殖民地 · 宝可梦营地", foreground="#666").pack(side="left", padx=(4, 0))
        ttk.Label(top, text="v2.0", foreground="#8a7a5c").pack(side="right")

        self.godot_var = tk.StringVar(value=self.godot or "（未找到 Godot，请点右侧「选择 Godot」）")
        gf = ttk.Frame(self, padding=(12, 0))
        gf.pack(fill="x")
        ttk.Label(gf, text="Godot：").pack(side="left")
        ttk.Entry(gf, textvariable=self.godot_var, state="readonly").pack(
            side="left", fill="x", expand=True, padx=(2, 6))
        ttk.Button(gf, text="选择 Godot", command=self.pick_godot).pack(side="left")

        # --- 按钮区 ---
        btns = ttk.LabelFrame(self, text="操作", padding=10)
        btns.pack(fill="x", padx=12, pady=(10, 6))

        row1 = ttk.Frame(btns)
        row1.pack(fill="x")
        self.btn_play = ttk.Button(row1, text="▶  启动游戏", command=self.play, width=18)
        self.btn_play.pack(side="left", padx=(0, 6))
        self.btn_new = ttk.Button(row1, text="🆕  新开局", command=self.play_new, width=14)
        self.btn_new.pack(side="left", padx=(0, 6))
        ttk.Button(row1, text="🧪  自检", command=self.selftest, width=12).pack(side="left", padx=(0, 6))
        ttk.Button(row1, text="📂  工程目录", command=lambda: self.open_path(GAME), width=13).pack(side="left")

        row2 = ttk.Frame(btns)
        row2.pack(fill="x", pady=(8, 0))
        self.btn_data = ttk.Button(row2, text="📊  导入数据表", command=self.import_data, width=18)
        self.btn_data.pack(side="left", padx=(0, 6))
        ttk.Button(row2, text="✏️  打开表格", command=self.open_xlsx, width=12).pack(side="left", padx=(0, 6))
        self.btn_art = ttk.Button(row2, text="🖼️  处理立绘", command=self.import_art, width=14)
        self.btn_art.pack(side="left", padx=(0, 6))
        ttk.Button(row2, text="🎨  立绘目录", command=lambda: self.open_path(ART), width=12).pack(side="left")

        row3 = ttk.Frame(btns)
        row3.pack(fill="x", pady=(8, 0))
        ttk.Button(row3, text="💾  存档目录", command=lambda: self.open_path(SAVE_DIR), width=18).pack(side="left", padx=(0, 6))
        ttk.Button(row3, text="🗂️  存档列表", command=self.refresh_saves, width=12).pack(side="left", padx=(0, 6))
        ttk.Button(row3, text="♻️  重扫资源", command=self.rescan, width=12).pack(side="left", padx=(0, 6))
        ttk.Button(row3, text="🔍  验证读档", command=self.verify_save, width=12).pack(side="left", padx=(0, 6))
        ttk.Button(row3, text="ℹ️  关于", command=self.about, width=10).pack(side="left")

        # --- 状态条 ---
        self.status_var = tk.StringVar(value="就绪")
        sb = ttk.Frame(self, padding=(12, 2))
        sb.pack(fill="x")
        ttk.Label(sb, textvariable=self.status_var, foreground="#2a6").pack(side="left")
        self.prog = ttk.Progressbar(sb, mode="indeterminate", length=120)
        self.prog.pack(side="right")

        # --- 下方：左日志 / 右存档 ---
        panes = ttk.PanedWindow(self, orient="horizontal")
        panes.pack(fill="both", expand=True, padx=12, pady=(6, 12))

        left = ttk.LabelFrame(panes, text="输出", padding=4)
        self.log = tk.Text(left, wrap="word", font=("Consolas", 9), state="disabled",
                           bg="#1e1e1e", fg="#d4d4d4", insertbackground="#fff")
        lscroll = ttk.Scrollbar(left, orient="vertical", command=self.log.yview)
        self.log.configure(yscrollcommand=lscroll.set)
        self.log.pack(side="left", fill="both", expand=True)
        lscroll.pack(side="right", fill="y")
        # 日志着色：错误红、成功绿、警告黄
        self.log.tag_configure("err", foreground="#f48771")
        self.log.tag_configure("ok", foreground="#89d185")
        self.log.tag_configure("warn", foreground="#dcdcaa")
        panes.add(left, weight=3)

        right = ttk.LabelFrame(panes, text="存档", padding=4)
        self.save_list = tk.Listbox(right, font=("Microsoft YaHei UI", 9))
        sscroll = ttk.Scrollbar(right, orient="vertical", command=self.save_list.yview)
        self.save_list.configure(yscrollcommand=sscroll.set)
        self.save_list.pack(side="left", fill="both", expand=True)
        sscroll.pack(side="right", fill="y")
        self.save_list.bind("<Double-Button-1>", lambda e: self.open_path(SAVE_DIR))
        panes.add(right, weight=2)

        self.protocol("WM_DELETE_WINDOW", self._on_close)
        self.after(200, self.refresh_saves)
        self.after(300, self._first_hint)

    # ------------------------------------------------------------ 日志

    def _first_hint(self) -> None:
        self.say("欢迎。改完表格点「导入数据表」，再点「启动游戏」即可。\n")
        if not self.godot:
            self.say("⚠️ 没找到 Godot。点「选择 Godot」指定可执行文件。\n", "warn")
        if not XLSX.exists():
            self.say(f"⚠️ 找不到数据表：{XLSX}\n", "warn")

    def say(self, text: str, tag: str | None = None) -> None:
        """线程安全地追加日志。子进程线程也会调这个。"""
        self._logq.put((text, tag))

    def _drain_logq(self) -> None:
        """主线程专用：把队列里的日志一次性刷进 Text。"""
        try:
            batch: list[tuple[str, str | None]] = []
            while True:
                try:
                    batch.append(self._logq.get_nowait())
                except queue.Empty:
                    break
            if batch:
                self.log.configure(state="normal")
                for text, tag in batch:
                    if tag:
                        self.log.insert("end", text, tag)
                    else:
                        # 按内容猜颜色，省得每个调用点都判断
                        if ("❌" in text) or ("ERROR" in text) or ("Traceback" in text) or ("[FAIL]" in text):
                            self.log.insert("end", text, "err")
                        elif ("✅" in text) or ("[OK]" in text) or ("全部通过" in text):
                            self.log.insert("end", text, "ok")
                        elif ("⚠️" in text) or ("WARN" in text) or ("警告" in text):
                            self.log.insert("end", text, "warn")
                        else:
                            self.log.insert("end", text)
                self.log.see("end")
                self.log.configure(state="disabled")
            # 收尾也在这里做，保证所有 Tk 调用都在主线程
            while True:
                try:
                    title, rc, dt = self._finishq.get_nowait()
                except queue.Empty:
                    break
                self._set_busy(False)
                ok = (rc == 0)
                self.set_status(f"{title}：{'完成' if ok else '失败'}（{dt:.1f}s，退出码 {rc}）")
                self.log.configure(state="normal")
                self.log.insert(
                    "end",
                    f"\n——— {title} {'完成' if ok else '失败'}，用时 {dt:.1f}s，退出码 {rc} ———\n",
                    "ok" if ok else "err")
                self.log.see("end")
                self.log.configure(state="disabled")
                if ok:
                    self.refresh_saves()
        finally:
            self.after(40, self._drain_logq)

    def clear_log(self) -> None:
        self.log.configure(state="normal")
        self.log.delete("1.0", "end")
        self.log.configure(state="disabled")

    def set_status(self, text: str) -> None:
        self.status_var.set(text)

    # ------------------------------------------------------------ 忙碌状态

    def _set_busy(self, busy: bool) -> None:
        self.busy = busy
        state = "disabled" if busy else "normal"
        for b in (self.btn_play, self.btn_new, self.btn_data, self.btn_art):
            b.configure(state=state)
        if busy:
            self.prog.start(12)
        else:
            self.prog.stop()

    def run_task(self, title: str, fn) -> None:
        """把 fn 丢到后台线程跑，期间禁用按钮、转圈。fn 自己负责调 self.say。"""
        if self.busy:
            messagebox.showinfo("等一下", "上一个任务还在跑。")
            return
        self._set_busy(True)
        self.set_status(title + "…")
        t0 = time.time()

        def wrap() -> None:
            rc = -1
            try:
                rc = fn()
            except Exception:
                self.say("\n[启动器异常]\n" + traceback.format_exc() + "\n", "err")
                rc = -1
            dt = time.time() - t0
            # 不在这里碰 Tk：把收尾动作也塞进队列，让主线程做。
            self._logq.put(("", None))
            self._finishq.put((title, rc, dt))
        threading.Thread(target=wrap, daemon=True).start()

    # ------------------------------------------------------------ 动作：游戏

    def pick_godot(self) -> None:
        p = filedialog.askopenfilename(
            title="选择 Godot 可执行文件",
            filetypes=[("Godot", "*.exe"), ("所有文件", "*.*")])
        if not p:
            return
        self.godot = p
        self.godot_var.set(p)
        cfg = load_config()
        cfg["godot"] = p
        save_config(cfg)
        self.say(f"已记住 Godot 路径：{p}\n", "ok")

    def _launch(self, extra: list[str]) -> None:
        if not self.godot:
            messagebox.showwarning("没找到 Godot", "请先点「选择 Godot」指定 Godot 可执行文件。")
            return
        if not (GAME / "project.godot").exists():
            messagebox.showerror("工程不存在", f"找不到 {GAME / 'project.godot'}")
            return
        cmd = [self.godot, "--path", str(GAME)]
        if extra:
            cmd += ["--", *extra]
        self.say(f"$ {' '.join(cmd)}\n")
        try:
            # 游戏是长驻进程，不能等它结束，否则界面会卡住
            subprocess.Popen(cmd, cwd=str(GAME))
        except Exception as e:
            messagebox.showerror("启动失败", str(e))
            return
        self.set_status("游戏已启动")

    def play(self) -> None:
        self._launch([])

    def play_new(self) -> None:
        if not messagebox.askyesno(
                "新开局",
                "会从头开始一局，并在 90 秒后自动存档覆盖 auto 槽。\n"
                "（旧存档会留一份 .bak，但建议先用「存档目录」备份。）\n\n确定吗？"):
            return
        self._launch(["--new"])

    def selftest(self) -> None:
        if not self.godot:
            messagebox.showwarning("没找到 Godot", "请先指定 Godot。")
            return

        def job() -> int:
            cmd = [self.godot, "--path", str(GAME), "--", "--selftest"]
            self.say(f"$ {' '.join(cmd)}\n")
            try:
                proc = subprocess.Popen(
                    cmd, cwd=str(GAME), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                    text=True, encoding="utf-8", errors="replace", bufsize=1,
                    creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0)
            except Exception as e:
                self.say(f"[启动失败] {e}\n")
                return -1
            assert proc.stdout is not None
            for line in proc.stdout:
                self.say(line)
            proc.wait()
            return proc.returncode

        self.clear_log()
        self.run_task("自检", job)

    # ------------------------------------------------------------ 动作：数据

    def open_xlsx(self) -> None:
        if not XLSX.exists():
            messagebox.showerror("找不到表格", str(XLSX))
            return
        try:
            os.startfile(str(XLSX))  # noqa: S606  Windows 专用
        except Exception as e:
            messagebox.showerror("打不开", str(e))

    def import_data(self) -> None:
        if not XLSX.exists():
            messagebox.showerror("找不到表格", f"{XLSX}\n请先放好数据表。")
            return

        def job() -> int:
            return run_py([str(PIPELINE / "export_data.py")], self.say)

        self.clear_log()
        self.run_task("导入数据表", job)

    def rescan(self) -> None:
        """重跑一次导出（不重新处理图），刷新 manifest。"""
        self.import_data()

    def verify_save(self) -> None:
        """用 `--report` 让游戏真的把存档读一遍，打印读到了什么。

        比在启动器里解析 json 可信：走的是游戏自己的 load_game 代码路径。
        """
        if not self.godot:
            messagebox.showwarning("没找到 Godot", "请先指定 Godot。")
            return

        def job() -> int:
            cmd = [self.godot, "--path", str(GAME), "--", "--report"]
            self.say(f"$ {' '.join(cmd)}\n")
            try:
                proc = subprocess.Popen(
                    cmd, cwd=str(GAME), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                    text=True, encoding="utf-8", errors="replace", bufsize=1,
                    creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0)
            except Exception as e:
                self.say(f"[启动失败] {e}\n")
                return -1
            assert proc.stdout is not None
            found = False
            for line in proc.stdout:
                if line.startswith("REPORT "):
                    found = True
                    self.say("读到：" + line[len("REPORT "):], "ok")
                else:
                    self.say(line)
            proc.wait()
            if not found:
                self.say("没拿到 REPORT 行，读档可能失败了。\n", "err")
                return 1
            return proc.returncode

        self.clear_log()
        self.run_task("验证读档", job)

    def import_art(self) -> None:
        SRC_ART.mkdir(parents=True, exist_ok=True)
        if not any(SRC_ART.glob("*.png")):
            messagebox.showinfo(
                "还没有原图",
                f"把原图按编号命名放进：\n{SRC_ART}\n\n"
                "例如 0003.png。然后回来点这个按钮。")
            self.open_path(SRC_ART)
            return

        def job() -> int:
            rc = run_py([str(PIPELINE / "import_art.py"), "--all"], self.say)
            if rc != 0:
                return rc
            self.say("\n处理完素材，接着刷新资源清单…\n")
            return run_py([str(PIPELINE / "export_data.py")], self.say)

        self.clear_log()
        self.run_task("处理立绘", job)

    # ------------------------------------------------------------ 存档

    def refresh_saves(self) -> None:
        self.save_list.delete(0, "end")
        if not SAVE_DIR.exists():
            self.save_list.insert("end", "（还没有存档）")
            return
        rows = sorted(SAVE_DIR.glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True)
        if not rows:
            self.save_list.insert("end", "（还没有存档）")
            return
        for p in rows:
            try:
                d = json.loads(p.read_text(encoding="utf-8"))
                g = d.get("game", {})
                day = g.get("day", "?")
                n = len(d.get("partners", []))
                when = d.get("saved_at", "")
                self.save_list.insert("end", f"{p.stem}  D{day}  {n}只  {when}")
            except Exception:
                self.save_list.insert("end", f"{p.stem}  (读取失败)")

    # ------------------------------------------------------------ 杂项

    def open_path(self, p: Path) -> None:
        if not p.exists():
            try:
                p.mkdir(parents=True, exist_ok=True)
            except Exception:
                messagebox.showinfo("不存在", str(p))
                return
        try:
            os.startfile(str(p))  # noqa: S606
        except Exception as e:
            messagebox.showerror("打不开", str(e))

    def about(self) -> None:
        n = 0
        try:
            n = len(json.loads(SPECIES_JSON.read_text(encoding="utf-8")).get("species", []))
        except Exception:
            pass
        messagebox.showinfo(
            "关于",
            f"ColonyCamp 启动器 v2.0\n\n"
            f"工程：{GAME}\n"
            f"数据表：{XLSX.name}\n"
            f"物种数：{n}\n"
            f"Godot：{self.godot or '未设置'}\n"
            f"存档：{SAVE_DIR}\n\n"
            f"Python {sys.version.split()[0]}",
        )

    def _on_close(self) -> None:
        if self.busy and not messagebox.askyesno("还在跑", "任务没结束，确定关掉？"):
            return
        self.destroy()


def main() -> int:
    if tk is None:
        msg = (
            "无法加载 tkinter，启动器打不开。\n\n"
            f"原因：{_TK_ERROR}\n\n"
            "解决办法：重新安装 Python 时勾选「tcl/tk and IDLE」，\n"
            "或者改用命令行运行游戏与工具（见 HANDOVER.md 第 1 节）。"
        )
        print(msg, file=sys.stderr)
        _write_error_log(msg)
        _popup_error("启动器无法启动", msg)
        return 1

    try:
        app = Launcher()
    except Exception:
        # GUI 起不来时至少让人看到原因（比如缺 tkinter）
        tb = traceback.format_exc()
        print("[启动器无法启动]", file=sys.stderr)
        print(tb, file=sys.stderr)
        _write_error_log(tb)
        _popup_error("启动器无法启动", f"详细原因已写入：\n{ERROR_LOG}\n\n{tb[-1200:]}")
        return 1

    app.mainloop()
    return 0


def _write_error_log(text: str) -> None:
    """把崩溃信息写到 launcher_error.log，双击启动时控制台可能看不到。"""
    try:
        stamp = time.strftime("%Y-%m-%d %H:%M:%S")
        with open(ERROR_LOG, "a", encoding="utf-8", newline="\n") as f:
            f.write(f"\n===== {stamp} =====\n{text}\n")
    except Exception:
        pass


def _popup_error(title: str, msg: str) -> None:
    """尽量弹一个系统对话框。tk 都加载不了时退化成 MessageBox（仅 Windows）。"""
    try:
        if tk is not None:
            r = tk.Tk()
            r.withdraw()
            messagebox.showerror(title, msg)
            r.destroy()
            return
    except Exception:
        pass
    try:                                   # Windows 原生兜底
        import ctypes
        ctypes.windll.user32.MessageBoxW(0, msg, title, 0x10)
    except Exception:
        pass


if __name__ == "__main__":
    raise SystemExit(main())
