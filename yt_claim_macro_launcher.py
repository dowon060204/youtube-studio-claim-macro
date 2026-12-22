import os
import subprocess
import sys
import tempfile
import threading
import tkinter as tk
from tkinter import messagebox, scrolledtext


def get_base_dir():
    if getattr(sys, "frozen", False):
        return os.path.dirname(sys.executable)
    return os.path.dirname(os.path.abspath(__file__))


def get_resource_path(filename):
    # exe 옆 파일 우선, 없으면 PyInstaller 번들(_MEIPASS) 내부 파일 사용
    local_path = os.path.join(get_base_dir(), filename)
    if os.path.exists(local_path):
        return local_path
    meipass = getattr(sys, "_MEIPASS", None)
    if meipass:
        bundled = os.path.join(meipass, filename)
        if os.path.exists(bundled):
            return bundled
    return local_path


class MacroApp:
    def __init__(self, root):
        self.root = root
        self.root.title("YouTube Studio 소유권 주장 매크로 (백그라운드 UIA)")
        self.root.geometry("500x380")
        self.root.minsize(460, 320)

        self.proc = None
        self.stop_file = None

        header = tk.Label(
            root,
            text="YouTube Studio 소유권 주장 자동 정리 (마우스 미사용)",
            font=("맑은 고딕", 11, "bold"),
        )
        header.pack(pady=(10, 4))

        self.stats_var = tk.StringVar(value="완료: 0  |  건너뜀: 0  |  실패: 0")
        tk.Label(root, textvariable=self.stats_var, fg="#1565c0", font=("맑은 고딕", 9, "bold")).pack(pady=(0, 6))

        btn_frame = tk.Frame(root)
        btn_frame.pack(pady=4)

        self.start_btn = tk.Button(
            btn_frame,
            text="시작 (백그라운드)",
            width=18,
            height=2,
            bg="#2e7d32",
            fg="white",
            font=("맑은 고딕", 9, "bold"),
            command=self.start_macro,
        )
        self.start_btn.grid(row=0, column=0, padx=5)

        self.stop_btn = tk.Button(
            btn_frame,
            text="중지",
            width=10,
            height=2,
            bg="#c62828",
            fg="white",
            font=("맑은 고딕", 9, "bold"),
            state=tk.DISABLED,
            command=self.stop_macro,
        )
        self.stop_btn.grid(row=0, column=1, padx=5)

        tk.Button(
            btn_frame,
            text="JS 스크립트 복사",
            width=15,
            height=2,
            font=("맑은 고딕", 9),
            command=self.copy_js,
        ).grid(row=0, column=2, padx=5)

        self.log_box = scrolledtext.ScrolledText(root, height=13, font=("Consolas", 9), state=tk.DISABLED)
        self.log_box.pack(fill=tk.BOTH, expand=True, padx=10, pady=(8, 10))

        self.append_log("대기 중: YouTube Studio '채널 콘텐츠' 탭이 열려 있으면 [시작]을 누르세요.")
        self.append_log("※ Windows UI Automation으로 마우스/키보드 입력을 빼앗지 않고 실행됩니다.")
        self.root.protocol("WM_DELETE_WINDOW", self.on_close)

    def append_log(self, line):
        def _do():
            self.log_box.configure(state=tk.NORMAL)
            self.log_box.insert(tk.END, line + "\n")
            self.log_box.see(tk.END)
            self.log_box.configure(state=tk.DISABLED)

        self.root.after(0, _do)

    def set_running(self, running):
        def _do():
            self.start_btn.configure(state=tk.DISABLED if running else tk.NORMAL)
            self.stop_btn.configure(state=tk.NORMAL if running else tk.DISABLED)

        self.root.after(0, _do)

    def copy_js(self):
        path = get_resource_path("youtube-studio-claim-macro.js")
        if not os.path.exists(path):
            messagebox.showerror("오류", f"파일을 찾을 수 없습니다:\n{path}")
            return
        with open(path, "r", encoding="utf-8") as f:
            js = f.read()
        self.root.clipboard_clear()
        self.root.clipboard_append(js)
        self.root.update()
        self.append_log("JS 스크립트 복사 완료! (브라우저 F12 → Console → Ctrl+V → Enter)")

    def start_macro(self):
        if self.proc and self.proc.poll() is None:
            return
        worker = get_resource_path("yt_claim_worker.ps1")
        if not os.path.exists(worker):
            messagebox.showerror("오류", f"워커 스크립트를 찾을 수 없습니다:\n{worker}")
            return

        fd, self.stop_file = tempfile.mkstemp(prefix="yt_claim_stop_", suffix=".flag")
        os.close(fd)
        os.remove(self.stop_file)

        self.stats_var.set("완료: 0  |  건너뜀: 0  |  실패: 0")
        self.set_running(True)

        creationflags = 0x08000000  # CREATE_NO_WINDOW
        startupinfo = subprocess.STARTUPINFO()
        startupinfo.dwFlags |= subprocess.STARTF_USESHOWWINDOW
        startupinfo.wShowWindow = 0  # SW_HIDE
        cmd = [
            "powershell.exe",
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            worker,
            "-StopFile",
            self.stop_file,
        ]
        try:
            self.proc = subprocess.Popen(
                cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                encoding="utf-8",
                errors="replace",
                creationflags=creationflags,
                startupinfo=startupinfo,
            )
        except Exception as e:
            self.set_running(False)
            messagebox.showerror("실행 오류", str(e))
            return

        threading.Thread(target=self._read_output, daemon=True).start()

    def _read_output(self):
        try:
            for raw in self.proc.stdout:
                line = raw.strip()
                if not line:
                    continue
                if line.startswith("STATS:"):
                    parts = line.split(":", 1)[1].strip().split(",")
                    if len(parts) == 3:
                        text = f"완료: {parts[0]}  |  건너뜀: {parts[1]}  |  실패: {parts[2]}"
                        self.root.after(0, lambda t=text: self.stats_var.set(t))
                else:
                    self.append_log(line)
        finally:
            if self.stop_file and os.path.exists(self.stop_file):
                try:
                    os.remove(self.stop_file)
                except OSError:
                    pass
            self.set_running(False)

    def stop_macro(self):
        if self.stop_file:
            try:
                with open(self.stop_file, "w", encoding="utf-8") as f:
                    f.write("stop")
                self.append_log("중지 요청 중...")
            except OSError:
                pass

    def on_close(self):
        self.stop_macro()
        self.root.destroy()


def main():
    root = tk.Tk()
    MacroApp(root)
    root.mainloop()


if __name__ == "__main__":
    main()
