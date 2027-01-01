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

选好区域后点工具栏里的“长截图”，再滚动页面，就能截长图。画好的方框、圆圈和箭头，在 Mac 版里可以再移动和改大小。

换按键：Mac 点菜单栏图标里的“设置…”，Windows 右键托盘图标。Mac 版第一次使用侧键，要先在设置里打开“鼠标侧键”。

## 系统要求

- **Mac**：macOS 14 或更新，M 系列芯片。没有经过苹果公证，第一次打开被拦下时，到“系统设置 → 隐私与安全性”里点“仍要打开”。需要“屏幕录制”权限；只有打开鼠标侧键时，才需要“辅助功能”权限。
- **Windows（测试版）**：64 位 Windows 10 或 11。这一版还没有经过充分试用，遇到问题请到 [Issues](https://github.com/CherryLuoCL/sidesnip/issues) 反馈。没有数字签名，出现提示时点“更多信息 → 仍要运行”。

## 安全

软件不联网。请只从这里或官网下载，每次发布都会在 [Releases](https://github.com/CherryLuoCL/sidesnip/releases/latest) 里写上安装包的 SHA256 校验码，可以用来确认文件没被改过。

## 自己编译

- **Mac**（`mac/`，Swift）：安装 Xcode 命令行工具后运行 `./build.sh`，测试用 `./build.sh test`。
- **Windows**（`windows/`，C#）：运行 `powershell -ExecutionPolicy Bypass -File build.ps1`，加 `-Tests` 运行测试。用的是 Windows 自带的编译器。
- **官网**在 `docs/`，图片用 `site-tools/make.sh` 生成。

## 许可

[MIT](LICENSE)
