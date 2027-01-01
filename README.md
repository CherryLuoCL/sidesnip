# Sidesnip

<img src="docs/img/icon.png" width="96" alt="Sidesnip 图标">

按一下鼠标侧键，或按键盘快捷键，就能截图。可以标注，也能向上向下滚动，拼成一张长图。支持 Mac 和 Windows（测试版），免费，不联网。

**[官网](https://cherryluocl.github.io/sidesnip/)** · **[下载](https://github.com/CherryLuoCL/sidesnip/releases/latest)**

![Sidesnip 的截图界面](docs/img/hero.jpg)

## 使用

| 操作 | Mac | Windows |
|---|---|---|
| 开始截图，再按一次完成并复制 | 前侧键或 ⌃⇧A | 前侧键或 Ctrl+Shift+A |
| 保存成文件 | ⌘S | Ctrl+S |
| 撤销 | ⌘Z | Ctrl+Z |
| 退出 | Esc | Esc |

选好区域后点工具栏里的“长截图”，再滚动页面，就能截长图。按键可以在菜单栏图标（Mac）或托盘图标（Windows）里更换。

## 系统要求

- **Mac**：macOS 14 或更新，M 系列芯片。没有经过苹果公证，第一次打开被拦下时，到“系统设置 → 隐私与安全性”里点“仍要打开”。需要“屏幕录制”权限；使用侧键还需要“辅助功能”权限。
- **Windows（测试版）**：64 位 Windows 10 或 11。这一版还没有经过充分试用，遇到问题请到 [Issues](https://github.com/CherryLuoCL/sidesnip/issues) 反馈。没有数字签名，出现提示时点“更多信息 → 仍要运行”。

## 自己编译

- **Mac**（`mac/`，Swift）：安装 Xcode 命令行工具后运行 `./build.sh`，测试用 `./build.sh test`。
- **Windows**（`windows/`，C#）：运行 `powershell -ExecutionPolicy Bypass -File build.ps1`，加 `-Tests` 运行测试。用的是 Windows 自带的编译器。
- **官网**在 `docs/`，图片用 `site-tools/make.sh` 生成。

## 许可

[MIT](LICENSE)
